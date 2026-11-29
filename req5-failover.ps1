# Requirement 5 - step 5: proof that the load is shared by the three copies and that the system
# keeps answering when one copy is stopped.
#
#   Phase A  500 requests, all copies up      -> every copy gets about the same share, 0 errors
#   Phase B  1000 requests, one copy is STOPPED in the middle -> 0 errors, the stopped copy gets nothing
#   Phase C  the copy is started again        -> it receives requests again
#
# The test page is /up (it has no rate limit; the API allows 60 requests/minute per IP, which
# would give 429 and spoil the measure). It tests the load balancer, not the API logic.
#
# Run from the project folder:
#   powershell -ExecutionPolicy Bypass -File .\req5-failover.ps1
# Output is also saved to req5-failover.txt (evidence for the report).
param([string]$Label = 'failover', [string]$Victim = 'shop_app2')

$ErrorActionPreference = 'Continue'
$web = 'http://localhost:8000'
$out = Join-Path (Get-Location) "req5-$Label.txt"
Start-Transcript -Path $out -Force | Out-Null

# curl prints one line per request: status|copy|seconds   (needs curl 7.84 or newer)
$fmt = '%{http_code}|%header{x-served-by}|%{time_total}\n'

function Curl-Args([int]$count, [int]$parallel, [string]$rate) {
    $a = @()
    if ($rate) { $a += @('--rate', $rate) }
    $a += @('-s', '-o', 'NUL', '--parallel', '--parallel-max', "$parallel", '-w', $fmt, "$web/up?n=[1-$count]")
    return $a
}

function Parse-Rows($lines) {
    $rows = @()
    foreach ($l in $lines) {
        if ($l -notmatch '^\d{3}\|') { continue }
        $p = $l.Trim() -split '\|'
        $copy = $p[1]
        if (-not $copy) { $copy = '(nginx)' }
        $rows += [pscustomobject]@{ Status = [int]$p[0]; Copy = $copy; Time = [double]$p[2] }
    }
    return , $rows
}

function Show-Phase([string]$name, $rows) {
    $err = @($rows | Where-Object { $_.Status -ne 200 }).Count
    $by = $rows | Group-Object Copy | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Count)" }
    $max = ($rows | Measure-Object Time -Maximum).Maximum
    Write-Host ("  {0}: {1} requests | errors: {2} | per copy: {3} | slowest: {4:N2} s" -f $name, $rows.Count, $err, ($by -join '  '), $max)
    return $err
}

function Count-Copy($rows, [string]$copy) {
    return @($rows | Where-Object { $_.Copy -eq $copy }).Count
}

function Verdict([bool]$ok, [string]$good, [string]$bad) {
    if ($ok) { Write-Host "  RESULT: OK       - $good" -ForegroundColor Green }
    else     { Write-Host "  RESULT: PROBLEM  - $bad"  -ForegroundColor Yellow }
}

$summary = @()
$victimCopy = $Victim -replace '^shop_app$', 'shop_app1'
$victimName = 'app' + ($victimCopy -replace '^shop_app', '')   # shop_app2 -> app2

