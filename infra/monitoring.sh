#!/usr/bin/env bash
# CloudWatch alarms, dashboard and a cost budget for Draftly.
#
#   infra/monitoring.sh
#   BUDGET_EMAIL=you@example.com infra/monitoring.sh   (also creates the $30 budget)
#
# The two release alarms (HighErrorRate, HighLatencyP95) are the same ones
# deploy.sh hands to the instance refresh: if either fires during the canary
# bake, AWS rolls the release back. All alarms notify the draftly-alerts topic.
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname "$0")/../scripts/common.sh"

ACCOUNT_ID="$(account_id)"
TOPIC_ARN="arn:aws:sns:$AWS_REGION:$ACCOUNT_ID:$PROJECT-alerts"
ALB_DIM="$(awsq elbv2 describe-load-balancers --names "$ALB_NAME" --query 'LoadBalancers[0].LoadBalancerArn' | sed 's|.*:loadbalancer/||')"
tg_dim() { awsq elbv2 describe-target-groups --names "$PROJECT-$1-tg" --query 'TargetGroups[0].TargetGroupArn' | sed 's|.*:||'; }
WEB_TG_DIM="$(tg_dim web)"
API_TG_DIM="$(tg_dim api)"

log "alarm: $PROJECT-HighErrorRate (5xx above 2% of requests for 2 of 3 minutes)"
"$AWS" cloudwatch put-metric-alarm --alarm-name "$PROJECT-HighErrorRate" \
  --alarm-description "Target 5xx responses above 2% of requests. Triggers canary rollback." \
  --evaluation-periods 3 --datapoints-to-alarm 2 --threshold 2 --comparison-operator GreaterThanThreshold \
  --treat-missing-data notBreaching --alarm-actions "$TOPIC_ARN" --ok-actions "$TOPIC_ARN" \
  --metrics "$(
    cat <<EOF
[{"Id":"errors","ReturnData":false,"MetricStat":{"Metric":{"Namespace":"AWS/ApplicationELB","MetricName":"HTTPCode_Target_5XX_Count","Dimensions":[{"Name":"LoadBalancer","Value":"$ALB_DIM"}]},"Period":60,"Stat":"Sum"}},
 {"Id":"requests","ReturnData":false,"MetricStat":{"Metric":{"Namespace":"AWS/ApplicationELB","MetricName":"RequestCount","Dimensions":[{"Name":"LoadBalancer","Value":"$ALB_DIM"}]},"Period":60,"Stat":"Sum"}},
 {"Id":"rate","Label":"5xx rate (%)","ReturnData":true,"Expression":"IF(FILL(requests,0) > 0, 100 * FILL(errors,0) / requests, 0)"}]
EOF
  )"

log "alarm: $PROJECT-HighLatencyP95 (p95 above 400 ms for 3 minutes)"
"$AWS" cloudwatch put-metric-alarm --alarm-name "$PROJECT-HighLatencyP95" \
  --alarm-description "p95 target response time above 400 ms. Triggers canary rollback." \
  --namespace AWS/ApplicationELB --metric-name TargetResponseTime --dimensions "Name=LoadBalancer,Value=$ALB_DIM" \
  --extended-statistic p95 --period 60 --evaluation-periods 3 --datapoints-to-alarm 3 \
  --threshold 0.4 --comparison-operator GreaterThanThreshold --treat-missing-data notBreaching \
  --alarm-actions "$TOPIC_ARN" --ok-actions "$TOPIC_ARN"

log "alarm: $PROJECT-UnhealthyTargets (any unhealthy target for 2 minutes)"
"$AWS" cloudwatch put-metric-alarm --alarm-name "$PROJECT-UnhealthyTargets" \
  --alarm-description "At least one web or api target failed ALB health checks for 2 minutes." \
  --evaluation-periods 2 --datapoints-to-alarm 2 --threshold 1 --comparison-operator GreaterThanOrEqualToThreshold \
  --treat-missing-data notBreaching --alarm-actions "$TOPIC_ARN" --ok-actions "$TOPIC_ARN" \
  --metrics "$(
    cat <<EOF
[{"Id":"web","ReturnData":false,"MetricStat":{"Metric":{"Namespace":"AWS/ApplicationELB","MetricName":"UnHealthyHostCount","Dimensions":[{"Name":"TargetGroup","Value":"$WEB_TG_DIM"},{"Name":"LoadBalancer","Value":"$ALB_DIM"}]},"Period":60,"Stat":"Maximum"}},
 {"Id":"api","ReturnData":false,"MetricStat":{"Metric":{"Namespace":"AWS/ApplicationELB","MetricName":"UnHealthyHostCount","Dimensions":[{"Name":"TargetGroup","Value":"$API_TG_DIM"},{"Name":"LoadBalancer","Value":"$ALB_DIM"}]},"Period":60,"Stat":"Maximum"}},
 {"Id":"unhealthy","Label":"Unhealthy targets","ReturnData":true,"Expression":"MAX([FILL(web,0), FILL(api,0)])"}]
EOF
  )"

log "alarms created"
