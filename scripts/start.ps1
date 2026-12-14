<#
.SYNOPSIS
  Zažene celoten sistem TaborApp lokalno (Windows).

.DESCRIPTION
  Način "compose": docker compose (vse storitve, baze, Keycloak, frontend) -> http://localhost
  Način "kind":    lokalna gruča Kubernetes z Helm charti, Traefikom (Gateway API),
                   Prometheusom in Grafano -> http://localhost:8080, Grafana http://localhost:3000

  Skripta po potrebi zažene Docker Desktop, počaka, da so storitve pripravljene, in odpre brskalnik.
  Načina ne tečeta hkrati (premalo pomnilnika za Docker): ob zagonu enega se drugi ustavi.

.EXAMPLE
  .\start.ps1                 # vpraša za način
  .\start.ps1 compose
  .\start.ps1 kind -Rebuild   # ponovno zgradi slike in posodobi namestitev na gruči
#>
param(
  [ValidateSet("", "compose", "kind")]
  [string]$Mode = "",
  [switch]$Rebuild,   # ponovno zgradi slike (po spremembi kode)
  [switch]$NoBrowser  # ne odpri brskalnika
)

$ErrorActionPreference = "Continue"   # native tools write to stderr; exit codes are checked explicitly
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$Infra = Split-Path -Parent $PSScriptRoot
$Cluster = "taborapp"
$NodeContainer = "taborapp-control-plane"
$Namespace = "taborapp-dev"
$Deployments = @("member-service", "event-service", "product-service", "order-service", "frontend", "keycloak")

# Tools installed with winget / Docker Desktop / Git may be missing from PATH in an old window.
$extraPaths = @(
  "$env:LOCALAPPDATA\Microsoft\WinGet\Links",
  "$env:ProgramFiles\Docker\Docker\resources\bin",
  "$env:ProgramFiles\Git\bin"
)
foreach ($p in $extraPaths) {
  if ((Test-Path $p) -and -not (($env:Path -split ";") -contains $p)) { $env:Path = "$p;$env:Path" }
}

function Step($text) { Write-Host ""; Write-Host "==> $text" -ForegroundColor Green }
function Info($text) { Write-Host "    $text" }
function Warn($text) { Write-Host "[opozorilo] $text" -ForegroundColor Yellow }
function Fail($text) { Write-Host "[napaka] $text" -ForegroundColor Red; exit 1 }

function Require($tool) {
  if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
    Fail "Manjka orodje '$tool'. Navodila za namestitev: taborapp-docs\namestitev.md"
  }
}

function Test-Docker {
  & docker version --format "{{.Server.Version}}" *> $null
  return ($LASTEXITCODE -eq 0)
}

function Start-DockerEngine {
  if (Test-Docker) { return }
  Step "Zaganjam Docker Desktop"
  $exe = "$env:ProgramFiles\Docker\Docker\Docker Desktop.exe"
  if (-not (Test-Path $exe)) { Fail "Docker Desktop ni nameščen ($exe)." }
  Start-Process -FilePath $exe | Out-Null
  $deadline = (Get-Date).AddMinutes(4)
  while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 5
    if (Test-Docker) { Info "Docker teče."; return }
    Write-Host "." -NoNewline
  }
  Fail "Docker se ni zagnal v 4 minutah. Zaženi Docker Desktop ročno in poskusi znova."
}

# Waits until the URL answers with HTTP 200.
function Wait-Http($url, $label, [int]$minutes = 5) {
  Info "čakam na $label ($url) ..."
  $deadline = (Get-Date).AddMinutes($minutes)
  while ((Get-Date) -lt $deadline) {
    try {
      $r = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 5
      if ($r.StatusCode -eq 200) { Info "$label je pripravljen."; return $true }
    } catch { }
    Start-Sleep -Seconds 3
  }
  Warn "$label se ni odzval v $minutes minutah."
  return $false
}

