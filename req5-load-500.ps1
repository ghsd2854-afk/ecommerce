
$Url = "http://localhost:8000/up"
$TotalRequests = 500
$CsvPath = Join-Path $PSScriptRoot "req5-load-results.csv"

$Results = [System.Collections.Generic.List[object]]::new()

Write-Host ""
Write-Host "========================================"
Write-Host " REQUIREMENT 5 - LOAD BALANCING TEST"
Write-Host "========================================"
Write-Host "Target: $Url"
Write-Host "Requests: $TotalRequests"
Write-Host ""

$OverallTimer = [System.Diagnostics.Stopwatch]::StartNew()

for ($i = 1; $i -le $TotalRequests; $i++) {

    $RequestUrl = "{0}?n={1}" -f $Url, $i
    $Timer = [System.Diagnostics.Stopwatch]::StartNew()

    $Server = "UNKNOWN"
    $Status = "0"
    $ErrorMessage = ""

    try {
        $Response = & curl.exe -sS -i --max-time 15 $RequestUrl 2>&1
        $CurlExitCode = $LASTEXITCODE

        $Timer.Stop()

        $ResponseText = $Response -join "`n"

        if ($CurlExitCode -ne 0) {
            $ErrorMessage = "curl exit code: $CurlExitCode"
        }
        else {
            if ($ResponseText -match '(?m)^HTTP/\S+\s+(\d{3})') {
                $Status = $Matches[1]
            }

            if ($ResponseText -match '(?im)^X-Served-By:\s*([^\r\n]+)') {
                $Server = $Matches[1].Trim()
            }

            if ($Status -eq "0") {
                $ErrorMessage = "HTTP status not found"
            }

            if ($Server -eq "UNKNOWN") {
                $ErrorMessage = "X-Served-By header not found"
            }
        }
    }
    catch {
        $Timer.Stop()
        $ErrorMessage = $_.Exception.Message
    }

    $Results.Add([PSCustomObject]@{
        Request    = $i
        Server     = $Server
        Status     = $Status
        ResponseMs = [math]::Round($Timer.Elapsed.TotalMilliseconds, 2)
        Error      = $ErrorMessage
    })

    if ($i % 50 -eq 0) {
        Write-Host "Completed $i / $TotalRequests"
    }
}

$OverallTimer.Stop()

# Save actual results
$Results | Export-Csv -Path $CsvPath -NoTypeInformation -Encoding UTF8

$Successful = @($Results | Where-Object {
    $_.Status -eq "200" -and $_.Server -ne "UNKNOWN"
}).Count

$Failed = $TotalRequests - $Successful

$Times = @($Results | ForEach-Object {
    [double]$_.ResponseMs
} | Sort-Object)

$Average = ($Times | Measure-Object -Average).Average
$P95Index = [math]::Ceiling($Times.Count * 0.95) - 1
$P95 = $Times[$P95Index]

Write-Host ""
Write-Host "========== SERVER DISTRIBUTION =========="
$Results | Group-Object Server |
    Select-Object Name, Count |
    Format-Table -AutoSize

Write-Host "========== HTTP STATUS =========="
$Results | Group-Object Status |
    Select-Object Name, Count |
    Format-Table -AutoSize

Write-Host "========== FINAL SUMMARY =========="
Write-Host "Total requests : $TotalRequests"
Write-Host "Successful     : $Successful"
Write-Host "Failed         : $Failed"
Write-Host "Average time   : $([math]::Round($Average, 2)) ms"
Write-Host "P95 time       : $([math]::Round($P95, 2)) ms"
Write-Host "Total duration : $([math]::Round($OverallTimer.Elapsed.TotalSeconds, 2)) sec"
Write-Host "CSV report     : $CsvPath"

if ($Failed -eq 0) {
    Write-Host ""
    Write-Host "TEST PASSED" -ForegroundColor Green
}
else {
    Write-Host ""
    Write-Host "TEST FAILED - Check CSV errors" -ForegroundColor Red
}
