# Requirement 6 - test and demo scripts

Run everything from the project root (the folder that contains docker-compose.yml).

    powershell -ExecutionPolicy Bypass -File .\monitoring\tests\demo.ps1

| Script | What it proves |
|---|---|
| 00-preflight.ps1 | Everything is up, targets are UP, rules are loaded, no alert is firing |
| 01-load-test.ps1 | The dashboard reacts to load (requests per instance, latency, status codes) |
| 02-alert-service-down.ps1 | Stopping nginx fires ServiceDown, starting it resolves it |
| 03-alert-queue-backlog.ps1 | Stopping the workers and creating orders fires QueueBacklog |
| 04-alert-error-rate.ps1 | A burst of 5xx errors fires ShopHighErrorRate (needs the temporary /_boom route) |
| 05-trace-request.ps1 | One correlation id appears in shop-app, shop-inventory and shop-worker logs |
| 06-secrets-check.ps1 | The real password and JWT token are not in any container log |
| 07-alert-inventory-or-worker-down.ps1 | `-Target inventory`: stopping inventory fires ServiceDown (job=inventory). `-Target worker`: stopping the workers fires WorkersNotConsuming |

Run one directly: `.\monitoring\tests\07-alert-inventory-or-worker-down.ps1 -Target worker`

The scripts that create orders ask for the shop account e-mail and password once per PowerShell session
(the password is typed hidden and kept only in memory).
