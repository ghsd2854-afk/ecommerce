#requires -Version 5.1
<#
Requirement 5 - Mail idempotency concurrency probe
Run from: C:\Users\DELL\Desktop\ecommerce-platform

This test dispatches fake jobs only. MailIdempotencyProbe uses a 300ms pause
instead of a mail transport; it must not send real emails.

Expected for 10 unique keys x 3 deliveries:
- 30 jobs are queued
- exactly 10 SENT lines
- exactly 20 SKIPPED lines
- every key has exactly 1 SENT and 2 SKIPPED
- multiple worker hostnames should appear if all three workers share the queue

The test uses a unique time-based batch id printed by the Artisan command.
#>

$ErrorActionPreference = "Stop"
$keys = 10
$copies = 3
$expectedTotal = $keys * $copies

Write-Host "Checking worker containers..." -ForegroundColor Cyan
$workerRows = & docker compose ps --all --format json worker
if ($LASTEXITCODE -ne 0) { throw "docker compose ps failed." }

$workers = @()
foreach ($line in $workerRows) {
    if ($line.Trim()) {
        try { $workers += ($line | ConvertFrom-Json) } catch {}
    }
}
if ($workers.Count -eq 0) {
    Write-Host "Could not parse Compose JSON output. Showing worker status instead:"
    & docker compose ps -a worker
    throw "Could not verify worker containers. Start all three workers, then rerun."
}

$running = @($workers | Where-Object { $_.State -match "^running$|^Up" })
Write-Host "Worker containers discovered: $($workers.Count)"
Write-Host "Running workers: $($running.Count)"
$workers | ForEach-Object {
    Write-Host ("  {0} | state={1} | status={2}" -f $_.Name, $_.State, $_.Status)
}
if ($running.Count -lt 3) {
    throw "Expected 3 running worker containers. Start the stopped worker before testing."
}

Write-Host ""
Write-Host "Dispatching $expectedTotal fake jobs ($keys keys x $copies copies)..." -ForegroundColor Cyan
$dispatchOutput = & docker compose exec -T app php artisan shop:mail-probe $keys $copies 2>&1
$dispatchExit = $LASTEXITCODE
$dispatchOutput | ForEach-Object { Write-Host $_ }
if ($dispatchExit -ne 0) { throw "Mail probe command failed with exit code $dispatchExit." }

$batchMatch = ($dispatchOutput | Out-String) | Select-String -Pattern 'batch=(\d+)'
if (-not $batchMatch) { throw "Could not read batch id from Artisan output." }
$batch = $batchMatch.Matches[0].Groups[1].Value
Write-Host "Batch id: $batch"

# The jobs each pause 300ms. Allow time for queue consumption and log flushing.
Start-Sleep -Seconds 8

Write-Host ""
Write-Host "Reading worker logs for this batch..." -ForegroundColor Cyan
$logLines = & docker compose logs --since 3m --no-color worker 2>&1
if ($LASTEXITCODE -ne 0) { throw "Could not read worker logs." }

$pattern = "MAILPROBE batch=$([regex]::Escape($batch)) key=(\d+) result=(SENT|SKIPPED) worker=([^\s]+)"
$matches = @()
foreach ($line in $logLines) {
    $m = [regex]::Match([string]$line, $pattern)
    if ($m.Success) {
        $matches += [pscustomobject]@{
            Key = [int]$m.Groups[1].Value
            Result = $m.Groups[2].Value
            Worker = $m.Groups[3].Value
        }
    }
}

$sent = @($matches | Where-Object Result -eq "SENT").Count
$skipped = @($matches | Where-Object Result -eq "SKIPPED").Count
$total = $matches.Count
$workerNames = @($matches | Select-Object -ExpandProperty Worker -Unique)

Write-Host ""
Write-Host "========== RESULT ==========" -ForegroundColor Cyan
Write-Host "Expected total: $expectedTotal"
Write-Host "Observed total: $total"
Write-Host "SENT:           $sent (expected $keys)"
Write-Host "SKIPPED:        $skipped (expected $($keys * ($copies - 1)))"
Write-Host "Workers seen:   $($workerNames -join ', ')"

$keyResults = for ($k = 1; $k -le $keys; $k++) {
    $rows = @($matches | Where-Object Key -eq $k)
    [pscustomobject]@{
        Key = $k
        Total = $rows.Count
        Sent = @($rows | Where-Object Result -eq "SENT").Count
        Skipped = @($rows | Where-Object Result -eq "SKIPPED").Count
        Workers = (@($rows | Select-Object -ExpandProperty Worker -Unique) -join ",")
    }
}
$keyResults | Format-Table -AutoSize

$badKeys = @($keyResults | Where-Object { $_.Total -ne $copies -or $_.Sent -ne 1 -or $_.Skipped -ne ($copies - 1) })

if ($total -eq $expectedTotal -and $sent -eq $keys -and $skipped -eq ($keys * ($copies - 1)) -and $badKeys.Count -eq 0) {
    Write-Host "PASS: each fake email key was processed once; duplicate deliveries were skipped." -ForegroundColor Green
} else {
    Write-Host "INCOMPLETE/FAIL: expected one SENT and two SKIPPED for every key." -ForegroundColor Red
    Write-Host "Show the raw lines for this batch:"
    $logLines | Select-String -Pattern "MAILPROBE batch=$([regex]::Escape($batch))"
    throw "Idempotency probe did not produce the expected counts. Check RabbitMQ/worker logs."
}

if ($workerNames.Count -lt 2) {
    Write-Warning "Only one worker hostname appeared. The idempotency result may be valid, but this run did not demonstrate distribution across multiple workers."
} elseif ($workerNames.Count -lt 3) {
    Write-Warning "Fewer than three worker hostnames appeared. Rerun once if you need to demonstrate all three workers."
}

Write-Host ""
Write-Host "Important limitation to tell the teaching assistant:"
Write-Host "This probe proves duplicate fake jobs are suppressed by the Redis lock/marker."
Write-Host "It does not prove absolute exactly-once delivery if a worker dies after the real email send but before writing the Redis marker."
Write-Host "No real email was sent by this test."
