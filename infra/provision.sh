#!/usr/bin/env bash
# shellcheck disable=SC2153 # IDs like PUBLIC_A are assigned through save() via printf -v
# Builds the whole Draftly AWS environment with the AWS CLI.
#
#   ./infra/provision.sh            create anything missing (safe to re-run)
#   ALERT_EMAIL=you@x ./infra/provision.sh
#
# Every resource is tagged project=draftly. IDs are written to infra/outputs.env
# so later scripts (deploy.sh, rollback.sh, teardown.sh) can find them.
set -euo pipefail

export AWS_REGION="${AWS_REGION:-ap-south-1}"
export AWS_DEFAULT_REGION="$AWS_REGION"
export MSYS_NO_PATHCONV=1 # stop Git Bash on Windows rewriting /draftly/... into C:\...
AWS="${AWS_CLI:-aws}"
P=draftly
GITHUB_REPO="${GITHUB_REPO:-iishal14/Draftly}"
# GitHub's immutable OIDC subject names owner and repo with their numeric IDs
# (owner@ownerId/repo@repoId), so a renamed or re-created repo cannot reuse our roles.
GITHUB_REPO_IMMUTABLE="${GITHUB_REPO_IMMUTABLE:-iishal14@207887694/Draftly@1476994261}"
ALERT_EMAIL="${ALERT_EMAIL:-}"
AZ_A="${AWS_REGION}a"
AZ_B="${AWS_REGION}b"
INSTANCE_TYPE="${INSTANCE_TYPE:-t3.small}"
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$HERE/outputs.env"

touch "$OUT"
# shellcheck source=/dev/null
source "$OUT"

log() { printf '\n== %s\n' "$*"; }
save() {
  local key="$1" value="$2"
  grep -v "^${key}=" "$OUT" >"$OUT.tmp" || true
  mv "$OUT.tmp" "$OUT"
  echo "${key}=${value}" >>"$OUT"
  printf -v "$key" '%s' "$value"
  export "${key?}"
}
tags() { echo "ResourceType=$1,Tags=[{Key=Name,Value=$2},{Key=project,Value=$P}]"; }
q() { "$AWS" "$@" --output text | tr -d '\r'; } # strip CR when run from Git Bash on Windows

ACCOUNT_ID="$(q sts get-caller-identity --query Account)"
save ACCOUNT_ID "$ACCOUNT_ID"
save AWS_REGION "$AWS_REGION"

# ---------------------------------------------------------------- network
log "VPC and subnets"
if [[ -z "${VPC_ID:-}" ]]; then
  save VPC_ID "$(q ec2 create-vpc --cidr-block 10.0.0.0/16 --tag-specifications "$(tags vpc $P-vpc)" --query Vpc.VpcId)"
  "$AWS" ec2 modify-vpc-attribute --vpc-id "$VPC_ID" --enable-dns-hostnames '{"Value":true}'
fi

subnet() { # name cidr az var
  local var="$4"
  if [[ -z "${!var:-}" ]]; then
    save "$var" "$(q ec2 create-subnet --vpc-id "$VPC_ID" --cidr-block "$2" --availability-zone "$3" \
      --tag-specifications "$(tags subnet "$P-$1")" --query Subnet.SubnetId)"
  fi
}
subnet public-a 10.0.1.0/24 "$AZ_A" PUBLIC_A
subnet public-b 10.0.2.0/24 "$AZ_B" PUBLIC_B
subnet app-a 10.0.11.0/24 "$AZ_A" APP_A
subnet app-b 10.0.12.0/24 "$AZ_B" APP_B
subnet db-a 10.0.21.0/24 "$AZ_A" DB_A
subnet db-b 10.0.22.0/24 "$AZ_B" DB_B

log "Internet gateway, NAT gateway, routes"
if [[ -z "${IGW_ID:-}" ]]; then
  save IGW_ID "$(q ec2 create-internet-gateway --tag-specifications "$(tags internet-gateway $P-igw)" --query InternetGateway.InternetGatewayId)"
  "$AWS" ec2 attach-internet-gateway --internet-gateway-id "$IGW_ID" --vpc-id "$VPC_ID"
