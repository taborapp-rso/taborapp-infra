<#
.SYNOPSIS
  Ustavi lokalno okolje TaborApp (docker compose in gručo kind). Podatki ostanejo.

.EXAMPLE
  .\stop.ps1               # ustavi vse, podatki ostanejo
  .\stop.ps1 -QuitDocker   # na koncu zapre še Docker Desktop (sprosti pomnilnik)
#>
param([switch]$QuitDocker)

$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$Infra = Split-Path -Parent $PSScriptRoot

foreach ($p in @("$env:LOCALAPPDATA\Microsoft\WinGet\Links", "$env:ProgramFiles\Docker\Docker\resources\bin")) {
  if ((Test-Path $p) -and -not (($env:Path -split ";") -contains $p)) { $env:Path = "$p;$env:Path" }
}

function Step($text) { Write-Host ""; Write-Host "==> $text" -ForegroundColor Green }

# Grafana port-forward started by start.ps1
$forwards = Get-CimInstance Win32_Process -Filter "Name = 'kubectl.exe'" |
  Where-Object { $_.CommandLine -like "*port-forward*monitoring-grafana*" }
if ($forwards) {
  Step "Ustavljam povezavo do Grafane"
  $forwards | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

& docker version --format "{{.Server.Version}}" *> $null
if ($LASTEXITCODE -ne 0) {
  Write-Host "Docker ne teče - ni kaj ustaviti."
  exit 0
}

Push-Location $Infra
if (& docker compose ps -q 2>$null) {
  Step "Ustavljam docker compose (podatki ostanejo)"
  & docker compose stop
}
Pop-Location

$state = & docker inspect -f "{{.State.Running}}" taborapp-control-plane 2>$null
if ($LASTEXITCODE -eq 0 -and "$state".Trim() -eq "true") {
  Step "Ustavljam gručo kind (ostane shranjena)"
  & docker stop taborapp-control-plane | Out-Null
}

if ($QuitDocker) {
  Step "Zapiram Docker Desktop"
  Get-Process "Docker Desktop" -ErrorAction SilentlyContinue | Stop-Process -ErrorAction SilentlyContinue
}

Step "Ustavljeno. Ponovni zagon: start.cmd"
exit 0
