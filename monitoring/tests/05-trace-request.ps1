# Follows ONE request through the app, the inventory service (gRPC) and the worker (RabbitMQ) by its correlation id.
param(
    [string]$CorrelationId = ('trace-' + (Get-Date -Format 'yyyyMMdd-HHmmss')),
    [int]$WaitSeconds = 20,
    [switch]$NoOrder
)
. "$PSScriptRoot\00-config.ps1"

Write-Step "Tracing one request by its correlation id: $CorrelationId"

if (-not $NoOrder) {
    $order = New-ShopOrder -CorrelationId $CorrelationId
    Write-Pass "Order $($order.data.id) created with POST /api/v1/orders"
    Write-Info "Waiting $WaitSeconds seconds so the worker jobs finish (the e-mail job takes about 15 seconds)..."
    Start-Sleep -Seconds $WaitSeconds
}

$rows = Get-Trace -CorrelationId $CorrelationId
if ($rows.Count -eq 0) {
    Write-Fail "No log line carries the correlation id $CorrelationId"
    return
}


$rows | Format-Table time, service, instance, message, rpc, job, status, duration_ms -AutoSize -Wrap

$services = @($rows | ForEach-Object { $_.service } | Select-Object -Unique)
Write-Info ("Services that logged this request: " + ($services -join ', '))
foreach ($expected in 'shop-app', 'shop-inventory', 'shop-worker') {
    if ($services -contains $expected) { Write-Pass "$expected logged this request" }
    else { Write-Fail "$expected did not log this request" }
}
