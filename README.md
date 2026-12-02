# Draftly

Draftly is a small blogging platform (sign-up, articles, tags, comments, follows,
favourites) built to the public [RealWorld](https://realworld-docs.netlify.app/) API spec.
The app is simple on purpose. The project is the platform around it: every change is
linted, tested, scanned and signed, released to half the servers first, rolled back by
AWS on its own if production gets worse, and watched by one dashboard.

**Live:** http://draftly-alb-2132068603.ap-south-1.elb.amazonaws.com

| Part | Stack |
| --- | --- |
| `web/` | React 19 + Vite + TypeScript, served by `nginx-unprivileged` on port 8080 (`/healthz`) |
| `api/` | Node 22 + TypeScript, Express 5, Prisma, JWT auth, pino JSON logs, port 3000 (`/api/health`, `/api/ready`) |
| Database | Amazon RDS PostgreSQL 16 (db.t4g.micro, private subnets) |
| Cloud | AWS `ap-south-1` (Mumbai), two Availability Zones |
| Pipeline | GitHub Actions: 12 stages, OIDC to AWS, no long-lived keys |

---

## Run it locally

Needs Docker Desktop.

```bash
docker compose up --build
# open http://localhost:8080
```

Compose starts Postgres, runs the Prisma migrations once (`migrate` service), then the API
and the web server. The web container proxies `/api/*` to the API by service name, the same
path routing the ALB does in production.

Developing without Docker:

```bash
cd api && npm ci && npx prisma generate && npm run dev     # needs DATABASE_URL and JWT_SECRET
cd web && npm ci && npm run dev                            # http://localhost:5173, proxies /api to :3000
scripts/build-and-test.sh                                  # lint + format + tests + image builds, like CI
```

## Architecture

```mermaid
flowchart LR
  user((Browser)) -->|HTTP :80| alb[Application Load Balancer<br/>public subnets, AZ a + b]
  alb -->|/api/* → :3000| api1[api container]
  alb -->|everything else → :8080| web1[web container]
  subgraph asg[Auto Scaling group · min 2 / max 4 · private app subnets]
    subgraph i1[EC2 · AZ a]
      web1
      api1
    end
    subgraph i2[EC2 · AZ b]
      web2[web container]
      api2[api container]
    end
  end
  alb --> web2 & api2
  api1 & api2 -->|:5432| rds[(RDS PostgreSQL 16<br/>private DB subnets)]
  i1 & i2 -->|outbound only| nat[NAT gateway · AZ a] --> igw[Internet gateway]
  i1 & i2 -.->|pull images| ecr[(ECR)]
  i1 & i2 -.->|read at boot| sm[(Secrets Manager)]
  i1 & i2 -.->|logs + metrics| cw[CloudWatch]
```

### Network design

| Piece | Setting | Why |
| --- | --- | --- |
| VPC | `10.0.0.0/16`, DNS hostnames on | Room for every subnet |
| Public subnets | `10.0.1.0/24` (AZ a), `10.0.2.0/24` (AZ b) | ALB and NAT gateway only |
| App subnets (private) | `10.0.11.0/24`, `10.0.12.0/24` | EC2 instances, no public IPs |
| DB subnets (private) | `10.0.21.0/24`, `10.0.22.0/24` | RDS needs a subnet group in 2 AZs |
| Internet gateway | Public route table only | Inbound to the ALB |
| NAT gateway | One, in AZ a | Instances pull images and reach AWS APIs. A second NAT for AZ b is skipped to save ~$1/day; if AZ a fails, AZ b instances keep serving traffic but cannot pull new images until it recovers (documented trade-off). |

| Security group | Inbound | From |
| --- | --- | --- |
| `draftly-alb-sg` | 80 | Internet |
| `draftly-app-sg` | 8080 (web), 3000 (api) | `draftly-alb-sg` only |
| `draftly-db-sg` | 5432 | `draftly-app-sg` only |

No SSH anywhere: port 22 is closed and instances have no key pair. Shell access is through
SSM Session Manager. IMDSv2 is required (hop limit 2 so containers can reach it).

**Service discovery.** On each instance, Docker Compose puts `web` and `api` on one network
and they reach each other by service name. From outside, the ALB listener routes `/api/*` to
the api target group (port 3000, health check `/api/health`) and everything else to the web
target group (port 8080, health check `/healthz`). The browser only talks to the ALB, so
there is no CORS.

### High availability and scaling

| Setting | Value |
| --- | --- |
| Launch template | Amazon Linux 2023, t3.small, IMDSv2, encrypted gp3, instance role `draftly-ec2`, user data = `infra/user-data.sh` with the image tag baked in |
| Auto Scaling group | min 2, max 4, desired 2, subnets in AZ a and b, ELB health checks, 300 s grace |
| Scaling policy | Target tracking on average CPU = 50% |
| Target groups | 10 s health checks, healthy after 2, unhealthy after 3, 30 s deregistration delay |
| Self-healing | An instance that fails ALB health checks is replaced by the ASG; terminate one in the console and the site keeps serving from the other AZ |
| Database | RDS single-AZ (cost), automated backups with point-in-time recovery (1 day, the free-plan limit; `BACKUP_RETENTION_DAYS=7` on a paid plan), deletion protection, storage encrypted |

## The pipeline

`ci.yml` runs on every push and pull request. Each stage is its own job and a required check
on `main`; any failure blocks the merge. `cd.yml` runs only after CI passes on `main`.

| # | Stage | Tool and setting |
| --- | --- | --- |
| 1 | Code commit | `main` protected (PR + 1 review + all checks); conflict-marker and size checks; ShellCheck on every script |
| 2 | Secret scanning | gitleaks over the full history (`fetch-depth: 0`) |
| 3 | Linting | `eslint . --max-warnings=0` in `api` and `web` |
| 4 | Format check | `prettier --check .` |
| 5 | Dockerfile lint | hadolint on both Dockerfiles |
| 6 | Unit tests | Jest (api) and Vitest (web) with coverage, uploaded as artifacts |
| 7 | Static analysis | SonarCloud with "wait for quality gate" |
| 8 | Dependency scan | `snyk test --all-projects --severity-threshold=high`; Dependabot alongside |
| 9 | Build images | Docker Buildx for web and api, saved as artifacts |
| 10 | Image scan | Trivy `--severity HIGH,CRITICAL --exit-code 1` on those exact images |
| 11 | Push + sign | OIDC → `draftly-ci`; push SHA + semver tags to ECR; cosign keyless signature and SPDX SBOM attestation per image |
| 12 | Canary deploy | OIDC → `draftly-deploy`; `scripts/deploy.sh` (new launch template version, migrations via SSM, instance refresh with checkpoints 50%/100%, 5 min bake, auto rollback on alarms); `scripts/smoke-test.sh` (health + 28-request Newman suite); OWASP ZAP baseline |
| — | Manual rollback | `rollback.yml`: give an image tag, `scripts/rollback.sh` refreshes back to it |

### How a release protects itself

1. `deploy.sh` creates a **new launch template version** whose user data names the new image
   tag, so rolling back the version also rolls back the image.
2. It starts an **instance refresh** with that exact version as the desired configuration,
   `CheckpointPercentages=[50,100]`, `CheckpointDelay=300`, `AutoRollback=true` and the
   alarms `draftly-HighErrorRate` and `draftly-HighLatencyP95`.
3. Half the servers get the release and bake for five minutes. If either alarm fires, AWS
   reverses the refresh on its own. If the refresh succeeds but the smoke test fails, CD runs
   `rollback.sh` to the previous tag.
4. New instances run `cosign verify` and refuse any image not signed by this repository's
   `cd.yml` on `main`.

Every release that went through this path, with its digests, canary timeline and smoke
result, is recorded in [docs/releases.md](docs/releases.md).

### Scripts

All use `set -euo pipefail` and pass ShellCheck (checked in stage 1).

| Script | What it does | Called by |
| --- | --- | --- |
| `scripts/build-and-test.sh` | install, lint, format check, unit tests, build both images | developers |
| `scripts/deploy.sh <tag>` | canary release of a tag | `cd.yml` |
| `scripts/smoke-test.sh [url]` | health endpoints + Newman suite through the ALB | `cd.yml`, `rollback.yml` |
| `scripts/rollback.sh <tag>` | refresh back to a tag's launch template version | `rollback.yml`, `cd.yml` on smoke failure |
| `infra/provision.sh` | VPC, subnets, NAT, security groups, ECR, Secrets Manager, RDS, IAM + OIDC roles, ALB, SNS | once |
| `infra/bootstrap-asg.sh <tag>` | launch template + Auto Scaling group + CPU policy | once |
| `infra/monitoring.sh` | 3 alarms, `draftly-prod` dashboard, $30 budget | once |
| `infra/teardown.sh` | deletes everything above | after grading |
| `chaos/run-experiment.sh` | AWS FIS "lose AZ b" experiment | demo (stretch) |

## Observability

* **Dashboard `draftly-prod`:** requests/min, 5xx rate, p95 latency, CPU and memory per
  instance, instances in service, healthy/unhealthy targets, RDS CPU and connections, and
  API errors by route from Logs Insights.
* **Logs:** the Docker `awslogs` driver sends each container's output to `/draftly/api` and
  `/draftly/web`. The API logs JSON (pino) with request ID, route, status and duration.
* **Alarms (SNS email to the team):**

| Alarm | Condition | Also used by |
| --- | --- | --- |
| `draftly-HighErrorRate` | 5xx above 2% of requests for 2 of 3 minutes | canary auto rollback |
| `draftly-HighLatencyP95` | p95 above 400 ms for 3 minutes | canary auto rollback |
| `draftly-UnhealthyTargets` | any unhealthy target for 2 minutes | on-call email |
| `draftly-DbCpuHigh` | RDS CPU above 80% for 10 minutes | on-call email |
| `draftly-DbStorageLow` | under 2 GiB free on the RDS volume | on-call email |

* **Release notifications:** the EventBridge rule `draftly-release-events` sends every
  instance refresh event of `draftly-asg` (started, canary checkpoint reached, succeeded,
  failed, cancelled, rolled back) to the same SNS topic, so an automatic rollback reaches the
  team by email even when nobody is watching the Actions run.

## Security

No long-lived AWS keys in GitHub: Actions gets short-lived credentials through OIDC, and each
role can only do its own job (`draftly-ci` pushes to the two ECR repos; `draftly-deploy`
creates launch template versions, runs instance refreshes and SSM commands on instances
tagged `project=draftly`; `draftly-ec2` pulls images, reads `draftly/*` secrets and writes logs).
The database password and JWT secret live in Secrets Manager and are read at boot.
See [SECURITY.md](SECURITY.md) for accepted findings and how to report a vulnerability.

## Deploy from scratch

Needs the AWS CLI with admin credentials, Docker, and bash (Git Bash works on Windows).

```bash
ALERT_EMAIL=team@example.com infra/provision.sh       # ~5 min plus ~10 min for RDS in the background
# build and push a first image tag
REG=<account>.dkr.ecr.ap-south-1.amazonaws.com
aws ecr get-login-password | docker login -u AWS --password-stdin $REG
for s in api web; do docker build -t $REG/draftly-$s:0.1.0 $s && docker push $REG/draftly-$s:0.1.0; done
infra/bootstrap-asg.sh 0.1.0                          # launch template + ASG, waits for healthy targets
VERIFY_SIGNATURES=false scripts/deploy.sh 0.1.0       # runs the first migration via SSM
BUDGET_EMAIL=team@example.com infra/monitoring.sh     # alarms, dashboard, budget
scripts/smoke-test.sh
```

After that, every merge to `main` deploys itself.

## Tear down

Only after grading: `infra/teardown.sh` (asks you to type `delete draftly`).

## Cost

About $3.70 a day while running (ALB ~$0.55, 2 × t3.small ~$1.00, NAT ~$1.10, RDS ~$0.45,
public IPv4 ~$0.36, rest ~$0.20). A $30 monthly budget emails the team at 80%.
