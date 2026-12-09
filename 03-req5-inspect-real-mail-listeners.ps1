#requires -Version 5.1
<#
Requirement 5 - Inspect actual email listeners
Run from project root. Read-only: prints listener files and highlights sendOnce/direct mail calls.
Use this to prove whether each real notification listener goes through the shared idempotency helper.
#>

$ErrorActionPreference = "Continue"
$listenerDir = ".\src\Modules\Notifications\Listeners"

if (-not (Test-Path $listenerDir)) {
    throw "Listener directory not found: $listenerDir"
}

Write-Host "=== Listener files ===" -ForegroundColor Cyan
Get-ChildItem $listenerDir -File -Filter *.php | Select-Object Name, FullName | Format-Table -AutoSize

Write-Host ""
Write-Host "=== Idempotency and mail-send call sites ===" -ForegroundColor Cyan
Get-ChildItem $listenerDir -Recurse -File -Filter *.php |
    Select-String -Pattern "sendOnce\s*\(|Mail::|Notification::|->send\s*\(|->queue\s*\(|ShouldQueue|extends QueuedMailListener" |
    Select-Object Path, LineNumber, Line |
    Format-Table -Wrap -AutoSize

Write-Host ""
Write-Host "=== Base listener and sender implementation ===" -ForegroundColor Cyan
Get-Content ".\src\Modules\Notifications\Listeners\QueuedMailListener.php"
Get-Content ".\src\Modules\Notifications\Support\IdempotentSender.php"

Write-Host ""
Write-Host "Interpretation:"
Write-Host "- Real email listeners should extend QueuedMailListener and call sendOnce(unique-business-key, closure)."
Write-Host "- A direct Mail::send/queue call that bypasses sendOnce is a potential duplicate-send path."
Write-Host "- Keys must identify one logical notification (for example order-placed:ORDER_ID), not just the listener class."
