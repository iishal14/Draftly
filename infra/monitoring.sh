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

log "alarm: $PROJECT-DbCpuHigh (RDS CPU above 80% for 10 minutes)"
"$AWS" cloudwatch put-metric-alarm --alarm-name "$PROJECT-DbCpuHigh" \
  --alarm-description "RDS CPU above 80% for 10 minutes: slow queries or the instance class is too small." \
  --namespace AWS/RDS --metric-name CPUUtilization --dimensions "Name=DBInstanceIdentifier,Value=$PROJECT-db" \
  --statistic Average --period 300 --evaluation-periods 2 --threshold 80 --comparison-operator GreaterThanThreshold \
  --treat-missing-data missing --alarm-actions "$TOPIC_ARN" --ok-actions "$TOPIC_ARN"

log "alarm: $PROJECT-DbStorageLow (under 2 GiB free on the 20 GiB volume)"
"$AWS" cloudwatch put-metric-alarm --alarm-name "$PROJECT-DbStorageLow" \
  --alarm-description "RDS free storage under 2 GiB. Postgres stops accepting writes when the disk fills." \
  --namespace AWS/RDS --metric-name FreeStorageSpace --dimensions "Name=DBInstanceIdentifier,Value=$PROJECT-db" \
  --statistic Minimum --period 300 --evaluation-periods 1 --threshold 2147483648 --comparison-operator LessThanThreshold \
  --treat-missing-data breaching --alarm-actions "$TOPIC_ARN" --ok-actions "$TOPIC_ARN"

# Release notifications: every instance refresh event of the ASG (started, canary
# checkpoint reached, succeeded, failed, cancelled, rolled back) goes to the alerts
# topic, so the team hears about an automatic rollback without watching Actions.
RULE="$PROJECT-release-events"
log "EventBridge: $RULE -> $PROJECT-alerts"
RULE_ARN="$(awsq events put-rule --name "$RULE" --description "Draftly canary releases (instance refresh) to SNS" \
  --event-pattern "{\"source\":[\"aws.autoscaling\"],\"detail-type\":[{\"prefix\":\"EC2 Auto Scaling Instance Refresh\"}],
    \"detail\":{\"AutoScalingGroupName\":[\"$ASG_NAME\"]}}" --query RuleArn)"
"$AWS" sns set-topic-attributes --topic-arn "$TOPIC_ARN" --attribute-name Policy --attribute-value "$(
  cat <<EOF
{"Version":"2012-10-17","Statement":[
 {"Sid":"owner","Effect":"Allow","Principal":{"AWS":"*"},"Action":["SNS:Publish","SNS:Subscribe","SNS:GetTopicAttributes","SNS:SetTopicAttributes","SNS:ListSubscriptionsByTopic"],
  "Resource":"$TOPIC_ARN","Condition":{"StringEquals":{"AWS:SourceOwner":"$ACCOUNT_ID"}}},
 {"Sid":"release-events","Effect":"Allow","Principal":{"Service":"events.amazonaws.com"},"Action":"sns:Publish",
  "Resource":"$TOPIC_ARN","Condition":{"ArnEquals":{"aws:SourceArn":"$RULE_ARN"}}}
]}
EOF
)"
"$AWS" events put-targets --rule "$RULE" --targets "$(
  cat <<EOF
[{"Id":"alerts","Arn":"$TOPIC_ARN","InputTransformer":{
  "InputPathsMap":{"type":"$.detail-type","asg":"$.detail.AutoScalingGroupName","id":"$.detail.InstanceRefreshId","time":"$.time"},
  "InputTemplate":"\"Draftly release: <type> (group <asg>, refresh <id>) at <time> UTC\""}}]
EOF
)" >/dev/null

