#!/bin/bash
# EC2 start-up script (Amazon Linux 2023). deploy.sh fills in the __PLACEHOLDERS__
# and stores the result in a new launch template version, so the image tag
# travels with the version: rolling back the version rolls back the image.
set -euo pipefail
exec > >(tee -a /var/log/user-data.log) 2>&1
echo "[draftly] user-data start $(date -Is)"

API_IMAGE="__API_IMAGE__"
WEB_IMAGE="__WEB_IMAGE__"
APP_VERSION="__APP_VERSION__"
VERIFY_SIGNATURES="__VERIFY_SIGNATURES__"
GITHUB_REPO="__GITHUB_REPO__"
COMPOSE_VERSION="v2.40.3"
COSIGN_VERSION="v2.6.1"

TOKEN=$(curl -sS -X PUT http://169.254.169.254/latest/api/token -H 'X-aws-ec2-metadata-token-ttl-seconds: 300')
meta() { curl -sS -H "X-aws-ec2-metadata-token: $TOKEN" "http://169.254.169.254/latest/meta-data/$1"; }
AWS_REGION=$(meta placement/region)
INSTANCE_ID=$(meta instance-id)
REGISTRY="${API_IMAGE%%/*}"
export AWS_REGION AWS_DEFAULT_REGION="$AWS_REGION"

# --- Docker, Compose plugin, cosign, CloudWatch agent
dnf install -y -q docker amazon-cloudwatch-agent
systemctl enable --now docker
mkdir -p /usr/local/lib/docker/cli-plugins
curl -fsSL -o /usr/local/lib/docker/cli-plugins/docker-compose \
  "https://github.com/docker/compose/releases/download/${COMPOSE_VERSION}/docker-compose-linux-x86_64"
chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

# Memory metric for the dashboard (CPU comes from EC2 itself).
cat >/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json <<'CW'
{"metrics":{"namespace":"Draftly","append_dimensions":{"InstanceId":"${aws:InstanceId}","AutoScalingGroupName":"${aws:AutoScalingGroupName}"},
 "metrics_collected":{"mem":{"measurement":["mem_used_percent"]},"disk":{"measurement":["used_percent"],"resources":["/"]}}}}
CW
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl -a fetch-config -m ec2 -s \
  -c file:/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json

# --- Secrets: read at boot through the instance role, kept in a root-only file
secret() { aws secretsmanager get-secret-value --secret-id "$1" --query SecretString --output text; }
DB_HOST=$(aws rds describe-db-instances --db-instance-identifier draftly-db --query 'DBInstances[0].Endpoint.Address' --output text)
install -d -m 700 /opt/draftly
umask 077
cat >/opt/draftly/.env <<ENV
DATABASE_URL=postgresql://draftly:$(secret draftly/db-password)@${DB_HOST}:5432/draftly?schema=public&sslmode=require
JWT_SECRET=$(secret draftly/jwt-secret)
NODE_ENV=production
ENV
umask 022

# --- Pull images (and refuse unsigned ones once CD signs them)
aws ecr get-login-password | docker login --username AWS --password-stdin "$REGISTRY"
if [[ "$VERIFY_SIGNATURES" == "true" ]]; then
  curl -fsSL -o /usr/local/bin/cosign \
    "https://github.com/sigstore/cosign/releases/download/${COSIGN_VERSION}/cosign-linux-amd64"
  chmod +x /usr/local/bin/cosign
  for img in "$API_IMAGE" "$WEB_IMAGE"; do
    cosign verify "$img" \
      --certificate-oidc-issuer https://token.actions.githubusercontent.com \
      --certificate-identity "https://github.com/${GITHUB_REPO}/.github/workflows/cd.yml@refs/heads/main" >/dev/null
    echo "[draftly] signature OK for $img"
  done
fi

# --- Start the stack
echo '__COMPOSE_B64__' | base64 -d >/opt/draftly/compose.prod.yaml
cat >/opt/draftly/stack.env <<STACK
API_IMAGE=$API_IMAGE
WEB_IMAGE=$WEB_IMAGE
APP_VERSION=$APP_VERSION
AWS_REGION=$AWS_REGION
INSTANCE_ID=$INSTANCE_ID
STACK
docker compose --env-file /opt/draftly/stack.env -f /opt/draftly/compose.prod.yaml up -d
echo "[draftly] user-data done $(date -Is) version=$APP_VERSION"
