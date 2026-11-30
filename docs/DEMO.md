# Viva demo script (about 10 minutes)

Any of us can be asked to run any step, so everyone should run through this once.

Open these tabs first: the live site, the GitHub repo (Actions tab), the CloudWatch
dashboard `draftly-prod`, the EC2 Auto Scaling group `draftly-asg`, and a terminal with k6.

* Live site: http://draftly-alb-2132068603.ap-south-1.elb.amazonaws.com
* Dashboard: https://ap-south-1.console.aws.amazon.com/cloudwatch/home?region=ap-south-1#dashboards/dashboard/draftly-prod
* ASG: https://ap-south-1.console.aws.amazon.com/ec2/home?region=ap-south-1#AutoScalingGroupDetails:id=draftly-asg

## 1. The app (1 min)

Sign up, publish an article with a tag, add a comment. Line: *"Simple on purpose; the
platform is the project."*

## 2. Security gate (1 min)

```bash
git switch -c demo/vulnerable-package
cd api && npm install lodash@4.17.15 && cd ..
git commit -am "demo: add a vulnerable package" && git push -u origin demo/vulnerable-package
```

Open a PR. Stage 8 (Snyk) fails on lodash's high-severity prototype pollution issue and
GitHub blocks the merge. Close the PR afterwards without merging.

## 3. Commit to live (2 min)

Merge a small real change (for example a wording change in `web/src/App.tsx`). Show CI
stages 1-10, then CD: stage 11 pushes and signs, stage 12 shows the refresh pausing at the
50% checkpoint for the 5-minute bake, then the rest. Refresh the site to show the change;
`/api/health` reports the new version (the commit SHA).

## 4. Bad release caught by the canary (2 min)

Break the comments query on a branch, e.g. in `api/src/routes/comments.ts` change the
`findMany` call to order by a column that does not exist:

```ts
orderBy: { createdAt: 'desc' },   // change to:   orderBy: { nonexistent: 'desc' } as never,
```

Merge it. One server gets the release. Generate traffic so the error rate is visible:

```bash
for i in $(seq 1 300); do curl -s -o /dev/null http://draftly-alb-2132068603.ap-south-1.elb.amazonaws.com/api/articles/<any-slug>/comments; sleep 0.5; done
```

`draftly-HighErrorRate` fires during the bake, AWS rolls the instance refresh back on its
own, and the SNS email arrives. Show the refresh history ("RollbackSuccessful"), the
dashboard spike, and the post-incident note (`docs/incident-report.md`). Revert the commit.

## 5. Self-healing (1 min)

With the site open, terminate one instance in the EC2 console. The ALB keeps serving from
the other AZ and the ASG launches a replacement (Activity tab).

## 6. Scaling (2 min)

```bash
k6 run loadtest/rush.js
```

CPU passes 50% and the ASG scales out; show the activity history and scale-in afterwards
(or a screenshot if the cooldown is too slow for the viva). Note: the account's default
EC2 quota in ap-south-1 is 5 vCPUs (two t3 instances); request an increase of "Running
On-Demand Standard instances" to 16 vCPUs in Service Quotas before the demo.

## 7. Trust (1 min)

```bash
IMG=613538400230.dkr.ecr.ap-south-1.amazonaws.com/draftly-api:<tag>
aws ecr get-login-password --region ap-south-1 | docker login -u AWS --password-stdin ${IMG%%/*}
cosign verify $IMG \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  --certificate-identity https://github.com/iishal14/Draftly/.github/workflows/cd.yml@refs/heads/main
```

Show the SBOM artifact on the CD run and the ZAP report artifact.
