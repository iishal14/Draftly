#!/usr/bin/env bash
# Smoke test a live Draftly deployment through the load balancer.
#
#   scripts/smoke-test.sh [base-url]      default: the draftly-alb DNS name
#
# 1. Every health endpoint must answer 200 (retries while targets warm up).
# 2. The full API walk-through (tests/api) runs with Newman; any failed
#    assertion makes this script exit non-zero, which fails CD stage 12.
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname "$0")/common.sh"

BASE="${1:-http://$(alb_dns)}"
BASE="${BASE%/}"
log "smoke testing $BASE"

check() {
  local path="$1" tries=0
  until curl -fsS --max-time 5 "$BASE$path" >/dev/null; do
    tries=$((tries + 1))
    ((tries < 18)) || die "$path never became healthy"
    sleep 10
  done
  log "OK  $path"
}
check /healthz
check /api/health
check /api/ready
check /

VERSION="$(curl -fsS "$BASE/api/health" | sed -n 's/.*"version":"\([^"]*\)".*/\1/p')"
log "live API version: ${VERSION:-unknown}"
if [[ -n "${EXPECT_VERSION:-}" && "$VERSION" != "$EXPECT_VERSION" ]]; then
  die "expected version $EXPECT_VERSION but the load balancer serves $VERSION"
fi

mkdir -p "$ROOT_DIR/reports"
cd "$ROOT_DIR" # relative paths keep Newman happy on Windows (Git Bash) as well as Linux
npx --yes newman@6 run tests/api/draftly.postman_collection.json \
  --env-var "APIURL=$BASE/api" \
  --reporters cli,junit --reporter-junit-export reports/newman.xml \
  --bail failure
log "smoke test passed"
