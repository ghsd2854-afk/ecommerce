# powershell -ExecutionPolicy Bypass -File .\req5-failover.ps1

param(
    [string]$Label = 'failover',
    [string]$Victim = 'shop_app2'
)

$ErrorActionPreference = 'Stop'

$web = 'http://localhost:8000'
$out = Join-Path (Get-Location) "req5-$Label.txt"

$fmt = '%{http_code}|%header{x-served-by}|%{time_total}\n'

$summary = @()

$okA = $false
$okB = $false
$okC = $false

$victimCopy = $Victim
$victimName = 'app' + ($victimCopy -replace '^shop_app', '')

$transcriptStarted = $false

# -------------------------------------------------------------------
# Helper: Build curl arguments
# -------------------------------------------------------------------

function Curl-Args(
    [int]$count,
    [int]$parallel,
    [string]$rate
) {
    $argsList = @()

    if ($rate) {
        $argsList += @('--rate', $rate)
    }

    $argsList += @(
        '-s',
        '-o', 'NUL',
        '--parallel',
        '--parallel-max', "$parallel",
        '-w', $fmt,
        "$web/up?n=[1-$count]"
    )

    return $argsList
}

# -------------------------------------------------------------------
# Helper: Parse curl output
# -------------------------------------------------------------------

function Parse-Rows($lines) {

    $rows = @()

    foreach ($line in $lines) {

        if ($line -notmatch '^\d{3}\|') {
            continue
        }

        $parts = $line.Trim() -split '\|'

        if ($parts.Count -lt 3) {
            continue
        }

        $copy = $parts[1]

        if ([string]::IsNullOrWhiteSpace($copy)) {
            $copy = '(unknown)'
        }

        $time = 0.0

        [void][double]::TryParse(
            $parts[2],
            [ref]$time
        )

        $rows += [pscustomobject]@{
            Status = [int]$parts[0]
            Copy   = $copy
            Time   = $time
        }
    }

    return ,$rows
}

# -------------------------------------------------------------------
# Helper: Count HTTP errors
# Missing responses are counted separately.
# -------------------------------------------------------------------

function Get-FailedCount($rows, [int]$expected) {

    $successful = @(
        $rows | Where-Object {
            $_.Status -eq 200
        }
    ).Count

    return ($expected - $successful)
}

# -------------------------------------------------------------------
# Helper: Display phase results
# -------------------------------------------------------------------

function Show-Phase(
    [string]$name,
    $rows,
    [int]$expected
) {

    $successful = @(
        $rows | Where-Object {
            $_.Status -eq 200
        }
    ).Count

    $failed = $expected - $successful

    $by = $rows |
        Group-Object Copy |
        Sort-Object Name |
        ForEach-Object {
            "$($_.Name)=$($_.Count)"
        }

    $max = ($rows | Measure-Object Time -Maximum).Maximum

    Write-Host ""
    Write-Host "[$name] RESULTS" -ForegroundColor Cyan

    Write-Host "  Expected requests : $expected"
    Write-Host "  Received responses: $($rows.Count)"
    Write-Host "  Successful (200)  : $successful"
    Write-Host "  Failed or missing : $failed"
    Write-Host "  Distribution      : $($by -join '  ')"

    if ($null -ne $max) {
        Write-Host ("  Slowest response  : {0:N2} seconds" -f $max)
    }

    return $failed
}

# -------------------------------------------------------------------
# Helper: Count requests served by a replica
# -------------------------------------------------------------------

function Count-Copy($rows, [string]$copy) {

    return @(
        $rows | Where-Object {
            $_.Copy -eq $copy
        }
    ).Count
}

# -------------------------------------------------------------------
# Helper: Display verdict
# -------------------------------------------------------------------

function Verdict(
    [bool]$ok,
    [string]$good,
    [string]$bad
) {

    if ($ok) {
        Write-Host "  RESULT: OK - $good" -ForegroundColor Green
    }
    else {
        Write-Host "  RESULT: PROBLEM - $bad" -ForegroundColor Red
    }
}

# -------------------------------------------------------------------
# Start transcript
# -------------------------------------------------------------------

Start-Transcript -Path $out -Force | Out-Null
$transcriptStarted = $true

Write-Host ""
Write-Host "==========================================" -ForegroundColor Cyan
Write-Host " REQUIREMENT 5 - FAILOVER TEST"
Write-Host "==========================================" -ForegroundColor Cyan

Write-Host "Target: $web"
Write-Host "Victim: $victimCopy ($victimName)"
Write-Host "Results file: $out"

