# Requirement 5 - step 6: the SAME e-mail is never sent twice, even when the three workers
# receive it at the same moment.
#
# It puts KEYS x COPIES jobs in RabbitMQ: every "e-mail" (key) is delivered COPIES times, like a
# message delivered again because a worker died. The three workers take them in parallel and every
# job goes through the real IdempotentSender (Redis lock + "sent" marker). NO e-mail is sent: the
# sending is only a 0.3 s pause. Expected: for every key exactly ONE job says SENT, the rest SKIPPED.
#
# Run from the project folder:
#   powershell -ExecutionPolicy Bypass -File .\req5-mail.ps1
# Output is also saved to req5-mail.txt (evidence for the report).
param([int]$Keys = 10, [int]$Copies = 3, [string]$Label = 'mail')

$ErrorActionPreference = 'Continue'
$out = Join-Path (Get-Location) "req5-$Label.txt"
Start-Transcript -Path $out -Force | Out-Null

function Verdict([bool]$ok, [string]$good, [string]$bad) {
    if ($ok) { Write-Host "  RESULT: OK       - $good" -ForegroundColor Green }
    else     { Write-Host "  RESULT: PROBLEM  - $bad"  -ForegroundColor Yellow }
}

$expected = $Keys * $Copies
Write-Host "Sending $expected jobs ($Keys different e-mails, each delivered $Copies times) to the workers. No e-mail is sent."
$o = (docker compose exec -T app php artisan shop:mail-probe $Keys $Copies | Out-String)
$m = [regex]::Match($o, 'batch (\d+)')
if (-not $m.Success) {
    Write-Host "Could not start the probe. Output was: $o" -ForegroundColor Red
    Write-Host 'Did you copy the new files and restart (docker compose restart app app2 app3 worker)?' -ForegroundColor Red
    Stop-Transcript | Out-Null
    exit 1
}
$batch = $m.Groups[1].Value
Write-Host "Batch $batch. Waiting for the workers (up to 60 s)..."

$lines = @()
for ($i = 0; $i -lt 30; $i++) {
    Start-Sleep -Seconds 2
    $lines = @(docker compose logs worker --no-log-prefix --since 10m 2>$null | Select-String "MAILPROBE batch=$batch ")
    if ($lines.Count -ge $expected) { break }
}

$rows = @()
foreach ($l in $lines) {
    $r = [regex]::Match($l.Line, 'key=(\d+) result=(\w+) worker=(\w+)')
    if ($r.Success) {
        $rows += [pscustomobject]@{ Key = [int]$r.Groups[1].Value; Result = $r.Groups[2].Value; Worker = $r.Groups[3].Value }
    }
}

Write-Host "`n[1] Every e-mail must be SENT exactly once, whatever worker receives it" -ForegroundColor Cyan
$allOk = $true
foreach ($k in 1..$Keys) {
    $mine = @($rows | Where-Object { $_.Key -eq $k })
    $sent = @($mine | Where-Object { $_.Result -eq 'SENT' })
    $skipped = @($mine | Where-Object { $_.Result -eq 'SKIPPED' })
    $by = if ($sent.Count -gt 0) { $sent[0].Worker } else { '-' }
    $good = ($sent.Count -eq 1) -and ($skipped.Count -eq ($Copies - 1))
    if (-not $good) { $allOk = $false }
    Write-Host ("  e-mail {0,2}: SENT {1}x (by {2})   SKIPPED {3}x   {4}" -f $k, $sent.Count, $by, $skipped.Count, $(if ($good) { 'ok' } else { '<-- WRONG' }))
}
$workers = @($rows | Select-Object -ExpandProperty Worker -Unique)
Write-Host "  jobs processed: $($rows.Count) of $expected | workers that took part: $($workers.Count) ($($workers -join ', '))"
$totalOk = ($rows.Count -eq $expected)
$ok = $allOk -and $totalOk
Verdict $ok 'every e-mail was sent once; the duplicates were skipped.' 'an e-mail was sent more than once, never, or some jobs did not finish in time.'
$summary = '[1] same e-mail delivered several times, sent once : ' + $(if ($ok) { 'OK' } else { 'PROBLEM' })

Write-Host "`n===== SUMMARY ($Label) =====" -ForegroundColor Cyan
Write-Host "  $summary"
Write-Host "`nSaved to: $out"
Stop-Transcript | Out-Null
