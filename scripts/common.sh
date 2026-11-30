#!/usr/bin/env bash
# shellcheck disable=SC2034 # variables here are used by the scripts that source this file
# Shared settings for the Draftly scripts. Sourced, not executed.
# Resources are found by fixed names, so the scripts work the same from a
# laptop and from GitHub Actions without any state file.

export AWS_REGION="${AWS_REGION:-ap-south-1}"
export AWS_DEFAULT_REGION="$AWS_REGION"
export MSYS_NO_PATHCONV=1 # Git Bash on Windows: keep /draftly/... paths as they are
export PYTHONUTF8=1    # AWS CLI on Windows: allow unicode in command output

AWS="${AWS_CLI:-aws}"
PROJECT=draftly
LT_NAME="$PROJECT-lt"
ASG_NAME="$PROJECT-asg"
ALB_NAME="$PROJECT-alb"
GITHUB_REPO="${GITHUB_REPO:-iishal14/Draftly}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die() {
  log "ERROR: $*" >&2
  exit 1
}
awsq() { "$AWS" "$@" --output text | tr -d '\r'; }

account_id() { awsq sts get-caller-identity --query Account; }
registry() { echo "$(account_id).dkr.ecr.$AWS_REGION.amazonaws.com"; }
alb_dns() { awsq elbv2 describe-load-balancers --names "$ALB_NAME" --query 'LoadBalancers[0].DNSName'; }

# render_user_data TAG VERIFY -> base64 user data on stdout
render_user_data() {
  local tag="$1" verify="$2" reg compose_b64
  reg="$(registry)"
  compose_b64="$(base64 -w0 <"$ROOT_DIR/compose.prod.yaml")"
  sed -e "s|__API_IMAGE__|$reg/$PROJECT-api:$tag|" \
    -e "s|__WEB_IMAGE__|$reg/$PROJECT-web:$tag|" \
    -e "s|__APP_VERSION__|$tag|" \
    -e "s|__VERIFY_SIGNATURES__|$verify|" \
    -e "s|__GITHUB_REPO__|$GITHUB_REPO|" \
    -e "s|__COMPOSE_B64__|$compose_b64|" \
    "$ROOT_DIR/infra/user-data.sh" | base64 -w0
}

# wait_for_refresh REFRESH_ID -> exits non-zero unless the refresh succeeded
wait_for_refresh() {
  local id="$1" status pct reason
  while true; do
    read -r status pct reason < <(awsq autoscaling describe-instance-refreshes --auto-scaling-group-name "$ASG_NAME" \
      --instance-refresh-ids "$id" --query 'InstanceRefreshes[0].[Status,PercentageComplete,StatusReason]')
    log "instance refresh $id: $status ${pct}% ${reason:-}"
    case "$status" in
      Successful) return 0 ;;
      Failed | Cancelled | RollbackSuccessful | RollbackFailed) return 1 ;;
    esac
    sleep 20
  done
}
