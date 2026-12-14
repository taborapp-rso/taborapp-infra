# TaborApp – infrastruktura (`taborapp-infra`)

Vse, kar je potrebno za zagon sistema **TaborApp** lokalno in v oblaku: docker compose, Helm charti,
izvoz Keycloak realma, Grafana plošča in skripte. Navodila korak za korakom:
[`taborapp-docs/namestitev.md`](https://github.com/taborapp-rso/taborapp-docs/blob/main/namestitev.md).

> Skripte in `docker-compose.yml` gradijo slike iz sosednjih map (`../member-service`, …,
> `../taborapp-frontend`). Vse repozitorije organizacije zato kloniraj v **isto nadrejeno mapo**.

## Vsebina

```
docker-compose.yml          # celoten sistem lokalno -> http://localhost
.env.example                # neobvezne lokalne vrednosti za compose
secrets.example.env         # predloga skrivnosti (prazne vrednosti)
features/                   # zastavice funkcionalnosti za compose
traefik/dynamic.yml         # usmerjanje za compose
keycloak/realm-taborapp.json  # izvoz realma (brez skrivnosti, nadomestni znaki ${KC_...})
grafana/taborapp-dashboard.json  # plošča "TaborApp – pregled" (+ generate-dashboard.py)
load/k6-events.js           # obremenitveni test
helm/
  taborapp-service/         # generični chart mikrostoritve (Deployment, Service, HTTPRoute, ConfigMap,
                            #   zastavice, migracijski Job, ServiceMonitor, probe, HPA)
  taborapp-frontend/        # frontend
  keycloak/                 # Keycloak z uvozom realma
  postgres-dev/             # PostgreSQL za kind (baza + uporabnik na storitev)
  taborapp/                 # krovni chart: Gateway, TLS, values-dev.yaml, values-prod.yaml
  values/                   # vrednosti za Traefik (kind, AKS) in kube-prometheus-stack
start.cmd, stop.cmd       # zagon/ustavitev celotnega okolja (Windows)
scripts/
  start.ps1, stop.ps1       # logika zagonskih skript
  kind-up.sh, kind-down.sh  # lokalna gruča
  create-secrets.sh         # Secreti + ConfigMap realma iz okoljskih spremenljivk
  azure-setup.sh            # vsi viri v Azure + namestitev
  build-push.sh             # gradnja in potisk slik v ACR
  azure-deploy.sh           # helm upgrade z values-prod.yaml
  azure-stop.sh, azure-start.sh  # varčevanje s kreditom
  grafana.sh                # port-forward do Grafane
  demo/                     # demonstracije za zagovor
```

## Zagon z enim klikom (Windows)

`start.cmd` zažene celoten sistem (docker compose ali gruča kind z Grafano), `stop.cmd` ga ustavi.
Logika je v `scripts/start.ps1` in `scripts/stop.ps1`. Podrobnosti: [namestitev.md](https://github.com/taborapp-rso/taborapp-docs/blob/main/namestitev.md).

## Zagon lokalno

```bash
docker compose up --build
```

Aplikacija: <http://localhost>. Testni uporabniki `admin@taborapp.test`, `clan@taborapp.test`,
`novi@taborapp.test` z lokalnim testnim geslom `taborapp123`.

## Kubernetes lokalno (kind)

```bash
scripts/kind-up.sh
```

Aplikacija: <http://localhost:8080>, Grafana: `scripts/grafana.sh`.

## Azure

```bash
LETSENCRYPT_EMAIL=tvoj@e-naslov scripts/azure-setup.sh taborapp-rg westeurope
```

## Preverjanje (»testi«)

```bash
helm lint helm/taborapp -f helm/taborapp/values-dev.yaml
```

```bash
helm template taborapp helm/taborapp -f helm/taborapp/values-prod.yaml > /dev/null
```

```bash
shellcheck -x scripts/*.sh scripts/demo/*.sh
```

## Demonstracije

| Skripta | Zahteva | Kaj pokaže |
|---------|---------|------------|
| `scripts/demo/01-fault-tolerance-member.sh` | 13 | izpad Member Service → prijava z `degraded: true`, breaker, naknadno preverjanje |
| `scripts/demo/02-fault-tolerance-product.sh` | 13 | izpad Product Service → hitri 503, ostalo deluje |
| `scripts/demo/03-health-database.sh` | 11 | izguba baze → pod NotReady, brez ponovnih zagonov |
| `scripts/demo/04-feature-flag.sh` | 14 | sprememba zastavice v ConfigMap brez ponovnega zagona |
| `scripts/demo/05-load-test.sh` | 20 | obremenitveni test k6, opazovanje v Grafani |

Skripte privzeto ciljajo kind (`http://localhost:8080`, `taborapp-dev`). Za Azure:
`BASE_URL=https://... NAMESPACE=taborapp-prod scripts/demo/...`. Z `DEMO_PAUSE=1` skripta med koraki
počaka na Enter.

## Konfiguracija in skrivnosti

- Helm vrednosti in parametri: [konfiguracija.md](https://github.com/taborapp-rso/taborapp-docs/blob/main/konfiguracija.md).
- V tej mapi ni gesel. `secrets.dev.env`, `secrets.prod.env`, `azure.env` in `.env` so v `.gitignore`;
  ustvarijo jih skripte. Privzetki v `docker-compose.yml` so lokalne testne vrednosti.

## API

Storitve so dosegljive prek prehoda; Swagger UI: `/api/members/docs`, `/api/events/docs`,
`/api/products/docs`, `/api/orders/docs`. Glej [api.md](https://github.com/taborapp-rso/taborapp-docs/blob/main/api.md).
