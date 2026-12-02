# Security

## Reporting a vulnerability

Please do not open a public issue. Email the maintainers (see the GitHub profiles of the
contributors) with a description and steps to reproduce. We aim to reply within 3 days.

## What the pipeline enforces

| Control | Where | Fails the build when |
| --- | --- | --- |
| Secret scanning | gitleaks, full history (stage 2) | any secret is found |
| Static analysis | SonarCloud quality gate (stage 7) | the gate fails |
| Dependency scan | Snyk (stage 8), Dependabot | a high or critical issue is found |
| Image scan | Trivy (stage 10) | a HIGH or CRITICAL CVE with a fix is found |
| Signed images | cosign keyless (stage 11), verified in `infra/user-data.sh` | an instance refuses to start an unsigned image |
| Live scan | OWASP ZAP baseline after each release (passive) | reported here, does not block |

Scanners are never switched off and thresholds are never lowered to make a build pass.
Anything we accept is listed below with a reason and a date.

## Accepted findings

| Date | Tool | Finding | Decision and reason |
| --- | --- | --- | --- |
| 2026-11-30 | hadolint | DL3018: pin versions in `apk add` | Accepted. Alpine drops old package versions from its mirrors, so exact pins break rebuilds. We pin the base image tag (`node:22.23-alpine`, `nginx-unprivileged:1.29-alpine`) and Trivy scans the result. Config: `.hadolint.yaml`. |
| 2026-11-30 | Trivy | `--ignore-unfixed` | Accepted. CVEs with no released fix cannot be acted on; they are re-checked on every build and by Dependabot. |
| 2026-11-30 | npm audit | `deepmerge-ts` < 8 and `effect` <= 3.22 (high) via the Prisma CLI | Fixed with `overrides` in `api/package.json` (`deepmerge-ts ^8.0.2`, `effect ^3.22.5`). |
| 2026-11-30 | ZAP | 10096 Timestamp Disclosure | Ignored (`.zap/rules.tsv`). The timestamps are article dates in API JSON, i.e. content, not server internals. |
| 2026-11-30 | Design | HTTP only on the ALB (no TLS) | Accepted for the course: there is no domain to issue a certificate for. With a domain we would add an ACM certificate, a 443 listener and redirect 80 → 443. |

## ZAP baseline results

Each CD run uploads `zap-baseline-report` as an artifact. Record notable results here:

| Date | Release | High | Medium | Low | Notes |
| --- | --- | --- | --- | --- | --- |
| | | | | | |

## Hardening in place

* No SSH: port 22 closed everywhere, no key pairs; access through SSM Session Manager only.
* Instances in private subnets with no public IPs; only the ALB security group can reach them.
* RDS accepts connections only from the app security group; storage encrypted; TLS (`sslmode=require`).
* Containers run as non-root (`node` uid 1000, nginx uid 101); IMDSv2 required.
* GitHub Actions uses OIDC; no AWS keys in GitHub. `draftly-ci` trusts only `main` of this repository and
  `draftly-deploy` only jobs in its `production` environment (matched on GitHub's immutable owner/repo IDs).
* Every third-party action is pinned to a full commit SHA.
* nginx sends `Content-Security-Policy`, `X-Frame-Options: DENY`, `X-Content-Type-Options: nosniff`,
  `Referrer-Policy` and `Permissions-Policy`; markdown is sanitised with DOMPurify before rendering.
* Passwords hashed with bcrypt; JWTs signed with a 64-character secret from Secrets Manager.
* Failed logins are limited per client IP and email (10 per 15 minutes, then `429` with `Retry-After`);
  the API trusts exactly one proxy hop, so a client cannot forge its IP with `X-Forwarded-For`.
