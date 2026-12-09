#requires -Version 5.1
<#
Requirement 5 - Hidden multi-replica issues: before/after evidence
Run from: C:\Users\DELL\Desktop\ecommerce-platform
This script DOES NOT recreate the old broken configuration. It prints the recorded
before-fix evidence, then checks the current Docker/Laravel configuration.

Important:
- "BEFORE" values below are the historical results supplied during the project review.
- "AFTER" checks are read from the current running containers.
- This script does not modify files, containers, databases, or application settings.
#>

$ErrorActionPreference = "Continue"

function Write-Section([string]$Title) {
    Write-Host ""
    Write-Host ("=" * 78) -ForegroundColor DarkCyan
    Write-Host $Title -ForegroundColor Cyan
    Write-Host ("=" * 78) -ForegroundColor DarkCyan
}
function Run-Docker([string[]]$DockerArgs) {
    & docker @DockerArgs
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Command failed (exit $LASTEXITCODE)." -ForegroundColor Yellow
    }
}

Write-Section "REQUIREMENT 5 - HIDDEN ISSUES: BEFORE vs AFTER"
Write-Host "Project: ecommerce-platform"
Write-Host "Date: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Write-Host "This report separates historical BEFORE evidence from live AFTER checks."

Write-Section "1) PRODUCT IMAGE STORAGE"
Write-Host "[BEFORE - recorded test]"
Write-Host "Upload answered by app3; GET image returned 404, 404, 404."
Write-Host "The file existed only inside app3; app1/app2 could not see it."
Write-Host "Delete request answered by app1 (204), but the image remained on app3."
Write-Host "Cause: each replica had a different local filesystem."
Write-Host ""
Write-Host "[AFTER - current Docker mount configuration]"
$containers = @("shop_app1", "shop_app2", "shop_app3")
foreach ($container in $containers) {
    $exists = (& docker inspect $container 2>$null)
    if ($LASTEXITCODE -eq 0 -and $exists) {
        $mounts = & docker inspect --format '{{range .Mounts}}{{println .Name .Destination}}{{end}}' $container
        Write-Host "$container mounts:"
        $mounts | ForEach-Object { Write-Host "  $_" }
    } else {
        Write-Host "$container not found. Check actual container names with: docker compose ps"
    }
}
Write-Host "Expected: all three app containers mount the same Docker volume at /var/www/html/public/uploads."
Write-Host "This shared Docker volume is suitable for replicas on this one Docker host; multi-host production usually needs shared object storage."

Write-Section "2) LOG STORAGE"
Write-Host "[BEFORE - recorded test]"
Write-Host "Each replica wrote to its own storage/logs/laravel.log."
Write-Host "A log line written by one replica was not automatically visible in the other replicas."
Write-Host "Cause: container-local log files are isolated."
Write-Host ""
Write-Host "[AFTER - live Laravel runtime configuration]"
foreach ($service in @("app", "app2", "app3")) {
    Write-Host "--- $service ---"
    & docker compose exec -T $service php artisan tinker --execute="dump(config('logging.default'));"
    if ($LASTEXITCODE -ne 0) { Write-Host "Could not read logging config for $service." -ForegroundColor Yellow }
}
Write-Host "Expected: stderr on all replicas. Docker then collects each container's stdout/stderr."

Write-Section "3) SESSION, CACHE AND REDIS SHARING"
Write-Host "[BEFORE / RISK]"
Write-Host "Local file sessions/cache on each replica would create inconsistent state."
Write-Host "A request routed to another replica might not see the first replica's session or cache entry."
Write-Host ""
Write-Host "[AFTER - live Laravel runtime configuration]"
foreach ($service in @("app", "app2", "app3")) {
    Write-Host "--- $service ---"
    & docker compose exec -T $service php artisan tinker --execute="dump(['session'=>config('session.driver'),'cache'=>config('cache.default'),'redis_host'=>config('database.redis.default.host')]);"
    if ($LASTEXITCODE -ne 0) { Write-Host "Could not read runtime config for $service." -ForegroundColor Yellow }
}
Write-Host "Expected based on the verified setup: session=database, cache=redis, redis_host=redis."
Write-Host "The replicas must also point to the same database and Redis service for this sharing to work."

Write-Section "4) EMAIL / MESSAGE DUPLICATION - IMPLEMENTATION EVIDENCE"
Write-Host "[BEFORE - risk]"
Write-Host "RabbitMQ uses at-least-once delivery. A worker may receive a message again after a failure."
Write-Host "Without idempotency, a retry/redelivery can repeat an external side effect such as sending an email."
Write-Host ""
Write-Host "[AFTER - source code locations to show the teaching assistant]"
Write-Host "src\Modules\Notifications\Listeners\QueuedMailListener.php"
Write-Host "  sendOnce() delegates to IdempotentSender and logs when a duplicate is skipped."
Write-Host "src\Modules\Notifications\Support\IdempotentSender.php"
Write-Host "  Redis sent-marker + per-message Redis lock; marker is written only after send succeeds."
Write-Host "src\app\Console\Commands\MailIdempotencyProbe.php"
Write-Host "  queues repeated fake jobs; it does NOT send real email."
Write-Host ""
Write-Host "Known limitation: there is a small failure window after the email is sent but before the Redis marker is written."
Write-Host "For stronger exactly-once business effects, discuss a transactional outbox and provider-side idempotency."

Write-Section "5) NGINX STALE CONTAINER IP - OPEN ITEM"
Write-Host "[RECORDED OBSERVATION]"
Write-Host "After recreating app containers, Nginx retained old container IPs and returned 502 until Nginx was recreated."
Write-Host "This is different from stopping one replica while the other replicas remain running."
Write-Host "Do not claim this is fixed unless a separate re-creation test proves it."
Write-Host ""
Write-Host "Current Nginx upstream configuration (for review):"
if (Test-Path ".\nginx") {
    Get-ChildItem .\nginx -Recurse -File -Include *.conf,*.template |
        Select-String -Pattern "upstream|server app|resolver|resolve|proxy_pass" |
        ForEach-Object { "{0}:{1}: {2}" -f $_.Path, $_.LineNumber, $_.Line.Trim() }
} else {
    Write-Host "No .\nginx directory found at project root. Locate the Nginx config manually."
}

Write-Section "6) SUMMARY FOR THE TEACHING ASSISTANT"
Write-Host "FIXED AND PREVIOUSLY VERIFIED:"
Write-Host "- Product images: shared uploads volume; old test 404/404/404, after test 200/200/200 on repeated GETs."
Write-Host "- Logs: stderr runtime logging; Docker logs collect output from all replicas."
Write-Host "- JWT logout and login rate-limit state were verified shared across replicas using Redis."
Write-Host "- Sessions/cache runtime config is checked live above."
Write-Host "- Email deduplication has implementation evidence; run the separate MailIdempotency test script for live proof."
Write-Host ""
Write-Host "OPEN / LIMITATIONS:"
Write-Host "- Nginx stale IP after container recreation needs separate resolution/verification."
Write-Host "- Redis marker + lock is not mathematically exactly-once across the send/marker crash window."
Write-Host "- Shared Docker volume is single-host storage, not a multi-host distributed file store."
Write-Host ""
Write-Host "Report finished. No configuration was changed."
