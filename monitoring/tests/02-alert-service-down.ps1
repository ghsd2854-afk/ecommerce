# Alert test: ServiceDown. Stops nginx (the entry point), waits for the alert, then starts it again.
param([switch]$NoPause)
. "$PSScriptRoot\00-config.ps1"

Write-Step 'Alert test: ServiceDown (stop nginx)'
Write-Info 'Watch the dashboard: "Services up" shows shop-app DOWN and "Firing alerts" goes to 1.'

try {
    Compose stop nginx
    Write-Info 'nginx stopped. Waiting for Prometheus (rule: up == 0 for 30 seconds)...'
    if (Wait-PromAlert -Name 'ServiceDown' -State 'firing' -TimeoutSec 120) { Write-Pass 'ServiceDown is FIRING' }
    else { Write-Fail 'ServiceDown did not fire within 120 seconds' }
    if (-not $NoPause) { Read-Host 'Show it on the dashboard (or http://localhost:9090/alerts), then press Enter to start nginx again' | Out-Null }
}
finally {
    Compose start nginx
}

Write-Info 'nginx started. Waiting for the alert to resolve...'
if (Wait-PromAlert -Name 'ServiceDown' -State 'inactive' -TimeoutSec 90) { Write-Pass 'ServiceDown resolved' }
else { Write-Fail 'ServiceDown is still active after 90 seconds' }
