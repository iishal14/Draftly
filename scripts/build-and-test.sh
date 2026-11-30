#!/usr/bin/env bash
# One command for developers and CI: install, lint, format check, unit tests
# with coverage, then build both Docker images.
#
#   scripts/build-and-test.sh            everything
#   SKIP_DOCKER=1 scripts/build-and-test.sh
#   IMAGE_TAG=abc123 scripts/build-and-test.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAG="${IMAGE_TAG:-local}"

step() { printf '\n\033[1m== %s\033[0m\n' "$*"; }

for svc in api web; do
  step "$svc: install"
  (cd "$ROOT/$svc" && npm ci --no-audit --no-fund)
  [[ "$svc" == api ]] && (cd "$ROOT/api" && npx prisma generate >/dev/null)
  step "$svc: lint"
  (cd "$ROOT/$svc" && npm run lint)
  step "$svc: format check"
  (cd "$ROOT/$svc" && npm run format)
  step "$svc: unit tests"
  (cd "$ROOT/$svc" && npm test)
done

if [[ -z "${SKIP_DOCKER:-}" ]]; then
  for svc in api web; do
    step "$svc: docker build draftly-$svc:$TAG"
    docker build -t "draftly-$svc:$TAG" "$ROOT/$svc"
  done
fi

step "all checks passed"
