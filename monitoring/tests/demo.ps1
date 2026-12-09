# Interactive menu for the Requirement 6 demo. Run from the project root:
#   powershell -ExecutionPolicy Bypass -File .\monitoring\tests\demo.ps1
. "$PSScriptRoot\00-config.ps1"

$items = [ordered]@{
    '0' = @('Pre-flight check (is everything ready?)',            '00-preflight.ps1')
    '1' = @('Load test (watch the dashboard move)',               '01-load-test.ps1')
    '2' = @('Alert: service down (stops nginx)',                  '02-alert-service-down.ps1')
    '3' = @('Alert: queue backlog (stops the workers)',           '03-alert-queue-backlog.ps1')
    '4' = @('Alert: high error rate (needs the /_boom route)',    '04-alert-error-rate.ps1')
    '5' = @('Trace one request across all services',              '05-trace-request.ps1')
    '6' = @('Secrets check (password and token in the logs?)',    '06-secrets-check.ps1')
    '7' = @('Alert: inventory service down (stops inventory)',    '07-alert-inventory-or-worker-down.ps1', @{ Target = 'inventory' })
    '8' = @('Alert: workers down (stops the workers)',            '07-alert-inventory-or-worker-down.ps1', @{ Target = 'worker' })
}

while ($true) {
    Write-Host ''
    Write-Host 'Requirement 6 - demo menu' -ForegroundColor Cyan
    foreach ($key in $items.Keys) { Write-Host ('  {0}) {1}' -f $key, $items[$key][0]) }
    Write-Host '  q) Quit'
    $choice = (Read-Host 'Choose').Trim().ToLowerInvariant()
    if ($choice -eq 'q') { break }
    if ($items.Contains($choice)) {
        $extra = if ($items[$choice].Count -gt 2) { $items[$choice][2] } else { @{} }
        try { & (Join-Path $PSScriptRoot $items[$choice][1]) @extra }
        catch { Write-Fail $_.Exception.Message }
    }
    else { Write-Info 'Unknown choice' }
}
