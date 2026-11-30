# Post-incident note: <title>

Fill this in after the deliberate bad release (demo step 4) from the SNS email, the
instance refresh history and CloudWatch Logs Insights.

| | |
| --- | --- |
| Date | YYYY-MM-DD |
| Duration | HH:MM to HH:MM (N minutes) |
| Severity | e.g. partial: comments failing for ~50% of requests |
| Release | commit `<sha>` (PR #N), launch template version N |
| Detected by | `draftly-HighErrorRate` alarm at HH:MM |
| Resolved by | instance refresh auto rollback at HH:MM, no human action |

## Timeline

| Time | Event |
| --- | --- |
| HH:MM | PR #N merged; CI green |
| HH:MM | CD stage 12 starts instance refresh to version N |
| HH:MM | Canary instance in service; 50% checkpoint, bake starts |
| HH:MM | 5xx rate passes 2% (dashboard) |
| HH:MM | `draftly-HighErrorRate` → ALARM, SNS email sent |
| HH:MM | AWS starts automatic rollback to version N-1 |
| HH:MM | Rollback successful; error rate back to 0 |

## What happened

<one paragraph: the change, why it failed, which users saw what>

## Evidence

Logs Insights query used (log group `/draftly/api`):

```
fields @timestamp, route, res.statusCode as status, err.message
| filter status >= 500
| stats count(*) as errors by route, err.message
| sort errors desc
```

<paste the top rows, attach the dashboard screenshot>

## What went well

* The canary limited the blast radius to one server.
* Detection and rollback took N minutes with nobody touching AWS.

## What we will change

- [ ] <e.g. add a unit test for the comments ordering>
- [ ] <e.g. lower the alarm evaluation to 1 minute for faster detection>