log "dashboard: $PROJECT-prod"
alarm_arn() { echo "arn:aws:cloudwatch:$AWS_REGION:$ACCOUNT_ID:alarm:$PROJECT-$1"; }
"$AWS" cloudwatch put-dashboard --dashboard-name "$PROJECT-prod" --dashboard-body "$(
  cat <<EOF
{"start":"-PT3H","widgets":[
 {"type":"text","x":0,"y":0,"width":24,"height":2,"properties":{"markdown":"# Draftly production\nALB → web (nginx :8080) + api (Node :3000) on an Auto Scaling group across two AZs → RDS PostgreSQL. Release alarms drive canary auto-rollback."}},
 {"type":"alarm","x":0,"y":2,"width":24,"height":3,"properties":{"title":"Alarms","alarms":["$(alarm_arn HighErrorRate)","$(alarm_arn HighLatencyP95)","$(alarm_arn UnhealthyTargets)","$(alarm_arn DbCpuHigh)","$(alarm_arn DbStorageLow)"]}},
 {"type":"metric","x":0,"y":5,"width":8,"height":6,"properties":{"title":"Requests per minute","region":"$AWS_REGION","stat":"Sum","period":60,"view":"timeSeries",
   "metrics":[["AWS/ApplicationELB","RequestCount","LoadBalancer","$ALB_DIM",{"label":"requests"}]]}},
 {"type":"metric","x":8,"y":5,"width":8,"height":6,"properties":{"title":"5xx rate (%)","region":"$AWS_REGION","period":60,"view":"timeSeries",
   "annotations":{"horizontal":[{"label":"alarm 2%","value":2}]},
   "metrics":[["AWS/ApplicationELB","HTTPCode_Target_5XX_Count","LoadBalancer","$ALB_DIM",{"id":"e","stat":"Sum","visible":false}],
              ["AWS/ApplicationELB","RequestCount","LoadBalancer","$ALB_DIM",{"id":"r","stat":"Sum","visible":false}],
              [{"expression":"IF(FILL(r,0)>0,100*FILL(e,0)/r,0)","label":"5xx %","id":"rate"}]]}},
 {"type":"metric","x":16,"y":5,"width":8,"height":6,"properties":{"title":"p95 latency (s)","region":"$AWS_REGION","period":60,"view":"timeSeries",
   "annotations":{"horizontal":[{"label":"alarm 400 ms","value":0.4}]},
   "metrics":[["AWS/ApplicationELB","TargetResponseTime","LoadBalancer","$ALB_DIM",{"stat":"p95","label":"p95"}]]}},
 {"type":"metric","x":0,"y":11,"width":8,"height":6,"properties":{"title":"CPU per instance (%)","region":"$AWS_REGION","period":60,"view":"timeSeries","stat":"Average",
   "annotations":{"horizontal":[{"label":"scale-out target 50%","value":50}]},
   "metrics":[[{"expression":"SEARCH('{AWS/EC2,InstanceId} MetricName=\"CPUUtilization\" project', 'Average', 60)","id":"cpu","label":""}],
              ["AWS/EC2","CPUUtilization","AutoScalingGroupName","$ASG_NAME",{"label":"ASG average"}]]}},
 {"type":"metric","x":8,"y":11,"width":8,"height":6,"properties":{"title":"Memory per instance (%)","region":"$AWS_REGION","period":60,"view":"timeSeries",
   "metrics":[[{"expression":"SEARCH('{Draftly,AutoScalingGroupName,InstanceId} MetricName=\"mem_used_percent\"', 'Average', 60)","id":"mem","label":""}]]}},
 {"type":"metric","x":16,"y":11,"width":8,"height":6,"properties":{"title":"Instances in the Auto Scaling group","region":"$AWS_REGION","period":60,"view":"timeSeries","stat":"Average",
   "metrics":[["AWS/AutoScaling","GroupInServiceInstances","AutoScalingGroupName","$ASG_NAME",{"label":"in service"}],
              ["AWS/AutoScaling","GroupDesiredCapacity","AutoScalingGroupName","$ASG_NAME",{"label":"desired"}]]}},
 {"type":"metric","x":0,"y":17,"width":12,"height":6,"properties":{"title":"Healthy / unhealthy targets","region":"$AWS_REGION","period":60,"view":"timeSeries","stat":"Maximum",
   "metrics":[["AWS/ApplicationELB","HealthyHostCount","TargetGroup","$WEB_TG_DIM","LoadBalancer","$ALB_DIM",{"label":"web healthy"}],
              ["AWS/ApplicationELB","HealthyHostCount","TargetGroup","$API_TG_DIM","LoadBalancer","$ALB_DIM",{"label":"api healthy"}],
              ["AWS/ApplicationELB","UnHealthyHostCount","TargetGroup","$WEB_TG_DIM","LoadBalancer","$ALB_DIM",{"label":"web unhealthy"}],
              ["AWS/ApplicationELB","UnHealthyHostCount","TargetGroup","$API_TG_DIM","LoadBalancer","$ALB_DIM",{"label":"api unhealthy"}]]}},
 {"type":"metric","x":12,"y":17,"width":12,"height":6,"properties":{"title":"RDS CPU and connections","region":"$AWS_REGION","period":60,"view":"timeSeries","stat":"Average",
   "metrics":[["AWS/RDS","CPUUtilization","DBInstanceIdentifier","$PROJECT-db",{"label":"CPU %"}],
              ["AWS/RDS","DatabaseConnections","DBInstanceIdentifier","$PROJECT-db",{"label":"connections","yAxis":"right"}]]}},
 {"type":"log","x":0,"y":23,"width":24,"height":6,"properties":{"title":"API errors by route (last 3h)","region":"$AWS_REGION","view":"table",
   "query":"SOURCE '/$PROJECT/api' | fields @timestamp, route, res.statusCode as status | filter status >= 500 | stats count(*) as errors by route, status | sort errors desc"}}
]}
EOF
)" >/dev/null

if [[ -n "${BUDGET_EMAIL:-}" ]]; then
  log "budget: \$30/month with an email at 80% actual and 100% forecast"
  if ! "$AWS" budgets describe-budget --account-id "$ACCOUNT_ID" --budget-name "$PROJECT-monthly" >/dev/null 2>&1; then
    "$AWS" budgets create-budget --account-id "$ACCOUNT_ID" \
      --budget '{"BudgetName":"'"$PROJECT"'-monthly","BudgetLimit":{"Amount":"30","Unit":"USD"},"TimeUnit":"MONTHLY","BudgetType":"COST"}' \
      --notifications-with-subscribers '[
        {"Notification":{"NotificationType":"ACTUAL","ComparisonOperator":"GREATER_THAN","Threshold":80,"ThresholdType":"PERCENTAGE"},"Subscribers":[{"SubscriptionType":"EMAIL","Address":"'"$BUDGET_EMAIL"'"}]},
        {"Notification":{"NotificationType":"FORECASTED","ComparisonOperator":"GREATER_THAN","Threshold":100,"ThresholdType":"PERCENTAGE"},"Subscribers":[{"SubscriptionType":"EMAIL","Address":"'"$BUDGET_EMAIL"'"}]}]'
  fi
fi

log "done: https://$AWS_REGION.console.aws.amazon.com/cloudwatch/home?region=$AWS_REGION#dashboards/dashboard/$PROJECT-prod"