function Test-NodeRunning {
  $state = & docker inspect -f "{{.State.Running}}" $NodeContainer 2>$null
  return ($LASTEXITCODE -eq 0 -and "$state".Trim() -eq "true")
}

function Test-ClusterExists {
  $clusters = & kind get clusters 2>$null
  return (($clusters -split "`n") | ForEach-Object { $_.Trim() }) -contains $Cluster
}

function Stop-Compose {
  Push-Location $Infra
  $running = & docker compose ps -q 2>$null
  if ($running) {
    Step "Ustavljam docker compose (podatki ostanejo)"
    & docker compose stop | Out-Null
  }
  Pop-Location
}

function Stop-KindNode {
  if (Test-NodeRunning) {
    Step "Ustavljam gručo kind (ostane shranjena za naslednji zagon)"
    & docker stop $NodeContainer | Out-Null
  }
}

function Invoke-KindUp([bool]$skipBuild) {
  $bash = "$env:ProgramFiles\Git\bin\bash.exe"
  if (-not (Test-Path $bash)) { Fail "Manjka Git Bash ($bash), potreben za scripts/kind-up.sh." }
  if ($skipBuild) { $env:SKIP_BUILD = "1" } else { Remove-Item Env:SKIP_BUILD -ErrorAction SilentlyContinue }
  Push-Location $Infra
  & $bash "scripts/kind-up.sh"
  $code = $LASTEXITCODE
  Pop-Location
  Remove-Item Env:SKIP_BUILD -ErrorAction SilentlyContinue
  if ($code -ne 0) { Fail "scripts/kind-up.sh se je končal z napako ($code). Poglej izpis zgoraj." }
}

function Wait-ApiServer([int]$minutes = 3) {
  $deadline = (Get-Date).AddMinutes($minutes)
  while ((Get-Date) -lt $deadline) {
    & kubectl get --raw /readyz --request-timeout=5s *> $null
    if ($LASTEXITCODE -eq 0) { return $true }
    Start-Sleep -Seconds 5
  }
  return $false
}

