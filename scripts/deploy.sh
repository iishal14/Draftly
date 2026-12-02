#!/usr/bin/env bash
# Canary deploy of one image tag to the Auto Scaling group.
#
#   scripts/deploy.sh <image-tag>
#
# 1. New launch template version with the tag baked into user data.
# 2. Database migrations, once, through SSM on a running instance.
# 3. Instance refresh to that exact version: replace 50% of servers, bake for
#    5 minutes, then the rest. If draftly-HighErrorRate or draftly-HighLatencyP95
#    fires, AWS rolls the group back to the previous version on its own.
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname "$0")/common.sh"

TAG="${1:?usage: deploy.sh <image-tag>}"
VERIFY="${VERIFY_SIGNATURES:-true}"
BAKE_SECONDS="${BAKE_SECONDS:-300}"
REG="$(registry)"
API_IMAGE="$REG/$PROJECT-api:$TAG"

for repo in api web; do
  "$AWS" ecr describe-images --repository-name "$PROJECT-$repo" --image-ids imageTag="$TAG" >/dev/null ||
    die "image $PROJECT-$repo:$TAG not found in ECR"
done

log "creating launch template version for $TAG"
# Instance refresh with a desired configuration needs a concrete AMI ID, so resolve
# the latest Amazon Linux 2023 image now (each release also picks up OS patches).
AMI="$(awsq ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 --query Parameter.Value)"
CURRENT_VERSION="$(awsq autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$ASG_NAME" \
  --query 'AutoScalingGroups[0].LaunchTemplate.Version || AutoScalingGroups[0].MixedInstancesPolicy.LaunchTemplate.LaunchTemplateSpecification.Version')"
NEW_VERSION="$(awsq ec2 create-launch-template-version --launch-template-name "$LT_NAME" \
  --source-version "$(awsq ec2 describe-launch-templates --launch-template-names "$LT_NAME" --query 'LaunchTemplates[0].LatestVersionNumber')" \
  --version-description "$TAG" \
  --launch-template-data "{\"ImageId\":\"$AMI\",\"UserData\":\"$(render_user_data "$TAG" "$VERIFY")\"}" \
  --query 'LaunchTemplateVersion.VersionNumber')"
log "launch template $LT_NAME: version $CURRENT_VERSION -> $NEW_VERSION (AMI $AMI)"

log "running database migrations through SSM"
INSTANCE="$(awsq autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$ASG_NAME" \
  --query "AutoScalingGroups[0].Instances[?LifecycleState=='InService'].InstanceId | [0]")"
[[ -n "$INSTANCE" && "$INSTANCE" != "None" ]] || die "no InService instance to run migrations on"
CMD_ID="$(awsq ssm send-command --instance-ids "$INSTANCE" --document-name AWS-RunShellScript \
  --comment "draftly migrate $TAG" --parameters "$(
    cat <<EOF
{"commands":["set -e","aws ecr get-login-password --region $AWS_REGION | docker login -u AWS --password-stdin $REG",
"docker run --rm --env-file /opt/draftly/.env $API_IMAGE node_modules/.bin/prisma migrate deploy"]}
EOF
  )" --query Command.CommandId)"
"$AWS" ssm wait command-executed --command-id "$CMD_ID" --instance-id "$INSTANCE" ||
  {
    awsq ssm get-command-invocation --command-id "$CMD_ID" --instance-id "$INSTANCE" --query StandardErrorContent
    die "migrations failed"
  }
awsq ssm get-command-invocation --command-id "$CMD_ID" --instance-id "$INSTANCE" --query StandardOutputContent | tail -5

log "starting canary instance refresh (checkpoints 50%,100%, bake ${BAKE_SECONDS}s, auto rollback on alarms)"
REFRESH_ID="$(awsq autoscaling start-instance-refresh --auto-scaling-group-name "$ASG_NAME" \
  --desired-configuration "{\"LaunchTemplate\":{\"LaunchTemplateName\":\"$LT_NAME\",\"Version\":\"$NEW_VERSION\"}}" \
  --preferences "{\"MinHealthyPercentage\":50,\"MaxHealthyPercentage\":100,\"InstanceWarmup\":90,
    \"CheckpointPercentages\":[50,100],\"CheckpointDelay\":$BAKE_SECONDS,\"SkipMatching\":false,
    \"AutoRollback\":true,\"AlarmSpecification\":{\"Alarms\":[\"$PROJECT-HighErrorRate\",\"$PROJECT-HighLatencyP95\"]}}" \
  --query InstanceRefreshId)"

if wait_for_refresh "$REFRESH_ID"; then
  log "deploy of $TAG succeeded (launch template version $NEW_VERSION)"
  echo "version=$NEW_VERSION" >>"${GITHUB_OUTPUT:-/dev/null}"
else
  die "deploy of $TAG did not complete; AWS rolled back to version $CURRENT_VERSION"
fi
