#!/usr/bin/env bash
# DEMO (requirement 20): load test with k6 (run from the grafana/k6 container image, nothing to
# install). Watch the "TaborApp – pregled" dashboard in Grafana while it runs.
#
# Usage: scripts/demo/05-load-test.sh [virtual users] [duration]     defaults: 30 60s
# Scenarios: GET /api/events (most of the load) and register/unregister of the test member.
set -euo pipefail
# shellcheck source=scripts/demo/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
require_tools docker

VUS="${1:-30}"
DURATION="${2:-60s}"
# From inside the k6 container "localhost" is the container itself.
K6_URL="${BASE_URL/localhost/host.docker.internal}"
K6_URL="${K6_URL/127.0.0.1/host.docker.internal}"

step "Obremenitveni test: $VUS navideznih uporabnikov, $DURATION, cilj $BASE_URL"
kubectl top pods -n "$NAMESPACE" 2>/dev/null || true
docker run --rm -i -e "BASE_URL=$K6_URL" -e "VUS=$VUS" -e "DURATION=$DURATION" \
  -e "TEST_USER_PASSWORD=$TEST_USER_PASSWORD" grafana/k6:latest run - < load/k6-events.js

step "Poraba virov po testu (kubectl top; podrobno na Grafana plošči)"
kubectl top pods -n "$NAMESPACE" 2>/dev/null || echo "(metrics-server ni nameščen - poglej Grafano)"
