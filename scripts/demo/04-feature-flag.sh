#!/usr/bin/env bash
# DEMO (requirement 14): a feature flag is changed in a ConfigMap -> behaviour changes without a
# rebuild, without a redeploy and without restarting the pod.
# Flag: zts_shop_enabled of product-service (false hides the ZTS products from the catalogue).
set -euo pipefail
# shellcheck source=scripts/demo/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

zts_count() { curl -fsS "$BASE_URL/api/products?origin=ZTS" | sed -n 's/.*"total":\([0-9]*\).*/\1/p'; }
set_flag() {
  kubectl patch configmap product-service-features -n "$NAMESPACE" --type merge \
    -p "{\"data\":{\"features.yaml\":\"zts_shop_enabled: $1\\n\"}}"
}
wait_for() { # <expected: zero|nonzero>
  for i in $(seq 1 40); do
    COUNT="$(zts_count)"
    echo "  po $((i * 5)) s: izdelkov ZTS v katalogu = $COUNT"
    if [[ "$1" == "zero" && "$COUNT" == "0" ]] || [[ "$1" == "nonzero" && "$COUNT" != "0" ]]; then return 0; fi
    sleep 5
  done
  die "Sprememba zastavice se ni uveljavila v 200 s."
}
restarts() { kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/name=product-service \
  -o custom-columns=POD:.metadata.name,RESTARTS:.status.containerStatuses[0].restartCount,STARTED:.status.startTime; }

step "0) Začetno stanje"
echo "Izdelkov ZTS v katalogu: $(zts_count)"
restarts

step "1) kubectl patch configmap product-service-features: zts_shop_enabled=false"
set_flag false
echo "Kubelet posodobi priklopljeno datoteko (do ~60 s), storitev jo prebere vsakih 30 s."
wait_for zero
pause

step "2) Isti podi, brez ponovnih zagonov"
restarts

step "3) Zastavico vrnem na true"
set_flag true
wait_for nonzero
echo "Opomba: naslednji 'helm upgrade' ConfigMap nastavi na vrednost iz values-*.yaml."