try {

    # ===============================================================
    # PREFLIGHT
    # ===============================================================

    Write-Host ""
    Write-Host "[PREFLIGHT] Checking all three replicas..." -ForegroundColor Cyan

    $probeOutput = & curl.exe @(Curl-Args 9 1 '')

    $probe = Parse-Rows $probeOutput

    $probeSuccessful = @(
        $probe | Where-Object {
            $_.Status -eq 200
        }
    )

    $copies = @(
        $probeSuccessful |
        Select-Object -ExpandProperty Copy -Unique
    )

    if ($probe.Count -ne 9 -or
        $probeSuccessful.Count -ne 9 -or
        $copies.Count -ne 3) {

        throw "Preflight failed. Expected 9 successful responses from 3 replicas. Check Nginx, Docker and X-Served-By header."
    }

    if ($copies -notcontains $victimName) {
        throw "Victim $victimName did not answer during preflight."
    }

    Write-Host "Preflight OK: $($copies -join ', ')" -ForegroundColor Green

    # ===============================================================
    # PHASE A - 500 REQUESTS
    # ===============================================================

    Write-Host ""
    Write-Host "[A] Sending 500 requests with all replicas running..." -ForegroundColor Cyan

    $aOutput = & curl.exe @(Curl-Args 500 10 '')

    $a = Parse-Rows $aOutput

    $errA = Show-Phase 'A' $a 500

    $counts = @(
        'app1',
        'app2',
        'app3' | ForEach-Object {
            Count-Copy $a $_
        }
    )

    # Explicitly calculate counts to avoid PowerShell pipeline ambiguity.
    $count1 = Count-Copy $a 'app1'
    $count2 = Count-Copy $a 'app2'
    $count3 = Count-Copy $a 'app3'

    $maxCount = [Math]::Max($count1, [Math]::Max($count2, $count3))
    $minCount = [Math]::Min($count1, [Math]::Min($count2, $count3))

    $spread = $maxCount - $minCount

    $okA = (
        $errA -eq 0 -and
        $a.Count -eq 500 -and
        $spread -le 6
    )

    Verdict $okA `
        "The load is shared evenly: app1=$count1, app2=$count2, app3=$count3." `
        "Uneven distribution or failed/missing requests. Difference: $spread."

    $summary += "[A] 500 requests balanced across 3 replicas: " +
        $(if ($okA) { 'OK' } else { 'PROBLEM' })

    # ===============================================================
    # PHASE B - STOP ONE REPLICA DURING LOAD
    # ===============================================================

    Write-Host ""
    Write-Host "[B] Sending 1000 requests at 100 requests/second." -ForegroundColor Cyan
    Write-Host "    $victimCopy will be stopped after 3 seconds."

    $bArgs = Curl-Args 1000 10 '100/s'

    $job = Start-Job -ScriptBlock {
        param($curlArgs)
        & curl.exe @curlArgs
    } -ArgumentList (,$bArgs)

    Start-Sleep -Seconds 3

    $runningAtStop = ($job.State -eq 'Running')

    if (-not $runningAtStop) {
        Write-Host "WARNING: The load job finished before the stop." -ForegroundColor Red
    }

    $stopTimer = Get-Date

    docker stop $victimCopy | Out-Null

    if ($LASTEXITCODE -ne 0) {
        throw "Docker could not stop $victimCopy."
    }

    $stopDuration = ((Get-Date) - $stopTimer).TotalSeconds

    Write-Host ("  {0} stopped successfully. Stop duration: {1:N1} seconds." -f $victimCopy, $stopDuration) -ForegroundColor Yellow

    $bOutput = Receive-Job -Job $job -Wait -AutoRemoveJob

    $b = Parse-Rows $bOutput

    $errB = Show-Phase 'B' $b 1000

    $tailCount = [Math]::Min(
        $b.Count,
        [Math]::Max(1, [int][Math]::Ceiling($b.Count * 0.4))
    )

    $tail = @()

    if ($b.Count -gt 0) {
        $tail = @(
            $b | Select-Object -Last $tailCount
        )
    }

    $victimInTail = Count-Copy $tail $victimName
    $victimTotalB = Count-Copy $b $victimName

    Write-Host ""
    Write-Host "  $victimName responses in entire phase: $victimTotalB"
    Write-Host "  $victimName responses in final 40%: $victimInTail"

    if (-not $runningAtStop) {

        $okB = $false

        Write-Host "  Phase B is NOT CONCLUSIVE: the load finished before the stop." -ForegroundColor Red

    }
    elseif ($victimTotalB -lt 10) {

        $okB = $false

        Write-Host "  Phase B is NOT CONCLUSIVE: too few requests reached the victim before stopping." -ForegroundColor Red

    }
    else {

        $goodB = @(
            $b | Where-Object {
                $_.Status -eq 200
            }
        ).Count

        $failedB = 1000 - $goodB

        $okB = (
            $b.Count -eq 1000 -and
            $failedB -eq 0 -and
            $victimInTail -eq 0
        )

        Write-Host "  Successful requests: $goodB / 1000"
        Write-Host "  Failed or missing requests: $failedB"

        Verdict $okB `
            "All requests succeeded and the stopped replica received no traffic in the final 40%." `
            "Failed/missing requests: $failedB; victim requests in final 40%: $victimInTail."
    }

    $summary += "[B] One replica stopped during load: " +
        $(if ($okB) { 'OK' } else { 'PROBLEM' })

    # ===============================================================
    # PHASE C - RESTART REPLICA
    # ===============================================================

    Write-Host ""
    Write-Host "[C] Restarting $victimCopy..." -ForegroundColor Cyan

    docker start $victimCopy | Out-Null

    if ($LASTEXITCODE -ne 0) {
        throw "Docker could not restart $victimCopy."
    }

    Write-Host "  Waiting 15 seconds for PHP-FPM and Nginx DNS resolution..."

    Start-Sleep -Seconds 15

    $runningState = docker inspect --format '{{.State.Running}}' $victimCopy

    if ($LASTEXITCODE -ne 0 -or $runningState -ne 'true') {
        throw "$victimCopy is not running after restart."
    }

    $cOutput = & curl.exe @(Curl-Args 300 10 '')

    $c = Parse-Rows $cOutput

    $errC = Show-Phase 'C' $c 300

    $victimInC = Count-Copy $c $victimName

    $goodC = @(
        $c | Where-Object {
            $_.Status -eq 200
        }
    ).Count

    $failedC = 300 - $goodC

    $okC = (
        $c.Count -eq 300 -and
        $failedC -eq 0 -and
        $victimInC -gt 0
    )

    Write-Host ""
    Write-Host "  Successful requests: $goodC / 300"
    Write-Host "  Failed or missing requests: $failedC"
    Write-Host "  Requests received by $victimName after restart: $victimInC"

    Verdict $okC `
        "$victimName restarted and received requests again." `
        "$victimName did not recover correctly or requests failed."

    $summary += "[C] Replica restarted and returned to rotation: " +
        $(if ($okC) { 'OK' } else { 'PROBLEM' })

}
catch {

    Write-Host ""
    Write-Host "TEST ERROR: $($_.Exception.Message)" -ForegroundColor Red

    $summary += "[ERROR] $($_.Exception.Message)"

}
finally {

    # ===============================================================
    # SAFETY: NEVER LEAVE THE VICTIM STOPPED
    # ===============================================================

    Write-Host ""
    Write-Host "[CLEANUP] Checking $victimCopy state..." -ForegroundColor Cyan

    $runningState = docker inspect --format '{{.State.Running}}' $victimCopy 2>$null

    if ($runningState -ne 'true') {

        Write-Host "  Starting $victimCopy to restore the system..." -ForegroundColor Yellow

        docker start $victimCopy | Out-Null

        if ($LASTEXITCODE -eq 0) {
            Write-Host "  $victimCopy started." -ForegroundColor Green
        }
        else {
            Write-Host "  WARNING: Could not start $victimCopy. Check Docker manually." -ForegroundColor Red
        }

    }
    else {

        Write-Host "  $victimCopy is running." -ForegroundColor Green

    }

}

# ===============================================================
# FINAL SUMMARY
# ===============================================================

Write-Host ""
Write-Host "==========================================" -ForegroundColor Cyan
Write-Host " FINAL SUMMARY ($Label)"
Write-Host "==========================================" -ForegroundColor Cyan

$summary | ForEach-Object {
    Write-Host "  $_"
}

$allOk = $okA -and $okB -and $okC

if ($allOk) {

    Write-Host ""
    Write-Host "FINAL RESULT: TEST PASSED" -ForegroundColor Green

}
else {

    Write-Host ""
    Write-Host "FINAL RESULT: TEST FAILED" -ForegroundColor Red

}

Write-Host ""
Write-Host "Saved to: $out"

if ($transcriptStarted) {
    Stop-Transcript | Out-Null
}

if (-not $allOk) {
    exit 1
}
else {
    exit 0
}
