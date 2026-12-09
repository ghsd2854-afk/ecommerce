# Proves that the real password and the real JWT token never reach any log.
param([int]$SinceMinutes = 10)
. "$PSScriptRoot\00-config.ps1"

Write-Step 'Secrets check: logging in with the real account (this writes login requests to the logs)'
$global:ShopLogin = $null
$login = Get-ShopLogin
if (-not $login.Token -or $login.Token.Length -lt 50) { Write-Fail 'The login did not return a token'; return }

# An authenticated call too, so the Authorization header travels through the whole stack.
Invoke-RestMethod "$Api/orders" -Headers @{ Authorization = "Bearer $($login.Token)"; Accept = 'application/json' } | Out-Null
Start-Sleep -Seconds 4

Write-Step "Searching ALL container logs of the last $SinceMinutes minutes"
$previous = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try { $logs = @(& docker compose @ComposeArgs logs --no-log-prefix --since "${SinceMinutes}m" 2>$null) }
finally { $ErrorActionPreference = $previous }
Write-Info ("Scanned {0} log lines" -f $logs.Count)

# Positive control: our own login request must be in the logs, otherwise the search proves nothing.
$loginLines = @($logs | Where-Object { "$_".Contains('"path":"/api/v1/auth/login"') })
if ($loginLines.Count -gt 0) { Write-Pass 'The login request is in the logs, so the search is meaningful' }
else { Write-Fail 'The login request was not found in the logs: the check is not meaningful'; return }

$leaks = 0
$password = $global:ShopTestPassword

if ([string]::IsNullOrWhiteSpace($password)) {
    Write-Fail 'Password is empty; secrets check cannot continue.'
    return
}
$token    = $login.Token

$hits = @($logs | Where-Object { "$_".Contains($password) })
if ($hits.Count -eq 0) { Write-Pass 'The real password does not appear in the logs' } else { Write-Fail "The real password appears in $($hits.Count) line(s)"; $leaks++ }

$hits = @($logs | Where-Object { "$_".Contains($token) })
if ($hits.Count -eq 0) { Write-Pass 'The real JWT token does not appear in the logs' } else { Write-Fail "The real JWT token appears in $($hits.Count) line(s)"; $leaks++ }

$hits = @($logs | Where-Object { [regex]::IsMatch("$_", 'Bearer\s+(?!\[REDACTED\])[A-Za-z0-9._~+/=-]{10,}') })
if ($hits.Count -eq 0) { Write-Pass 'No Authorization header value appears in the logs' } else { Write-Fail "A Bearer value appears in $($hits.Count) line(s)"; $leaks++ }

Write-Host ''
if ($leaks -eq 0) { Write-Pass 'No secret found in the logs' } else { Write-Fail "$leaks kind(s) of secret leaked" }