try {
    # --- preflight: three copies must answer -------------------------------------------------
    $probe = Parse-Rows (& curl.exe @(Curl-Args 9 1 ''))
    $copies = @($probe | Where-Object { $_.Status -eq 200 } | Select-Object -ExpandProperty Copy -Unique)
    if ($copies.Count -ne 3) {
        Write-Host "Preflight failed: expected 3 copies answering, got: $($copies -join ', '). Start everything first (docker compose up -d)." -ForegroundColor Red
        Stop-Transcript | Out-Null
        exit 1
    }
    Write-Host "Preflight OK: the copies answering are $(($copies | Sort-Object) -join ', '). The copy that will be stopped: $victimName ($victimCopy)."

    # --- Phase A ------------------------------------------------------------------------------
    Write-Host "`n[A] 500 requests, the three copies are up" -ForegroundColor Cyan
    $a = Parse-Rows (& curl.exe @(Curl-Args 500 10 ''))
    $errA = Show-Phase 'A' $a
    $counts = @('app1', 'app2', 'app3' | ForEach-Object { Count-Copy $a $_ })
    $spread = ($counts | Measure-Object -Maximum).Maximum - ($counts | Measure-Object -Minimum).Minimum
    $okA = ($errA -eq 0) -and ($a.Count -eq 500) -and ($spread -le 6)
    Verdict $okA 'the load is shared evenly and every request succeeded.' "uneven split (difference between copies: $spread) or failed requests."
    $summary += "[A] 500 requests shared by 3 copies, 0 errors   : " + $(if ($okA) { 'OK' } else { 'PROBLEM' })

    # --- Phase B ------------------------------------------------------------------------------
    Write-Host "`n[B] 1000 requests (about 10 s); after 3 s the copy $victimName is STOPPED" -ForegroundColor Cyan
    $bArgs = Curl-Args 1000 10 '100/s'
    $job = Start-Job -ScriptBlock { param($x) & curl.exe @x } -ArgumentList (, $bArgs)
    Start-Sleep -Seconds 3
    $runningAtStop = ($job.State -eq 'Running')
    $t0 = Get-Date
    docker stop $victimCopy | Out-Null
    Write-Host ("  {0} stopped (took {1:N1} s)" -f $victimCopy, ((Get-Date) - $t0).TotalSeconds)
    $b = Parse-Rows (Receive-Job -Job $job -Wait -AutoRemoveJob)
    $errB = Show-Phase 'B' $b
    $tail = @($b | Select-Object -Last ([int]($b.Count * 0.4)))
    $victimInTail = Count-Copy $tail $victimName
    $victimTotalB = Count-Copy $b $victimName
    Write-Host "  $victimName answered $victimTotalB request(s) in total, $victimInTail of them in the last 40%"
    if (-not $runningAtStop) {
        Write-Host '  the load had already finished when the copy was stopped: this phase is not conclusive.' -ForegroundColor Red
        $summary += '[B] one copy stopped under load, 0 errors     : not conclusive'
    } elseif ($victimTotalB -lt 10) {
        Write-Host "  $victimName answered almost nothing: the copy was stopped BEFORE the load really started. Run the script again." -ForegroundColor Red
        $summary += '[B] one copy stopped under load, 0 errors     : not conclusive'
    } else {
        $okB = ($errB -eq 0) -and ($b.Count -eq 1000) -and ($victimInTail -eq 0)
        Verdict $okB 'the stopped copy was dropped and no request failed: nginx sent the work to the other copies.' "failed requests: $errB, or the stopped copy still received traffic."
        $summary += "[B] one copy stopped under load, 0 errors     : " + $(if ($okB) { 'OK' } else { 'PROBLEM' })
    }

    # --- Phase C ------------------------------------------------------------------------------
    Write-Host "`n[C] $victimCopy is started again" -ForegroundColor Cyan
    docker start $victimCopy | Out-Null
    Write-Host '  waiting 15 s (php-fpm starts, nginx looks the name up again, the copy comes back into the rotation)...'
    Start-Sleep -Seconds 15
    $c = Parse-Rows (& curl.exe @(Curl-Args 300 10 ''))
    $errC = Show-Phase 'C' $c
    $victimInC = Count-Copy $c $victimName
    $okC = ($errC -eq 0) -and ($victimInC -gt 0)
    Verdict $okC "$victimName is back and answers requests again." "$victimName did not come back (answered $victimInC), or requests failed: errors $errC."
    $summary += "[C] stopped copy back in the rotation           : " + $(if ($okC) { 'OK' } else { 'PROBLEM' })
}
finally {
    # never leave the system with a copy stopped
    $running = docker ps --filter "name=$victimCopy" --filter status=running -q
    if (-not $running) { docker start $victimCopy | Out-Null; Write-Host "  ($victimCopy was started again by the script)" }
}

Write-Host "`n===== SUMMARY ($Label) =====" -ForegroundColor Cyan
$summary | ForEach-Object { Write-Host "  $_" }
Write-Host "`nSaved to: $out"
Stop-Transcript | Out-Null
