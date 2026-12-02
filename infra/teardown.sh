#!/usr/bin/env bash
# Deletes everything provision.sh / bootstrap-asg.sh / monitoring.sh created.
# Only run this AFTER grading is complete. Asks for confirmation first.
#
#   infra/teardown.sh
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname "$0")/../scripts/common.sh"
OUT="$(dirname "$0")/outputs.env"
# shellcheck source=/dev/null
[[ -f "$OUT" ]] && source "$OUT"

read -r -p "This permanently deletes the Draftly AWS environment (database included). Type 'delete draftly' to continue: " answer
[[ "$answer" == "delete draftly" ]] || die "aborted"

try() { "$@" >/dev/null 2>&1 || true; }

log "Auto Scaling group and launch template"
try "$AWS" autoscaling delete-auto-scaling-group --auto-scaling-group-name "$ASG_NAME" --force-delete
for _ in $(seq 1 40); do
  [[ "$(awsq autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$ASG_NAME" --query 'length(AutoScalingGroups)')" == "0" ]] && break
  sleep 15
done
try "$AWS" ec2 delete-launch-template --launch-template-name "$LT_NAME"

log "load balancer and target groups"
[[ -n "${ALB_ARN:-}" ]] && try "$AWS" elbv2 delete-load-balancer --load-balancer-arn "$ALB_ARN"
sleep 30
for tg in "${WEB_TG:-}" "${API_TG:-}"; do [[ -n "$tg" ]] && try "$AWS" elbv2 delete-target-group --target-group-arn "$tg"; done

log "RDS (no final snapshot) and its subnet group"
try "$AWS" rds modify-db-instance --db-instance-identifier "$PROJECT-db" --no-deletion-protection --apply-immediately
try "$AWS" rds delete-db-instance --db-instance-identifier "$PROJECT-db" --skip-final-snapshot --delete-automated-backups
try "$AWS" rds wait db-instance-deleted --db-instance-identifier "$PROJECT-db"
try "$AWS" rds delete-db-subnet-group --db-subnet-group-name "$PROJECT-db-subnets"

log "monitoring, secrets, ECR, logs, SNS, FIS"
try "$AWS" cloudwatch delete-alarms --alarm-names "$PROJECT-HighErrorRate" "$PROJECT-HighLatencyP95" "$PROJECT-UnhealthyTargets" \
  "$PROJECT-DbCpuHigh" "$PROJECT-DbStorageLow"
try "$AWS" events remove-targets --rule "$PROJECT-release-events" --ids alerts
try "$AWS" events delete-rule --name "$PROJECT-release-events"
try "$AWS" cloudwatch delete-dashboards --dashboard-names "$PROJECT-prod"
for s in db-password jwt-secret; do try "$AWS" secretsmanager delete-secret --secret-id "$PROJECT/$s" --force-delete-without-recovery; done
for r in api web; do try "$AWS" ecr delete-repository --repository-name "$PROJECT-$r" --force; done
for g in api web; do try "$AWS" logs delete-log-group --log-group-name "/$PROJECT/$g"; done
[[ -n "${TOPIC_ARN:-}" ]] && try "$AWS" sns delete-topic --topic-arn "$TOPIC_ARN"
for t in $(awsq fis list-experiment-templates --query "experimentTemplates[?tags.project=='$PROJECT'].id"); do try "$AWS" fis delete-experiment-template --id "$t"; done

log "NAT gateway, Elastic IP, network"
if [[ -n "${NAT_ID:-}" ]]; then
  try "$AWS" ec2 delete-nat-gateway --nat-gateway-id "$NAT_ID"
  try "$AWS" ec2 wait nat-gateway-deleted --nat-gateway-ids "$NAT_ID"
fi
[[ -n "${NAT_EIP:-}" ]] && try "$AWS" ec2 release-address --allocation-id "$NAT_EIP"
for sg in "${APP_SG:-}" "${DB_SG:-}" "${ALB_SG:-}"; do [[ -n "$sg" ]] && try "$AWS" ec2 delete-security-group --group-id "$sg"; done
for s in "${PUBLIC_A:-}" "${PUBLIC_B:-}" "${APP_A:-}" "${APP_B:-}" "${DB_A:-}" "${DB_B:-}"; do [[ -n "$s" ]] && try "$AWS" ec2 delete-subnet --subnet-id "$s"; done
for rt in "${PUBLIC_RT:-}" "${PRIVATE_RT:-}"; do [[ -n "$rt" ]] && try "$AWS" ec2 delete-route-table --route-table-id "$rt"; done
if [[ -n "${IGW_ID:-}" ]]; then
  try "$AWS" ec2 detach-internet-gateway --internet-gateway-id "$IGW_ID" --vpc-id "$VPC_ID"
  try "$AWS" ec2 delete-internet-gateway --internet-gateway-id "$IGW_ID"
fi
[[ -n "${VPC_ID:-}" ]] && try "$AWS" ec2 delete-vpc --vpc-id "$VPC_ID"

log "IAM roles"
for role in ci deploy fis; do
  for p in $(awsq iam list-role-policies --role-name "$PROJECT-$role" --query PolicyNames); do try "$AWS" iam delete-role-policy --role-name "$PROJECT-$role" --policy-name "$p"; done
  try "$AWS" iam delete-role --role-name "$PROJECT-$role"
done
try "$AWS" iam remove-role-from-instance-profile --instance-profile-name "$PROJECT-ec2" --role-name "$PROJECT-ec2"
try "$AWS" iam delete-instance-profile --instance-profile-name "$PROJECT-ec2"
for p in $(awsq iam list-attached-role-policies --role-name "$PROJECT-ec2" --query 'AttachedPolicies[].PolicyArn'); do try "$AWS" iam detach-role-policy --role-name "$PROJECT-ec2" --policy-arn "$p"; done
for p in $(awsq iam list-role-policies --role-name "$PROJECT-ec2" --query PolicyNames); do try "$AWS" iam delete-role-policy --role-name "$PROJECT-ec2" --policy-name "$p"; done
try "$AWS" iam delete-role --role-name "$PROJECT-ec2"

rm -f "$OUT"
log "teardown finished. The GitHub OIDC provider and the budget are left in place (free)."
