# Alert test: QueueBacklog. Stops the workers, creates orders (each publishes messages), waits for the alert.
param(
    [int]$Orders = 5,
    [int]$ProductId = 3,
    [switch]$NoPause
)
. "$PSScriptRoot\00-config.ps1"

Write-Step 'Alert test: QueueBacklog (stop the workers, then create orders)'
Write-Info 'Rule: more than 5 messages waiting in shop.events for 1 minute.'
Write-Info "This creates $Orders REAL test orders (product $ProductId, quantity 1 each)."
Get-ShopLogin | Out-Null

try {
    Compose stop worker
    Write-Info 'Workers stopped: nobody consumes the queue now.'
    $stamp = Get-Date -Format 'HHmmss'
    1..$Orders | ForEach-Object {
        $order = New-ShopOrder -CorrelationId "queue-demo-$stamp-$_" -ProductId $ProductId
        Write-Info "order $($order.data.id) created"
    }
    Start-Sleep -Seconds 12
    $waiting = Get-PromValue 'rabbitmq_detailed_queue_messages_ready{queue="shop.events"}'
    Write-Info "Messages waiting in shop.events: $waiting (the alert threshold is more than 5)"
    if ($waiting -le 5) { Write-Info 'Not enough messages yet. If the alert does not fire, run again with -Orders 8' }
    Write-Info 'Watch the dashboard: "Queue size" climbs above the dashed line.'
    if (Wait-PromAlert -Name 'QueueBacklog' -State 'firing' -TimeoutSec 150) { Write-Pass 'QueueBacklog is FIRING' }
    else { Write-Fail 'QueueBacklog did not fire within 150 seconds' }
    if (-not $NoPause) { Read-Host 'Show it on the dashboard, then press Enter to start the workers again' | Out-Null }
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

if (Wait-PromAlert -Name 'QueueBacklog' -State 'inactive' -TimeoutSec 120) { Write-Pass 'QueueBacklog resolved' }
else { Write-Fail 'QueueBacklog is still active' }