function Start-GrafanaForward {
  & kubectl get namespace monitoring *> $null
  if ($LASTEXITCODE -ne 0) { return $false }
  Get-CimInstance Win32_Process -Filter "Name = 'kubectl.exe'" |
    Where-Object { $_.CommandLine -like "*port-forward*monitoring-grafana*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  Start-Process -FilePath "kubectl" -ArgumentList "port-forward -n monitoring svc/monitoring-grafana 3000:80" -WindowStyle Hidden | Out-Null
  return $true
}

function Read-EnvValue($file, $key) {
  if (-not (Test-Path $file)) { return $null }
  $line = Get-Content $file | Where-Object { $_ -like "$key=*" } | Select-Object -First 1
  if ($line) { return $line.Substring($key.Length + 1) }
  return $null
}

# ------------------------------------------------------------------------------------------------

Write-Host ""
Write-Host "TaborApp - zagon lokalnega okolja" -ForegroundColor Cyan

if (-not $Mode) {
  Write-Host ""
  Write-Host "  [1] docker compose  - hitro (~2 min), aplikacija na http://localhost"
  Write-Host "  [2] Kubernetes kind - Helm, Traefik, Prometheus + Grafana, http://localhost:8080"
  Write-Host "                        (prvič ~15 min, nato ~3 min)"
  $choice = Read-Host "Izberi 1 ali 2 [1]"
  $Mode = if ($choice -eq "2") { "kind" } else { "compose" }
}

Require docker
Start-DockerEngine

if ($Mode -eq "compose") {
  Stop-KindNode
  Step "Zaganjam docker compose (4 storitve, PostgreSQL, Keycloak, Traefik, frontend)"
  Push-Location $Infra
  $composeArgs = @("compose", "up", "-d")
  if ($Rebuild) { $composeArgs += "--build" }
  & docker @composeArgs
  $code = $LASTEXITCODE
  Pop-Location
  if ($code -ne 0) { Fail "docker compose up ni uspel." }

  Step "Čakam, da so storitve pripravljene"
  $ok = (Wait-Http "http://127.0.0.1/api/events?limit=1" "API (event-service)") -and
        (Wait-Http "http://127.0.0.1/auth/realms/taborapp/.well-known/openid-configuration" "Keycloak")
  if (-not $ok) { Warn "Stanje preveri z: docker compose ps   in   docker compose logs <storitev>" }

  $url = "http://localhost"
  Step "TaborApp teče"
  Info "Aplikacija:        $url"
  Info "Swagger UI:        $url/api/members/docs  (tudi /api/events, /api/products, /api/orders)"
  Info "Keycloak konzola:  $url/auth  (admin / admin_dev_pw - lokalno testno geslo)"
  Info "Testni uporabniki: admin@taborapp.test, clan@taborapp.test, novi@taborapp.test"
  Info "                   geslo taborapp123 (lokalno testno geslo)"
  Info "Ustavitev:         stop.cmd"
  if (-not $NoBrowser) { Start-Process $url }
  exit 0
}

# ---------------------------------------------------------------- kind
foreach ($tool in @("kind", "kubectl", "helm")) { Require $tool }
Stop-Compose

$needInstall = $true
if (Test-ClusterExists) {
  if (-not (Test-NodeRunning)) {
    Step "Zaganjam obstoječo gručo kind"
    & docker start $NodeContainer | Out-Null
  }
  & kubectl config use-context "kind-$Cluster" | Out-Null
  Step "Čakam na Kubernetes API"
  if (Wait-ApiServer 4) {
    $needInstall = [bool]$Rebuild
  } else {
    Warn "Gruča se ne odziva."
    $answer = Read-Host "Gručo izbrišem in ustvarim na novo? Izgubijo se lokalni testni podatki v njej. [d/N]"
    if ($answer -notmatch "^[dDyY]") { Fail "Prekinjeno. Gručo lahko odstraniš s scripts/kind-down.sh." }
    & kind delete cluster --name $Cluster
  }
}

if ($needInstall) {
  Step "Nameščam gručo kind in aplikacijo (scripts/kind-up.sh)"
  $imagesExist = $true
  foreach ($img in @("member-service:dev", "event-service:dev", "product-service:dev", "order-service:dev", "taborapp-frontend:dev")) {
    & docker image inspect $img *> $null
    if ($LASTEXITCODE -ne 0) { $imagesExist = $false }
  }
  Invoke-KindUp ($imagesExist -and -not $Rebuild)
} else {
  Step "Čakam, da so podi pripravljeni"
  foreach ($d in $Deployments) {
    & kubectl rollout status "deployment/$d" -n $Namespace --timeout=300s
  }
}

$null = Wait-Http "http://127.0.0.1:8080/api/events?limit=1" "API prek Traefika" 5
$grafana = Start-GrafanaForward

$url = "http://localhost:8080"
$grafanaPassword = Read-EnvValue (Join-Path $Infra "secrets.dev.env") "GRAFANA_ADMIN_PASSWORD"
$testPassword = Read-EnvValue (Join-Path $Infra "secrets.dev.env") "TEST_USER_PASSWORD"
Step "TaborApp teče na gruči kind"
Info "Aplikacija:        $url"
Info "Swagger UI:        $url/api/members/docs  (tudi /api/events, /api/products, /api/orders)"
Info "Testni uporabniki: admin@taborapp.test, clan@taborapp.test, novi@taborapp.test (geslo $testPassword)"
if ($grafana) {
  Info "Grafana:           http://localhost:3000  (admin / $grafanaPassword), plošča 'TaborApp - pregled'"
}
Info "Stanje:            kubectl get pods -n $Namespace"
Info "Demonstracije:     taborapp-infra\scripts\demo\  (v Git Bashu)"
Info "Ustavitev:         stop.cmd"
if (-not $NoBrowser) {
  Start-Process $url
  if ($grafana) { Start-Sleep -Seconds 2; Start-Process "http://localhost:3000" }
}
exit 0