fi
if [[ -z "${PUBLIC_RT:-}" ]]; then
  save PUBLIC_RT "$(q ec2 create-route-table --vpc-id "$VPC_ID" --tag-specifications "$(tags route-table $P-public-rt)" --query RouteTable.RouteTableId)"
  "$AWS" ec2 create-route --route-table-id "$PUBLIC_RT" --destination-cidr-block 0.0.0.0/0 --gateway-id "$IGW_ID" >/dev/null
  for s in "$PUBLIC_A" "$PUBLIC_B"; do "$AWS" ec2 associate-route-table --route-table-id "$PUBLIC_RT" --subnet-id "$s" >/dev/null; done
fi
if [[ -z "${NAT_ID:-}" ]]; then
  save NAT_EIP "$(q ec2 allocate-address --domain vpc --tag-specifications "$(tags elastic-ip $P-nat-eip)" --query AllocationId)"
  save NAT_ID "$(q ec2 create-nat-gateway --subnet-id "$PUBLIC_A" --allocation-id "$NAT_EIP" \
    --tag-specifications "$(tags natgateway $P-nat)" --query NatGateway.NatGatewayId)"
fi
if [[ -z "${PRIVATE_RT:-}" ]]; then
  echo "waiting for NAT gateway $NAT_ID ..."
  "$AWS" ec2 wait nat-gateway-available --nat-gateway-ids "$NAT_ID"
  save PRIVATE_RT "$(q ec2 create-route-table --vpc-id "$VPC_ID" --tag-specifications "$(tags route-table $P-private-rt)" --query RouteTable.RouteTableId)"
  "$AWS" ec2 create-route --route-table-id "$PRIVATE_RT" --destination-cidr-block 0.0.0.0/0 --nat-gateway-id "$NAT_ID" >/dev/null
  for s in "$APP_A" "$APP_B" "$DB_A" "$DB_B"; do "$AWS" ec2 associate-route-table --route-table-id "$PRIVATE_RT" --subnet-id "$s" >/dev/null; done
fi

log "Security groups (ALB -> app -> db, no SSH anywhere)"
sg() { # name description var
  local var="$3"
  if [[ -z "${!var:-}" ]]; then
    save "$var" "$(q ec2 create-security-group --vpc-id "$VPC_ID" --group-name "$P-$1" --description "$2" \
      --tag-specifications "$(tags security-group "$P-$1")" --query GroupId)"
  fi
}
sg alb-sg "Draftly ALB: HTTP from the internet" ALB_SG
sg app-sg "Draftly app instances: only from the ALB" APP_SG
sg db-sg "Draftly RDS: only from app instances" DB_SG
allow() { "$AWS" ec2 authorize-security-group-ingress "$@" >/dev/null 2>&1 || true; }
allow --group-id "$ALB_SG" --protocol tcp --port 80 --cidr 0.0.0.0/0
allow --group-id "$APP_SG" --protocol tcp --port 8080 --source-group "$ALB_SG"
allow --group-id "$APP_SG" --protocol tcp --port 3000 --source-group "$ALB_SG"
allow --group-id "$DB_SG" --protocol tcp --port 5432 --source-group "$APP_SG"

# ---------------------------------------------------------------- data
log "ECR repositories (immutable tags, scan on push)"
for repo in api web; do
  "$AWS" ecr describe-repositories --repository-names "$P-$repo" >/dev/null 2>&1 ||
    "$AWS" ecr create-repository --repository-name "$P-$repo" --image-tag-mutability IMMUTABLE \
      --image-scanning-configuration scanOnPush=true --tags Key=project,Value=$P >/dev/null
  "$AWS" ecr put-lifecycle-policy --repository-name "$P-$repo" --lifecycle-policy-text \
    '{"rules":[{"rulePriority":1,"description":"keep last 30 images","selection":{"tagStatus":"any","countType":"imageCountMoreThan","countNumber":30},"action":{"type":"expire"}}]}' >/dev/null
done
save ECR_REGISTRY "$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"

log "Secrets Manager (DB password, JWT secret)"
rand() { openssl rand -base64 48 | tr -dc 'A-Za-z0-9' | head -c "$1"; }
if ! "$AWS" secretsmanager describe-secret --secret-id $P/db-password >/dev/null 2>&1; then
  "$AWS" secretsmanager create-secret --name $P/db-password --secret-string "$(rand 32)" --tags Key=project,Value=$P >/dev/null
