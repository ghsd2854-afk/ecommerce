# Run this before the demo: is everything up, healthy and quiet?
. "$PSScriptRoot\00-config.ps1"

$script:failed = 0
function Check([string]$Name, [scriptblock]$Test) {
    try   { $detail = & $Test; Write-Pass "$Name $detail" }
    catch { Write-Fail "$Name - $($_.Exception.Message)"; $script:failed++ }
}

Write-Step 'Pre-flight check'

Check 'Shop answers on port 8000' {
    $r = Invoke-WebRequest "$BaseUrl/products" -UseBasicParsing
    if ($r.StatusCode -ne 200) { throw "HTTP $($r.StatusCode)" }
    '(HTTP 200)'
}

foreach ($service in 'nginx', 'app', 'app2', 'app3', 'rabbitmq', 'inventory', 'reverb', 'prometheus', 'grafana') {
    Check "Container $service is running" {
        $ids = @(& docker compose @ComposeArgs ps $service --status running -q)
        if ($ids.Count -lt 1) { throw 'not running' }
        ''
    }
}

Check 'Three workers are running' {
    $ids = @(& docker compose @ComposeArgs ps worker --status running -q)
    if ($ids.Count -ne 3) { throw "expected 3, found $($ids.Count)" }
    '(3/3)'
}

Check 'Prometheus is ready' {
    $r = Invoke-WebRequest "$Prom/-/ready" -UseBasicParsing
    if ($r.StatusCode -ne 200) { throw "HTTP $($r.StatusCode)" }
    ''
}

Check 'Prometheus targets are UP' {
    $targets = (Invoke-RestMethod "$Prom/api/v1/targets").data.activeTargets
    foreach ($job in 'rabbitmq', 'rabbitmq-queues', 'shop-app', 'inventory') {
        $t = $targets | Where-Object { $_.labels.job -eq $job } | Select-Object -First 1
        if (-not $t -or $t.health -ne 'up') { throw "target $job is not up" }
    }
    '(rabbitmq, rabbitmq-queues, shop-app, inventory)'
}

Check 'Alert rules are loaded' {
    $names = (Invoke-RestMethod "$Prom/api/v1/rules").data.groups | ForEach-Object { $_.rules } | ForEach-Object { $_.name }
    foreach ($n in 'ShopHighErrorRate', 'QueueBacklog', 'ServiceDown', 'WorkersNotConsuming') {
        if ($names -notcontains $n) { throw "rule $n is missing" }
    }
    '(ShopHighErrorRate, QueueBacklog, ServiceDown, WorkersNotConsuming)'
}

Check 'No alert is firing' {
    $firing = @(Get-PromAlerts | Where-Object { $_.state -eq 'firing' })
    if ($firing.Count -gt 0) { throw "$($firing.Count) alert(s) firing: $($firing.labels.alertname -join ', ')" }
    ''
}

Check 'Grafana has the Shop - Monitoring dashboard' {
    $auth  = @{ Authorization = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes('admin:admin')) }
    $found = @(Invoke-RestMethod "$Grafana/api/search?query=Shop" -Headers $auth | Where-Object { $_.title -eq 'Shop - Monitoring' })
    if ($found.Count -lt 1) { throw 'dashboard not found (is the admin password still admin?)' }
    ''
}

$waiting = Get-PromValue 'rabbitmq_detailed_queue_messages_ready{queue="shop.events"}'
$failedQ = Get-PromValue 'rabbitmq_detailed_queue_messages_ready{queue="shop.events.failed"}'
if ($waiting -gt 0) { Write-Info "shop.events has $waiting waiting message(s)" }
if ($failedQ -gt 0) { Write-Info "shop.events.failed has $failedQ message(s): purge it in RabbitMQ (localhost:15672) for a clean graph" }

Write-Host ''
if ($script:failed -eq 0) { Write-Pass 'Ready for the demo' } else { Write-Fail "$($script:failed) check(s) failed" }
