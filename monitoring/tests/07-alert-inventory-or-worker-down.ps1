# Alert test: a backend service stops (the inventory service OR the workers).
#
#   -Target inventory : stops the inventory service. Prometheus can no longer scrape it,
#                       so the alert ServiceDown (job="inventory") fires.
#   -Target worker    : stops the workers and creates one real order. The order puts messages in
#                       shop.events and nobody processes them, so the alert WorkersNotConsuming fires.
#                       (Workers have no /metrics page, so we detect them through RabbitMQ.
#                       queue:work polls the queue, so RabbitMQ shows 0 consumers even when the workers
#                       are healthy: the rule uses ready > 0 and unacked == 0 instead.)
param(
    [ValidateSet('inventory', 'worker')]
    [string]$Target = 'inventory',
    [int]$ProductId = 3,
    [switch]$NoPause
)
. "$PSScriptRoot\00-config.ps1"

function Get-Unacked {
    Get-PromValue 'sum(rabbitmq_detailed_queue_messages_unacked{queue="shop.events"})'
}

if ($Target -eq 'inventory') {

    Write-Step 'Alert test: ServiceDown for the INVENTORY service (stop inventory)'
    Write-Info 'Rule: up{job="inventory"} == 0 for 30 seconds.'
    Write-Info 'Watch the dashboard: "Services up" shows inventory DOWN and "Firing alerts" goes to 1.'

    $up = Get-PromValue 'up{job="inventory"}'
    if ($up -ne 1) {
        Write-Fail 'The inventory target is not UP before the test (check http://localhost:9090/targets). Nothing was stopped.'
        return
    }

    try {
        Compose stop inventory
        Write-Info 'inventory stopped. Waiting for Prometheus...'
        if (Wait-PromAlert -Name 'ServiceDown' -State 'firing' -Job 'inventory' -TimeoutSec 120) { Write-Pass 'ServiceDown (inventory) is FIRING' }
        else { Write-Fail 'ServiceDown (inventory) did not fire within 120 seconds' }
        if (-not $NoPause) { Read-Host 'Show it on the dashboard (or http://localhost:9090/alerts), then press Enter to start inventory again' | Out-Null }
    }
    finally {
        Compose start inventory
    }

    Write-Info 'inventory started. Waiting for the alert to resolve...'
    if (Wait-PromAlert -Name 'ServiceDown' -State 'inactive' -Job 'inventory' -TimeoutSec 120) { Write-Pass 'ServiceDown (inventory) resolved' }
    else { Write-Fail 'ServiceDown (inventory) is still active after 120 seconds' }
    return
}

# ---- Target = worker ----
Write-Step 'Alert test: WorkersNotConsuming (stop the workers, then create one order)'
Write-Info 'Rule: messages are waiting in shop.events AND none is being processed, for 30 seconds.'
Write-Info 'This creates 1 REAL test order. One order is enough: the rule does not need a big backlog.'

$running = @(& docker compose @ComposeArgs ps worker --status running -q)
if ($running.Count -lt 1) {
    Write-Fail 'No worker is running before the test. Start them first (docker compose up -d worker). Nothing was stopped.'
    return
}
Write-Info "Workers running before the test: $($running.Count)"
Get-ShopLogin | Out-Null

try {
    Compose stop worker
    Write-Info 'Workers stopped: nobody consumes the queue now.'
    $stamp = Get-Date -Format 'HHmmss'
    $order = New-ShopOrder -CorrelationId "worker-down-$stamp" -ProductId $ProductId
    Write-Info "order $($order.data.id) created"
    Start-Sleep -Seconds 12
    $waiting   = Get-PromValue 'rabbitmq_detailed_queue_messages_ready{queue="shop.events"}'
    $unacked   = Get-Unacked
    Write-Info "Messages waiting in shop.events: $waiting | being processed: $unacked"
    if (-not $waiting -or $waiting -lt 1) { Write-Info 'No message is waiting yet: the alert cannot fire without a backlog.' }
    Write-Info 'Watch the dashboard: "Queue size" goes up and "Firing alerts" goes to 1.'
    if (Wait-PromAlert -Name 'WorkersNotConsuming' -State 'firing' -TimeoutSec 120) { Write-Pass 'WorkersNotConsuming is FIRING' }
    else { Write-Fail 'WorkersNotConsuming did not fire within 120 seconds' }
    if (-not $NoPause) { Read-Host 'Show it on the dashboard (or http://localhost:9090/alerts), then press Enter to start the workers again' | Out-Null }
}
finally {
    Compose start worker
}

Write-Info 'Workers started. Waiting for the queue to drain...'
$deadline = (Get-Date).AddSeconds(180)
do {
    Start-Sleep -Seconds 5
    $left = Get-PromValue 'rabbitmq_detailed_queue_messages_ready{queue="shop.events"}'
    Write-Host '.' -NoNewline
} while ($left -gt 0 -and (Get-Date) -lt $deadline)
Write-Host ''
if (-not $left) { Write-Pass 'The queue is empty again' } else { Write-Fail "$left message(s) still waiting" }

if (Wait-PromAlert -Name 'WorkersNotConsuming' -State 'inactive' -TimeoutSec 120) { Write-Pass 'WorkersNotConsuming resolved' }
else { Write-Fail 'WorkersNotConsuming is still active' }