fi
if ! "$AWS" secretsmanager describe-secret --secret-id $P/jwt-secret >/dev/null 2>&1; then
  "$AWS" secretsmanager create-secret --name $P/jwt-secret --secret-string "$(rand 64)" --tags Key=project,Value=$P >/dev/null
fi

log "RDS PostgreSQL 16 (private, single-AZ, db.t4g.micro)"
"$AWS" rds describe-db-subnet-groups --db-subnet-group-name $P-db-subnets >/dev/null 2>&1 ||
  "$AWS" rds create-db-subnet-group --db-subnet-group-name $P-db-subnets --db-subnet-group-description "Draftly DB subnets" \
    --subnet-ids "$DB_A" "$DB_B" --tags Key=project,Value=$P >/dev/null
if ! "$AWS" rds describe-db-instances --db-instance-identifier $P-db >/dev/null 2>&1; then
  "$AWS" rds create-db-instance --db-instance-identifier $P-db --engine postgres --engine-version 16 \
    --db-instance-class db.t4g.micro --allocated-storage 20 --storage-type gp3 \
    --master-username draftly --master-user-password "$(q secretsmanager get-secret-value --secret-id $P/db-password --query SecretString)" \
    --db-name draftly --db-subnet-group-name $P-db-subnets --vpc-security-group-ids "$DB_SG" \
    --no-publicly-accessible --storage-encrypted --no-multi-az \
    --tags Key=project,Value=$P >/dev/null
  echo "RDS creation started (takes ~10 minutes)"
fi
# Recovery and safety settings, applied on every run so an existing instance converges:
# point-in-time recovery, no accidental deletion (teardown.sh lifts it), snapshots keep
# the project tag, and backup/maintenance at night in Pakistan (UTC+5). Free-plan
# accounts are capped at 1 day of backups; on a paid plan set BACKUP_RETENTION_DAYS=7.
"$AWS" rds wait db-instance-available --db-instance-identifier $P-db
"$AWS" rds modify-db-instance --db-instance-identifier $P-db --apply-immediately \
  --backup-retention-period "${BACKUP_RETENTION_DAYS:-1}" --deletion-protection --copy-tags-to-snapshot --auto-minor-version-upgrade \
  --preferred-backup-window 20:00-20:30 --preferred-maintenance-window sun:21:00-sun:21:30 >/dev/null

log "CloudWatch log groups"
for g in api web; do
  "$AWS" logs create-log-group --log-group-name /$P/$g --tags project=$P 2>/dev/null || true
  "$AWS" logs put-retention-policy --log-group-name /$P/$g --retention-in-days 14
done

# ---------------------------------------------------------------- IAM
log "IAM: instance role"
trust_ec2='{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"ec2.amazonaws.com"},"Action":"sts:AssumeRole"}]}'
if ! "$AWS" iam get-role --role-name $P-ec2 >/dev/null 2>&1; then
  "$AWS" iam create-role --role-name $P-ec2 --assume-role-policy-document "$trust_ec2" --tags Key=project,Value=$P >/dev/null
  for pol in AmazonSSMManagedInstanceCore CloudWatchAgentServerPolicy AmazonEC2ContainerRegistryReadOnly; do
    "$AWS" iam attach-role-policy --role-name $P-ec2 --policy-arn "arn:aws:iam::aws:policy/$pol"
  done
  "$AWS" iam create-instance-profile --instance-profile-name $P-ec2 >/dev/null
  "$AWS" iam add-role-to-instance-profile --instance-profile-name $P-ec2 --role-name $P-ec2
fi
"$AWS" iam put-role-policy --role-name $P-ec2 --policy-name read-secrets-and-logs --policy-document "$(
  cat <<EOF
{"Version":"2012-10-17","Statement":[
 {"Effect":"Allow","Action":"secretsmanager:GetSecretValue","Resource":"arn:aws:secretsmanager:$AWS_REGION:$ACCOUNT_ID:secret:$P/*"},
 {"Effect":"Allow","Action":["logs:CreateLogStream","logs:PutLogEvents","logs:DescribeLogStreams"],"Resource":"arn:aws:logs:$AWS_REGION:$ACCOUNT_ID:log-group:/$P/*"},
 {"Effect":"Allow","Action":"rds:DescribeDBInstances","Resource":"*"}
]}
EOF
)"

