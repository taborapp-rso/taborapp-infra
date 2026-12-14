#!/usr/bin/env bash
# DEMO (requirement 13): Member Service is down -> event registration still succeeds in degraded
# mode, the circuit breaker opens, and after recovery the registration is verified in the background.
set -euo pipefail
# shellcheck source=scripts/demo/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

CLAN="$(token clan@taborapp.test)"
EVENT_ID="$(curl -fsS "$BASE_URL/api/events?limit=1" | first_id)"
REPLICAS="$(kubectl get deploy member-service -n "$NAMESPACE" -o jsonpath='{.spec.replicas}')"
unregister() { curl -s -X DELETE "$BASE_URL/api/events/$EVENT_ID/registrations/me" -H "Authorization: Bearer $CLAN" >/dev/null || true; }
echo "Dogodek: $EVENT_ID"
# start clean: remove an existing registration of the test member (404 is fine)
unregister

step "1) Izpad: kubectl scale deploy member-service --replicas=0"
kubectl scale deploy member-service -n "$NAMESPACE" --replicas=0
kubectl rollout status deploy member-service -n "$NAMESPACE" --timeout=60s
pause

step "2) Prijava na dogodek kljub izpadu -> 201, degraded=true, verified=false"
api POST "/api/events/$EVENT_ID/registrations" "$CLAN"
pause

step "3) Se nekaj klicev, da se circuit breaker odpre (CB_FAIL_MAX napak) - odgovori postanejo hitri"
for _ in 1 2 3; do
  unregister
  api POST "/api/events/$EVENT_ID/registrations" "$CLAN" | tail -1
done

step "4) Metrike Event Service (2 = breaker odprt); enako je vidno na Grafana plošči"
metric event-service taborapp_circuit_breaker_state
metric event-service taborapp_event_registrations_total
echo "Readiness ostane 200 (drugih storitev ne preverja):"
kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/name=event-service
pause

step "5) Okrevanje: member-service nazaj na $REPLICAS replik"
kubectl scale deploy member-service -n "$NAMESPACE" --replicas="$REPLICAS"
kubectl rollout status deploy member-service -n "$NAMESPACE" --timeout=180s

step "6) Čakam na naknadno preverjanje prijave (CB_RESET_SECONDS + REVERIFY_INTERVAL_SECONDS)"
ADMIN="$(token admin@taborapp.test)"
for _ in $(seq 1 30); do
  LIST="$(curl -fsS "$BASE_URL/api/events/$EVENT_ID/registrations" -H "Authorization: Bearer $ADMIN")"
  if ! grep -q '"verified":false' <<<"$LIST"; then
    echo "Vse prijave so preverjene:"
    grep -o '"member_name":"[^"]*","verified":[a-z]*' <<<"$LIST"
    metric event-service taborapp_circuit_breaker_state
    exit 0
  fi
  sleep 5
done
die "Prijava po 150 s še ni preverjena - poglej dnevnike: kubectl logs deploy/event-service -n $NAMESPACE"
