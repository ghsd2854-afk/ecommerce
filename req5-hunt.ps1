# Requirement 5 - step 3: hunt for the hidden problems of running THREE copies of the app.
#
# What it does (nothing here sends an e-mail):
#   [1] logout on one copy -> is the token rejected by ALL copies?        (JWT blacklist)
#   [2] 8 wrong logins for a random e-mail -> does the limit stop at 5?   (rate limiter)
#   [3] upload a product image -> can everybody see it? who holds the file?
#   [4] write a log line on each copy -> where does it end up?
# It creates ONE test product with a 1x1 picture and deletes it again at the end.
#
# Run from the project folder (the one with docker-compose.yml):
#   powershell -ExecutionPolicy Bypass -File .\req5-hunt.ps1 -Label after
# The whole output is saved to req5-hunt-<Label>.txt (evidence for the report). The first run,
# before any fix, was saved as "before": use another label so it is not overwritten.
param([string]$Label = 'after')

$ErrorActionPreference = 'Continue'
$base = 'http://localhost:8000/api/v1'
$web  = 'http://localhost:8000'
$out  = Join-Path (Get-Location) "req5-hunt-$Label.txt"
Start-Transcript -Path $out -Force | Out-Null

function Json-File($obj) {
    # curl.exe + PowerShell mangle quotes inside -d '...', so the JSON goes through a temp file.
    $f = [System.IO.Path]::GetTempFileName()
    [System.IO.File]::WriteAllText($f, ($obj | ConvertTo-Json -Compress))
    return "@$f"
}

function Call([string]$method, [string]$url, [string]$token, [string[]]$extra) {
    $a = @('-s', '-i', '-X', $method, $url, '-H', 'Accept: application/json')
    if ($token) { $a += @('-H', "Authorization: Bearer $token") }
    if ($extra) { $a += $extra }
    $raw = (& curl.exe @a) -join "`n"

    $status = 0
    $m = [regex]::Matches($raw, '(?m)^HTTP/\S+\s+(\d+)')
    if ($m.Count -gt 0) { $status = [int]$m[$m.Count - 1].Groups[1].Value }

    $served = '-'
    if ($raw -match '(?im)^X-Served-By:\s*(\S+)') { $served = $Matches[1] }

    $body = ''
    $i = $raw.LastIndexOf("`n`n")
    if ($i -ge 0) { $body = $raw.Substring($i + 2) }
    $json = $null
    try { $json = $body | ConvertFrom-Json } catch { }

    return [pscustomobject]@{ Status = $status; Served = $served; Json = $json; Body = $body }
}

function Http-Code([string]$url) {
    return (& curl.exe -s -o NUL -w '%{http_code}' $url)
}

function Verdict([bool]$ok, [string]$good, [string]$bad) {
    if ($ok) { Write-Host "  RESULT: OK       - $good" -ForegroundColor Green }
    else     { Write-Host "  RESULT: PROBLEM  - $bad"  -ForegroundColor Yellow }
}

function Login-Admin {
    $body = Json-File @{ email = 'admin@shop.test'; password = 'Admin12345' }
    $r = Call 'POST' "$base/auth/login" $null @('-H', 'Content-Type: application/json', '-d', $body)
    return $r
}

$summary = @()

# ---------------------------------------------------------------------------------------------
Write-Host "`n[1] Logout on one copy must log the user out on ALL copies (JWT blacklist)" -ForegroundColor Cyan
$login = Login-Admin
$token = $login.Json.access_token
if (-not $token) {
    Write-Host "  cannot log in as admin@shop.test (status $($login.Status)). Is the demo data seeded?" -ForegroundColor Red
    Stop-Transcript | Out-Null
    exit 1
}
$before = 1..3 | ForEach-Object { Call 'GET' "$base/auth/me" $token }
Call 'POST' "$base/auth/logout" $token | Out-Null
$after = 1..3 | ForEach-Object { Call 'GET' "$base/auth/me" $token }
Write-Host ('  /auth/me before logout (status@copy): ' + (($before | ForEach-Object { "$($_.Status)@$($_.Served)" }) -join '  '))
Write-Host ('  /auth/me after  logout (status@copy): ' + (($after  | ForEach-Object { "$($_.Status)@$($_.Served)" }) -join '  '))
$ok1 = (@($before | Where-Object { $_.Status -eq 200 }).Count -eq 3) -and (@($after | Where-Object { $_.Status -eq 401 }).Count -eq 3)
Verdict $ok1 'the blacklist is shared (Redis): every copy rejects the logged-out token.' 'a copy still accepted the token after logout.'
$summary += "[1] logout valid on all copies (JWT blacklist) : " + $(if ($ok1) { 'OK' } else { 'PROBLEM' })

# ---------------------------------------------------------------------------------------------
Write-Host "`n[2] Login rate limit (5 per minute per account) must count ACROSS the copies" -ForegroundColor Cyan
$mail = 'nobody-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '@shop.test'
$bad = Json-File @{ email = $mail; password = 'wrong-password' }
$tries = 1..8 | ForEach-Object { Call 'POST' "$base/auth/login" $null @('-H', 'Content-Type: application/json', '-d', $bad) }
Write-Host ('  8 wrong logins (status@copy): ' + (($tries | ForEach-Object { "$($_.Status)@$($_.Served)" }) -join '  '))
$statuses = @($tries | ForEach-Object { $_.Status })
$first429 = [array]::IndexOf($statuses, 429) + 1
Write-Host "  first 429 (Too Many Requests) at attempt: $(if ($first429 -gt 0) { $first429 } else { 'never' })"
$ok2 = ($first429 -eq 6)
Verdict $ok2 'the counter is shared (Redis): the limit works as one, whatever copy answers.' 'the limit was not applied after 5 attempts: each copy may count on its own.'
$summary += "[2] rate limit counted across copies (429 at 6) : " + $(if ($ok2) { 'OK' } else { 'PROBLEM' })