log "IAM: GitHub OIDC provider and CI / deploy roles"
OIDC_ARN="arn:aws:iam::$ACCOUNT_ID:oidc-provider/token.actions.githubusercontent.com"
"$AWS" iam get-open-id-connect-provider --open-id-connect-provider-arn "$OIDC_ARN" >/dev/null 2>&1 ||
  "$AWS" iam create-open-id-connect-provider --url https://token.actions.githubusercontent.com \
    --client-id-list sts.amazonaws.com --thumbprint-list 6938fd4d98bab03faadb97b34396831e3780aea1 1c58a3a8518e8759bf075b76b750d4f2df264fcd >/dev/null
# trust_gh CONTEXT: only GitHub tokens for our repo in exactly this context (e.g.
# ref:refs/heads/main) may assume the role. Both subject formats are accepted.
trust_gh() {
  cat <<EOF
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Federated":"$OIDC_ARN"},
 "Action":"sts:AssumeRoleWithWebIdentity",
 "Condition":{"StringEquals":{"token.actions.githubusercontent.com:aud":"sts.amazonaws.com",
   "token.actions.githubusercontent.com:sub":["repo:$GITHUB_REPO_IMMUTABLE:$1","repo:$GITHUB_REPO:$1"]}}}]}
EOF
}
# CI pushes images from workflows on main. Deploy jobs run in the "production"
# environment, whose tokens carry the environment subject instead of the branch,
# so environment protection rules (reviewers, branch filter) gate every deploy.
for role in ci deploy; do
  if [[ $role == ci ]]; then sub="ref:refs/heads/main"; else sub="environment:production"; fi
  "$AWS" iam get-role --role-name "$P-$role" >/dev/null 2>&1 ||
    "$AWS" iam create-role --role-name "$P-$role" --assume-role-policy-document "$(trust_gh "$sub")" --tags Key=project,Value="$P" >/dev/null
  "$AWS" iam update-assume-role-policy --role-name "$P-$role" --policy-document "$(trust_gh "$sub")"
done
"$AWS" iam put-role-policy --role-name $P-ci --policy-name push-ecr --policy-document "$(
  cat <<EOF
{"Version":"2012-10-17","Statement":[
 {"Effect":"Allow","Action":"ecr:GetAuthorizationToken","Resource":"*"},
 {"Effect":"Allow","Action":["ecr:BatchCheckLayerAvailability","ecr:InitiateLayerUpload","ecr:UploadLayerPart","ecr:CompleteLayerUpload","ecr:PutImage","ecr:BatchGetImage","ecr:GetDownloadUrlForLayer","ecr:DescribeImages"],
  "Resource":["arn:aws:ecr:$AWS_REGION:$ACCOUNT_ID:repository/$P-api","arn:aws:ecr:$AWS_REGION:$ACCOUNT_ID:repository/$P-web"]}
]}
EOF
)"
"$AWS" iam put-role-policy --role-name $P-deploy --policy-name canary-deploy --policy-document "$(
  cat <<EOF
{"Version":"2012-10-17","Statement":[
 {"Effect":"Allow","Action":["ec2:CreateLaunchTemplateVersion","ec2:DescribeLaunchTemplates","ec2:DescribeLaunchTemplateVersions","ec2:DescribeInstances","ec2:RunInstances","ec2:CreateTags","ec2:DescribeImages","ec2:DescribeSubnets","ec2:DescribeSecurityGroups"],"Resource":"*"},
 {"Effect":"Allow","Action":["ecr:DescribeImages"],"Resource":["arn:aws:ecr:$AWS_REGION:$ACCOUNT_ID:repository/$P-api","arn:aws:ecr:$AWS_REGION:$ACCOUNT_ID:repository/$P-web"]},
 {"Effect":"Allow","Action":"ssm:GetParameter","Resource":"arn:aws:ssm:$AWS_REGION::parameter/aws/service/ami-amazon-linux-latest/*"},
 {"Effect":"Allow","Action":["autoscaling:StartInstanceRefresh","autoscaling:CancelInstanceRefresh","autoscaling:RollbackInstanceRefresh","autoscaling:DescribeInstanceRefreshes","autoscaling:DescribeAutoScalingGroups","autoscaling:UpdateAutoScalingGroup"],"Resource":"*"},
 {"Effect":"Allow","Action":["ssm:SendCommand"],"Resource":["arn:aws:ssm:$AWS_REGION::document/AWS-RunShellScript","arn:aws:ec2:$AWS_REGION:$ACCOUNT_ID:instance/*"],
  "Condition":{"StringEquals":{"ssm:resourceTag/project":"$P"}}},
 {"Effect":"Allow","Action":["ssm:SendCommand"],"Resource":"arn:aws:ssm:$AWS_REGION::document/AWS-RunShellScript"},
 {"Effect":"Allow","Action":["ssm:GetCommandInvocation","ssm:ListCommandInvocations"],"Resource":"*"},
 {"Effect":"Allow","Action":["elasticloadbalancing:DescribeLoadBalancers","elasticloadbalancing:DescribeTargetHealth","elasticloadbalancing:DescribeTargetGroups","cloudwatch:DescribeAlarms"],"Resource":"*"},
 {"Effect":"Allow","Action":"iam:PassRole","Resource":"arn:aws:iam::$ACCOUNT_ID:role/$P-ec2"}
]}
EOF
)"
save CI_ROLE_ARN "arn:aws:iam::$ACCOUNT_ID:role/$P-ci"
save DEPLOY_ROLE_ARN "arn:aws:iam::$ACCOUNT_ID:role/$P-deploy"

