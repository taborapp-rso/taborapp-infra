"""Generates grafana/taborapp-dashboard.json. Run: python grafana/generate-dashboard.py

The JSON file is what Grafana loads; this script only keeps it readable and consistent.
"""

import json
from pathlib import Path

DS = {"type": "prometheus", "uid": "${datasource}"}
NS = 'namespace=~"$namespace"'


def panel(panel_id, title, exprs, x, y, w=12, h=8, unit="short", kind="timeseries", description="", **extra):
    targets = [
        {"datasource": DS, "expr": expr, "legendFormat": legend, "refId": chr(ord("A") + i)}
        for i, (expr, legend) in enumerate(exprs)
    ]
    field_defaults = {"unit": unit, "custom": {"fillOpacity": 10, "lineWidth": 2, "showPoints": "never"}}
    field_defaults.update(extra.pop("defaults", {}))
    return {
        "id": panel_id,
        "type": kind,
        "title": title,
        "description": description,
        "datasource": DS,
        "gridPos": {"x": x, "y": y, "w": w, "h": h},
        "targets": targets,
        "fieldConfig": {"defaults": field_defaults, "overrides": []},
        "options": extra.pop("options", {"legend": {"displayMode": "table", "placement": "bottom",
                                                     "calcs": ["mean", "max"]},
                                         "tooltip": {"mode": "multi"}}),
        **extra,
    }


BREAKER_MAPPINGS = [{
    "type": "value",
    "options": {
        "0": {"text": "ZAPRT (deluje)", "color": "green"},
        "1": {"text": "POL-ODPRT (poskus)", "color": "yellow"},
        "2": {"text": "ODPRT (izpad)", "color": "red"},
    },
}]

panels = [
    panel(1, "Zahteve na sekundo (RPS) po storitvah",
          [(f"sum by (service) (rate(http_requests_total{{{NS}}}[1m]))", "{{service}}")],
          0, 0, unit="reqps", description="Število obdelanih zahtev HTTP na sekundo."),
    panel(2, "Latenca p95 po storitvah",
          [(f"histogram_quantile(0.95, sum by (le, service) "
            f"(rate(http_request_duration_highr_seconds_bucket{{{NS}}}[1m])))", "{{service}}")],
          12, 0, unit="s", description="95. percentil trajanja zahtev."),
    panel(3, "Delež napak (5xx)",
          [(f"sum by (service) (rate(http_requests_total{{{NS}, status=~\"5..\"}}[1m])) "
            f"/ sum by (service) (rate(http_requests_total{{{NS}}}[1m]))", "{{service}}")],
          0, 8, unit="percentunit", description="Delež odgovorov s statusom 5xx.",
          defaults={"min": 0, "max": 1}),
    panel(4, "Stanje circuit breakerjev",
          [(f"max by (service, target) (taborapp_circuit_breaker_state{{{NS}}})", "{{service}} → {{target}}")],
          12, 8, kind="state-timeline",
          description="0 = zaprt, 1 = pol-odprt, 2 = odprt.",
          defaults={"mappings": BREAKER_MAPPINGS, "custom": {"fillOpacity": 80, "lineWidth": 0},
                    "color": {"mode": "thresholds"},
                    "thresholds": {"mode": "absolute", "steps": [
                        {"color": "green", "value": None}, {"color": "yellow", "value": 1},
                        {"color": "red", "value": 2}]}},
          options={"showValue": "always", "mergeValues": True, "legend": {"displayMode": "list",
                                                                           "placement": "bottom"}}),
    panel(5, "CPU po podih",
          [(f"sum by (pod) (rate(container_cpu_usage_seconds_total{{{NS}, container!=\"\", "
            f"container!=\"POD\"}}[2m]))", "{{pod}}")],
          0, 16, unit="cores", description="Poraba CPU (jedra). Primerjaj z requests/limits v Helm values."),
    panel(6, "Pomnilnik po podih",
          [(f"sum by (pod) (container_memory_working_set_bytes{{{NS}, container!=\"\", "
            f"container!=\"POD\"}})", "{{pod}}")],
          12, 16, unit="bytes", description="Delovni pomnilnik (working set)."),
    panel(7, "Prijave na dogodke po izidu (na minuto)",
          [(f"sum by (result) (rate(taborapp_event_registrations_total{{{NS}}}[1m])) * 60", "{{result}}")],
          0, 24, description="success, degraded (rezervni scenarij), already_registered, event_full ..."),
    panel(8, "Naročila po izidu (na minuto)",
          [(f"sum by (result) (rate(taborapp_orders_total{{{NS}}}[1m])) * 60", "{{result}}")],
          12, 24, description="success, ordering_unavailable (Product Service nedosegljiv), zts_product ..."),
    panel(9, "Latenca p95 klicev med storitvami",
          [(f"histogram_quantile(0.95, sum by (le, target) "
            f"(rate(taborapp_downstream_request_duration_seconds_bucket{{{NS}}}[1m])))", "→ {{target}}")],
          0, 32, unit="s", description="Trajanje posameznega poskusa klica druge storitve."),
    panel(10, "Pripravljene replike",
          [(f"kube_deployment_status_replicas_ready{{{NS}}}", "{{deployment}}")],
          12, 32, description="Število podov v stanju Ready (pod brez baze izpade iz prometa).",
          defaults={"custom": {"drawStyle": "line", "lineInterpolation": "stepAfter", "fillOpacity": 0,
                               "lineWidth": 2, "showPoints": "never"}, "decimals": 0, "min": 0}),
]

dashboard = {
    "uid": "taborapp-overview",
    "title": "TaborApp – pregled",
    "tags": ["taborapp"],
    "timezone": "browser",
    "schemaVersion": 39,
    "version": 1,
    "refresh": "10s",
    "time": {"from": "now-30m", "to": "now"},
    "templating": {"list": [
        {"name": "datasource", "label": "Vir podatkov", "type": "datasource", "query": "prometheus",
         "current": {}, "hide": 0},
        {"name": "namespace", "label": "Imenski prostor", "type": "query", "datasource": DS,
         "query": {"query": "label_values(http_requests_total, namespace)", "refId": "ns"},
         "definition": "label_values(http_requests_total, namespace)",
         "refresh": 2, "includeAll": True, "allValue": "taborapp.*", "multi": False,
         "current": {"text": "All", "value": "$__all"}, "sort": 1},
    ]},
    "panels": panels,
}

out = Path(__file__).with_name("taborapp-dashboard.json")
out.write_text(json.dumps(dashboard, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
print(f"written {out}")
