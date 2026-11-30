#!/usr/bin/env bash
# Creates (once) the FIS role and the "lose AZ b" experiment template, then
# starts it and prints progress until it finishes.
#
#   chaos/run-experiment.sh            create + run
#   chaos/run-experiment.sh --create   only create the template
#
# Costs about $0.10 per action-minute (one action x 10 minutes = ~$1).
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname "$0")/../scripts/common.sh"

ACCOUNT_ID="$(account_id)"
ROLE="$PROJECT-fis"

if ! "$AWS" iam get-role --role-name "$ROLE" >/dev/null 2>&1; then
  log "creating IAM role $ROLE for AWS FIS"
  "$AWS" iam create-role --role-name "$ROLE" --tags Key=project,Value=$PROJECT --assume-role-policy-document \
    '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"fis.amazonaws.com"},"Action":"sts:AssumeRole"}]}' >/dev/null
  "$AWS" iam put-role-policy --role-name "$ROLE" --policy-name stop-draftly-instances --policy-document "$(
    cat <<EOF
{"Version":"2012-10-17","Statement":[
 {"Effect":"Allow","Action":["ec2:StopInstances","ec2:StartInstances"],"Resource":"arn:aws:ec2:$AWS_REGION:$ACCOUNT_ID:instance/*",
  "Condition":{"StringEquals":{"aws:ResourceTag/project":"$PROJECT"}}},
 {"Effect":"Allow","Action":["ec2:DescribeInstances","cloudwatch:DescribeAlarms"],"Resource":"*"}
]}
EOF
  )"
  sleep 10 # IAM propagation
fi

TEMPLATE_ID="$(awsq fis list-experiment-templates --query "experimentTemplates[?tags.Name=='$PROJECT-lose-az-b'].id | [0]")"
if [[ -z "$TEMPLATE_ID" || "$TEMPLATE_ID" == "None" ]]; then
  log "creating experiment template"
  cd "$(dirname "$0")"
  TEMPLATE_ID="$(awsq fis create-experiment-template --cli-input-json file://lose-az-b.json --query experimentTemplate.id)"
fi
log "experiment template: $TEMPLATE_ID"
[[ "${1:-}" == "--create" ]] && exit 0

EXP_ID="$(awsq fis start-experiment --experiment-template-id "$TEMPLATE_ID" --tags Name=$PROJECT-lose-az-b --query experiment.id)"
log "experiment $EXP_ID started; watch the dashboard and keep the site open"
while true; do
  state="$(awsq fis get-experiment --id "$EXP_ID" --query experiment.state.status)"
  healthy="$(awsq autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$ASG_NAME" \
    --query "length(AutoScalingGroups[0].Instances[?HealthStatus=='Healthy'])")"
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "http://$(alb_dns)/api/health" || true)"
  log "experiment=$state  healthy-instances=$healthy  site=/api/health -> $code"
  case "$state" in completed | stopped | failed) break ;; esac
  sleep 30
done