# ---------------------------------------------------------------- load balancer
log "ALB, target groups, path routing"
if [[ -z "${ALB_ARN:-}" ]]; then
  save ALB_ARN "$(q elbv2 create-load-balancer --name $P-alb --type application --scheme internet-facing \
    --subnets "$PUBLIC_A" "$PUBLIC_B" --security-groups "$ALB_SG" --tags Key=project,Value=$P \
    --query 'LoadBalancers[0].LoadBalancerArn')"
fi
save ALB_DNS "$(q elbv2 describe-load-balancers --load-balancer-arns "$ALB_ARN" --query 'LoadBalancers[0].DNSName')"
tg() { # name port path var
  local var="$4"
  if [[ -z "${!var:-}" ]]; then
    save "$var" "$(q elbv2 create-target-group --name "$P-$1" --protocol HTTP --port "$2" --vpc-id "$VPC_ID" \
      --health-check-path "$3" --health-check-interval-seconds 10 --healthy-threshold-count 2 \
      --unhealthy-threshold-count 3 --matcher HttpCode=200 --tags Key=project,Value=$P \
      --query 'TargetGroups[0].TargetGroupArn')"
    "$AWS" elbv2 modify-target-group-attributes --target-group-arn "${!var}" \
      --attributes Key=deregistration_delay.timeout_seconds,Value=30 >/dev/null
  fi
}
tg web-tg 8080 /healthz WEB_TG
tg api-tg 3000 /api/health API_TG
if [[ -z "${LISTENER_ARN:-}" ]]; then
  save LISTENER_ARN "$(q elbv2 create-listener --load-balancer-arn "$ALB_ARN" --protocol HTTP --port 80 \
    --default-actions Type=forward,TargetGroupArn="$WEB_TG" --query 'Listeners[0].ListenerArn')"
  "$AWS" elbv2 create-rule --listener-arn "$LISTENER_ARN" --priority 10 \
    --conditions Field=path-pattern,Values='/api/*' --actions Type=forward,TargetGroupArn="$API_TG" >/dev/null
fi

# ---------------------------------------------------------------- alerts
log "SNS topic for alarms"
save TOPIC_ARN "$(q sns create-topic --name $P-alerts --tags Key=project,Value=$P --query TopicArn)"
if [[ -n "$ALERT_EMAIL" ]]; then
  existing="$(q sns list-subscriptions-by-topic --topic-arn "$TOPIC_ARN" --query "Subscriptions[?Endpoint=='$ALERT_EMAIL'].SubscriptionArn")"
  [[ -n "$existing" ]] || "$AWS" sns subscribe --topic-arn "$TOPIC_ARN" --protocol email --notification-endpoint "$ALERT_EMAIL" >/dev/null
fi

log "Done. Outputs in $OUT"
cat "$OUT"
