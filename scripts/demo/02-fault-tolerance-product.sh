#!/usr/bin/env bash
# DEMO (requirement 13): Product Service is down -> ordering fails FAST with a clear 503,
# while the rest of the application keeps working.
set -euo pipefail
# shellcheck source=scripts/demo/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

CLAN="$(token clan@taborapp.test)"
PRODUCT_ID="$(curl -fsS "$BASE_URL/api/products?origin=ROD&limit=1" | first_id)"
REPLICAS="$(kubectl get deploy product-service -n "$NAMESPACE" -o jsonpath='{.spec.replicas}')"
ORDER="{\"items\":[{\"product_id\":\"$PRODUCT_ID\",\"quantity\":1}],\"note\":\"demo\"}"

step "0) Normalno stanje: naročilo uspe (201)"
api POST /api/orders "$CLAN" "$ORDER" | tail -1
pause

step "1) Izpad: kubectl scale deploy product-service --replicas=0"
kubectl scale deploy product-service -n "$NAMESPACE" --replicas=0
kubectl rollout status deploy product-service -n "$NAMESPACE" --timeout=60s

step "2) Naročila: najprej 503 po ponovnih poskusih, po odprtju breakerja 503 v nekaj milisekundah"
for _ in 1 2 3 4; do api POST /api/orders "$CLAN" "$ORDER"; done
pause

step "3) Ostala aplikacija deluje (dogodki, moja naročila)"
api GET "/api/events?limit=1" "" | tail -1
api GET "/api/orders/me?limit=1" "$CLAN" | tail -1

step "4) Metrike Order Service (2 = breaker odprt)"
metric order-service taborapp_circuit_breaker_state
metric order-service taborapp_orders_total
pause

step "5) Okrevanje: product-service nazaj na $REPLICAS replik; po CB_RESET_SECONDS naročanje spet deluje"
kubectl scale deploy product-service -n "$NAMESPACE" --replicas="$REPLICAS"
kubectl rollout status deploy product-service -n "$NAMESPACE" --timeout=180s
for _ in $(seq 1 20); do
  CODE="$(curl -s -w '\n%{http_code}' -X POST "$BASE_URL/api/orders" \
    -H "Authorization: Bearer $CLAN" -H 'Content-Type: application/json' -d "$ORDER" | tail -n 1)"
  echo "POST /api/orders -> $CODE"
  [[ "$CODE" == "201" ]] && { metric order-service taborapp_circuit_breaker_state; exit 0; }
  sleep 5
done
die "Naročanje po 100 s še ne deluje."
