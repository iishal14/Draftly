#!/usr/bin/env bash
# First-time creation of the launch template and Auto Scaling group.
# Run once after infra/provision.sh and after the first images are in ECR:
#
#   infra/bootstrap-asg.sh <image-tag>
#
# Later releases never touch this script: deploy.sh adds launch template
# versions and runs instance refreshes against the group created here.
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname "$0")/../scripts/common.sh"
# shellcheck source=/dev/null
source "$(dirname "$0")/outputs.env"

TAG="${1:?usage: bootstrap-asg.sh <image-tag>}"
INSTANCE_TYPE="${INSTANCE_TYPE:-t3.small}"
# A concrete AMI ID (not resolve:ssm:...) so instance refresh and its rollback work.
AMI="$(awsq ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 --query Parameter.Value)"

if ! "$AWS" ec2 describe-launch-templates --launch-template-names "$LT_NAME" >/dev/null 2>&1; then
  log "creating launch template $LT_NAME ($INSTANCE_TYPE, AL2023, IMDSv2, no SSH key)"
  "$AWS" ec2 create-launch-template --launch-template-name "$LT_NAME" --version-description "$TAG" \
    --tag-specifications "ResourceType=launch-template,Tags=[{Key=project,Value=$PROJECT}]" \
    --launch-template-data "$(
      cat <<EOF
{
  "ImageId": "$AMI",
  "InstanceType": "$INSTANCE_TYPE",
  "IamInstanceProfile": {"Name": "$PROJECT-ec2"},
  "SecurityGroupIds": ["$APP_SG"],
  "MetadataOptions": {"HttpTokens": "required", "HttpPutResponseHopLimit": 2, "HttpEndpoint": "enabled"},
  "Monitoring": {"Enabled": true},
  "BlockDeviceMappings": [{"DeviceName": "/dev/xvda", "Ebs": {"VolumeSize": 20, "VolumeType": "gp3", "Encrypted": true}}],
  "TagSpecifications": [
    {"ResourceType": "instance", "Tags": [{"Key": "Name", "Value": "$PROJECT-app"}, {"Key": "project", "Value": "$PROJECT"}]},
    {"ResourceType": "volume", "Tags": [{"Key": "project", "Value": "$PROJECT"}]}
  ],
  "UserData": "$(render_user_data "$TAG" false)"
}
EOF
    )" >/dev/null
fi

if [[ "$(awsq autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$ASG_NAME" --query 'length(AutoScalingGroups)')" == "0" ]]; then
  log "creating Auto Scaling group $ASG_NAME (min 2, max 4, two AZs, ELB health checks)"
  "$AWS" autoscaling create-auto-scaling-group --auto-scaling-group-name "$ASG_NAME" \
    --launch-template "LaunchTemplateName=$LT_NAME,Version=1" \
    --min-size 2 --max-size 4 --desired-capacity 2 \
    --vpc-zone-identifier "$APP_A,$APP_B" \
    --target-group-arns "$WEB_TG" "$API_TG" \
    --health-check-type ELB --health-check-grace-period 300 \
    --default-instance-warmup 120 \
    --tags "Key=project,Value=$PROJECT,PropagateAtLaunch=true"
  "$AWS" autoscaling enable-metrics-collection --auto-scaling-group-name "$ASG_NAME" --granularity 1Minute
fi

log "target tracking policy: keep average CPU at 50%"
"$AWS" autoscaling put-scaling-policy --auto-scaling-group-name "$ASG_NAME" --policy-name "$PROJECT-cpu50" \
  --policy-type TargetTrackingScaling \
  --target-tracking-configuration '{"PredefinedMetricSpecification":{"PredefinedMetricType":"ASGAverageCPUUtilization"},"TargetValue":50.0}' >/dev/null

log "waiting for instances to pass ALB health checks (first boot takes ~3-4 minutes)"
for tg in "$WEB_TG" "$API_TG"; do
  for _ in $(seq 1 60); do
    healthy="$(awsq elbv2 describe-target-health --target-group-arn "$tg" --query "length(TargetHealthDescriptions[?TargetHealth.State=='healthy'])")"
    [[ "$healthy" -ge 2 ]] && break
    sleep 15
  done
  log "$(basename "$tg"): $healthy healthy targets"
done
log "app should be live at http://$(alb_dns)"
