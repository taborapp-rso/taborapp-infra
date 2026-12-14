#!/usr/bin/env bash
# Opens Grafana of the current cluster on http://localhost:3000 (Ctrl+C to stop).
# User: admin, password: GRAFANA_ADMIN_PASSWORD from secrets.dev.env / secrets.prod.env.
# Dashboard: Dashboards -> "TaborApp – pregled".
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_tools kubectl
echo "Grafana: http://localhost:3000  (uporabnik: admin)"
kubectl port-forward -n monitoring svc/monitoring-grafana 3000:80