# ---------------------------------------------------------------------------------------------
Write-Host "`n[3] Product image upload: the file must be visible to everybody" -ForegroundColor Cyan
$ok3 = $false
$png = 'req5-probe.png'
[IO.File]::WriteAllBytes((Join-Path (Get-Location) $png), [Convert]::FromBase64String('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=='))
$login2 = Login-Admin
$tk = $login2.Json.access_token
$create = Call 'POST' "$base/products" $tk @('-F', 'name=REQ5 probe product', '-F', 'price=1.00', '-F', 'category=req5-probe', '-F', 'description=temporary - deleted by the script', '-F', "image=@$png;type=image/png")
if ($create.Status -ne 201) {
    Write-Host "  could not create the test product (status $($create.Status)): $($create.Body)" -ForegroundColor Red
    $summary += '[3] image upload visible to everybody          : not tested (create failed)'
} else {
    $data = $create.Json.data
    if (-not $data) { $data = $create.Json }
    $id = $data.id
    $imgPath = ([uri]$data.image_url).AbsolutePath
    $file = Split-Path $imgPath -Leaf
    Write-Host "  upload answered by copy: $($create.Served)   file: $imgPath"

    $codes = 1..3 | ForEach-Object { Http-Code "$web$imgPath" }
    Write-Host ('  GET the image 3 times (HTTP status): ' + ($codes -join '  '))
    $ok3 = (@($codes | Where-Object { $_ -eq '200' }).Count -eq 3)

    Write-Host '  where is the file really stored?'
    foreach ($s in 'app', 'app2', 'app3') {
        $names = @(docker compose exec -T $s ls public/uploads/products 2>$null)
        $has = $names -contains $file
        Write-Host ("    {0,-5} {1}" -f $s, $(if ($has) { 'HAS the file' } else { '-' }))
    }
    Verdict $ok3 'the image is reachable.' 'the file exists on ONE copy only (its own local disk); nginx and the other copies cannot see it.'

    $del = Call 'DELETE' "$base/products/$id" $tk
    Write-Host "  cleanup: DELETE product answered by copy $($del.Served) (status $($del.Status))"
    $left = @()
    foreach ($s in 'app', 'app2', 'app3') {
        $names = @(docker compose exec -T $s ls public/uploads/products 2>$null)
        if ($names -contains $file) { $left += $s }
    }
    if ($left.Count -gt 0) {
        Write-Host ("  the product is deleted but the picture is STILL on: " + ($left -join ', ') + "  (orphan file: the delete ran on a different copy)") -ForegroundColor Yellow
        foreach ($s in $left) { docker compose exec -T $s rm -f "public/uploads/products/$file" | Out-Null }
        Write-Host '  (orphan removed by the script)'
    }
    $summary += "[3] image upload visible to everybody          : " + $(if ($ok3) { 'OK' } else { 'PROBLEM' })
}
Remove-Item $png -ErrorAction SilentlyContinue

# ---------------------------------------------------------------------------------------------
Write-Host "`n[4] Logs: do all the copies send their logs to ONE place (docker compose logs)?" -ForegroundColor Cyan
# (a) which log channel does every copy really use? (the cached config decides)
$allStderr = $true
foreach ($s in 'app', 'app2', 'app3') {
    $ch = (docker compose exec -T $s php artisan tinker --execute="echo config('logging.default');" 2>$null | Out-String).Trim()
    Write-Host ("  {0,-5} logging.default = {1}" -f $s, $ch)
    if ($ch -notmatch 'stderr') { $allStderr = $false }
}
# (b) write a marker on the stderr of each copy's main process and read all three in ONE command
$mark = 'req5-probe-log'
foreach ($s in 'app', 'app2', 'app3') {
    docker compose exec -T $s sh -c "echo $mark-from-`$(hostname) > /proc/1/fd/2" 2>&1 | Out-Null
}
Start-Sleep -Seconds 1
$central = @(docker compose logs app app2 app3 --no-log-prefix 2>$null | Select-String $mark | ForEach-Object { $_.Line.Trim() })
Write-Host "  one command (docker compose logs app app2 app3) shows $($central.Count) probe line(s):"
$central | Select-Object -Last 3 | ForEach-Object { Write-Host "    $_" }
Verdict $allStderr 'every copy logs to stderr: one command shows the logs of all the copies.' 'the copies still write to their own storage/logs/laravel.log (separate volumes): a line written on app2 is invisible from app1 and app3. After changing LOG_CHANNEL run: docker compose exec app php artisan optimize, then restart the copies.'
$summary += '[4] one place to read all the logs             : ' + $(if ($allStderr) { 'OK' } else { 'PROBLEM' })

# ---------------------------------------------------------------------------------------------
Write-Host "`n===== SUMMARY ($Label) =====" -ForegroundColor Cyan
$summary | ForEach-Object { Write-Host "  $_" }
Write-Host "`nNote from step 1: when the app copies are recreated, nginx keeps their OLD addresses (502) until nginx itself is recreated."
Write-Host "`nSaved to: $out"
Stop-Transcript | Out-Null
