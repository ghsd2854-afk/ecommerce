# Load test: many parallel requests while the dashboard is open.
param(
    [int]$Jobs = 4,
    [int]$RequestsPerJob = 150,
    [string]$Path = '/products'
)
. "$PSScriptRoot\00-config.ps1"

Write-Step "Load test: $Jobs parallel workers x $RequestsPerJob requests to $Path"
Write-Info 'Open the dashboard now. These panels will move: Requests / sec, Requests per instance, Response time, Requests by status code.'

$watch   = [Diagnostics.Stopwatch]::StartNew()
$handles = 1..$Jobs | ForEach-Object {
    Start-Job -ArgumentList "$BaseUrl$Path", $RequestsPerJob -ScriptBlock {
        param($Url, $Count)
        1..$Count | ForEach-Object { & curl.exe -s -o NUL -w "%{http_code}`n" $Url }
    }
}
$codes = @($handles | Wait-Job | Receive-Job)
$handles | Remove-Job
$watch.Stop()

$seconds = [math]::Max($watch.Elapsed.TotalSeconds, 0.1)
Write-Info ('Sent {0} requests in {1:N1}s ({2:N1} req/s)' -f $codes.Count, $seconds, ($codes.Count / $seconds))
$codes | Group-Object | Sort-Object Name | ForEach-Object { Write-Info ('HTTP {0}: {1} requests' -f $_.Name, $_.Count) }

$bad = @($codes | Where-Object { "$_" -ne '200' })
if ($bad.Count -eq 0) { Write-Pass 'All requests returned 200' } else { Write-Fail "$($bad.Count) request(s) did not return 200" }
Write-Info 'Prometheus scrapes every 5 seconds: the peak shows on the dashboard within ~10 seconds.'
