# Alert test: ShopHighErrorRate. Needs the TEMPORARY route /_boom (answers 500).
param(
    [int]$MaxSeconds = 150,
    [switch]$NoPause
)
. "$PSScriptRoot\00-config.ps1"

Write-Step 'Alert test: ShopHighErrorRate (more than 5% of requests fail with 5xx for 1 minute)'

$code = (& curl.exe -s -o NUL -w '%{http_code}' "$BaseUrl/_boom")
if ($code -ne '500') {
    Write-Fail "GET /_boom returned $code instead of 500."
    Write-Info 'Add this TEMPORARY line at the end of src/routes/web.php, restart app/app2/app3, then run this script again:'
    Write-Info "    Route::get('/_boom', fn () => abort(500));"
    return
}

Write-Info 'Sending a mix of failing (/_boom) and normal (/products) requests. About 50% of them fail.'
Write-Info 'Watch the dashboard: "Error rate", "Server errors" and "Requests by status code" (red) go up.'
$deadline = (Get-Date).AddSeconds($MaxSeconds)
$firing   = $false
$i        = 0
while ((Get-Date) -lt $deadline) {
    & curl.exe -s -o NUL "$BaseUrl/_boom"
    & curl.exe -s -o NUL "$BaseUrl/products"
    $i++
    if (($i % 10) -eq 0) {
        $alert = Get-PromAlerts | Where-Object { $_.labels.alertname -eq 'ShopHighErrorRate' } | Select-Object -First 1
        if ($alert) { Write-Host "[$($alert.state)]" -NoNewline } else { Write-Host '.' -NoNewline }
        if ($alert -and $alert.state -eq 'firing') { $firing = $true; break }
    }
    Start-Sleep -Milliseconds 300
}
Write-Host ''

if ($firing) { Write-Pass 'ShopHighErrorRate is FIRING' } else { Write-Fail "ShopHighErrorRate did not fire within $MaxSeconds seconds" }
if (-not $NoPause) { Read-Host 'Show it on the dashboard, then press Enter (the traffic stops and the alert resolves by itself)' | Out-Null }

Write-Info 'Traffic stopped. Waiting for the alert to resolve (the 1-minute window must empty)...'
if (Wait-PromAlert -Name 'ShopHighErrorRate' -State 'inactive' -TimeoutSec 180) { Write-Pass 'ShopHighErrorRate resolved' }
else { Write-Fail 'ShopHighErrorRate is still active' }
