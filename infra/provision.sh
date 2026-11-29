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
    --no-publicly-accessible --backup-retention-period 1 --storage-encrypted --no-multi-az \
    --tags Key=project,Value=$P >/dev/null
  echo "RDS creation started (takes ~10 minutes)"
fi

log "CloudWatch log groups"
for g in api web; do
  "$AWS" logs create-log-group --log-group-name /$P/$g --tags project=$P 2>/dev/null || true
  "$AWS" logs put-retention-policy --log-group-name /$P/$g --retention-in-days 14
done

log "Done. Outputs in $OUT"
cat "$OUT"
