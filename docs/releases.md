# Release log

Each entry is a release that went through the full pipeline: CI stages 1–10 green, images
pushed and signed (stage 11), canary instance refresh and smoke test (stage 12), then the
ZAP baseline scan against the live site.

## d4e4eb5 / 1.0.13 (2 Dec 2026), first release through the pipeline

| What | Evidence |
| --- | --- |
| Commit | `d4e4eb5`, merged to `main` |
| Images | `draftly-api@sha256:37ad59d9e241…c5695c`, `draftly-web@sha256:4b312c0fa0a4…dc7151` |
| Supply chain | cosign keyless signature (`.sig`) and SPDX SBOM attestation (`.att`) stored next to each image in ECR; instances booted with `VERIFY_SIGNATURES=true`, so both images were verified before `compose up` |
| Image scan | Trivy: 0 HIGH/CRITICAL with a fix available (after moving web to nginx 1.31 / Alpine 3.24 and removing npm from the API runtime) |
| Launch template | `draftly-lt` version 5 (description `d4e4eb5`); previous release 0.1.0-bootstrap was version 3 |
| Canary | instance refresh 15:12:35 → 15:22:10 UTC, status Successful, no alarm fired |
| Smoke test | `/api/health` reports `"version":"d4e4eb5"` on every target; Newman suite (28 requests, 55 assertions) passed through the ALB |

Canary timeline from the ASG activity history (UTC):

```text
15:12:35  refresh starts, first instance replaced (50% checkpoint)
15:12-15:19  new instance warms up, then the 5 min bake watches
             draftly-HighErrorRate and draftly-HighLatencyP95
15:19:12  bake passed, second instance replaced (100%)
15:22:10  refresh Successful
```

### What broke on the way and how it was fixed

1. **Trivy gate (stage 10) failed** on OS CVEs in the nginx Alpine 3.23 base and on the
   npm copy bundled with the Node image. Fixed in the Dockerfiles; the API now runs
   migrations with `node_modules/.bin/prisma` instead of `npx`.
2. **Stage 11 could not assume `draftly-ci`.** CloudTrail showed GitHub now sends the
   immutable OIDC subject `repo:iishal14@207887694/Draftly@1476994261:ref:refs/heads/main`.
   Both roles accept that format, and `draftly-deploy` trusts only the `production`
   environment, because jobs in an environment carry `environment:production` as their
   subject.

### Verify it yourself

```bash
IMG=613538400230.dkr.ecr.ap-south-1.amazonaws.com/draftly-api:d4e4eb5
cosign verify $IMG \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  --certificate-identity https://github.com/iishal14/Draftly/.github/workflows/cd.yml@refs/heads/main
curl -s http://draftly-alb-2132068603.ap-south-1.elb.amazonaws.com/api/health
```
