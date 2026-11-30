#!/usr/bin/env bash
# Roll the Auto Scaling group back to the launch template version that
# deploy.sh created for a given image tag. No bake time: this is the fast path.
#
#   scripts/rollback.sh <image-tag>
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname "$0")/common.sh"

TAG="${1:?usage: rollback.sh <image-tag>}"

VERSION="$(awsq ec2 describe-launch-template-versions --launch-template-name "$LT_NAME" \
  --query "reverse(sort_by(LaunchTemplateVersions[?VersionDescription=='$TAG'], &VersionNumber))[0].VersionNumber")"
[[ -n "$VERSION" && "$VERSION" != "None" ]] || die "no launch template version found for tag $TAG"
log "rolling back to $TAG (launch template version $VERSION)"

# A refresh may still be running (e.g. smoke test failed mid-bake): cancel it first.
"$AWS" autoscaling cancel-instance-refresh --auto-scaling-group-name "$ASG_NAME" >/dev/null 2>&1 && sleep 15 || true

REFRESH_ID="$(awsq autoscaling start-instance-refresh --auto-scaling-group-name "$ASG_NAME" \
  --desired-configuration "{\"LaunchTemplate\":{\"LaunchTemplateName\":\"$LT_NAME\",\"Version\":\"$VERSION\"}}" \
  --preferences '{"MinHealthyPercentage":50,"MaxHealthyPercentage":100,"InstanceWarmup":90,"SkipMatching":true}' \
  --query InstanceRefreshId)"

wait_for_refresh "$REFRESH_ID" || die "rollback refresh failed"
log "rollback to $TAG complete"
