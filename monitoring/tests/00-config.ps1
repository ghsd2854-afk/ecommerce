
# Shared settings and helper functions for Requirement 6.
# Every other script starts with:
# . "$PSScriptRoot\00-config.ps1"

$ErrorActionPreference = 'Stop'

$Root        = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$BaseUrl     = 'http://localhost:8000'
$Api         = "$BaseUrl/api/v1"
$Prom        = 'http://localhost:9090'
$Grafana     = 'http://localhost:3000'
$ComposeArgs = @('-f', (Join-Path $Root 'docker-compose.yml'), '--project-directory', $Root)

function Write-Step([string]$Text) {
    Write-Host ''
    Write-Host "=== $Text" -ForegroundColor Cyan
}

function Write-Pass([string]$Text) {
    Write-Host "[PASS] $Text" -ForegroundColor Green
}

function Write-Fail([string]$Text) {
    Write-Host "[FAIL] $Text" -ForegroundColor Red
}

function Write-Info([string]$Text) {
    Write-Host "[INFO] $Text" -ForegroundColor Yellow
}

# Run Docker Compose against this project from any folder.
function Compose {
    & docker compose @ComposeArgs @args

    if ($LASTEXITCODE -ne 0) {
        throw "docker compose $($args -join ' ') failed (exit code $LASTEXITCODE)"
    }
}

# Clear cached login when needed.
function Reset-ShopLogin {
    Remove-Variable ShopLogin -Scope Global -Force -ErrorAction SilentlyContinue
    Write-Info 'Cached shop login cleared.'
}

# Login once per PowerShell session.
function Get-ShopLogin {

    if ($global:ShopLogin -and $global:ShopLogin.Token) {
        return $global:ShopLogin
    }

    $email = Read-Host 'Shop account e-mail'

    if ([string]::IsNullOrWhiteSpace($email)) {
        throw 'Shop e-mail cannot be empty.'
    }

    $secure = Read-Host 'Password' -AsSecureString

    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)

    try {
        $password = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
        $global:ShopTestPassword = $password
    }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }

    $body = @{
        email    = $email.Trim()
        password = $password
    } | ConvertTo-Json

    try {

        $response = Invoke-RestMethod `
            -Method Post `
            -Uri "$Api/auth/login" `
            -ContentType 'application/json' `
            -Headers @{ Accept = 'application/json' } `
            -Body $body

    }
    catch {

        $statusCode = $null

        if ($_.Exception.Response) {
            $statusCode = [int]$_.Exception.Response.StatusCode
        }

        if ($statusCode -eq 401) {
            Reset-ShopLogin
            throw 'Login failed (401). Check the shop e-mail and password. Expected account: customer@shop.test'
        }

        throw "Shop login request failed: $($_.Exception.Message)"
    }

    if (-not $response.access_token) {
        throw 'Login succeeded but access_token was not returned by the API.'
    }

    $global:ShopLogin = [pscustomobject]@{
        Token = $response.access_token
    }

    Write-Pass 'Shop login successful.'

    return $global:ShopLogin
}

# Create a real order using our own Correlation ID.
function New-ShopOrder {

    param(
        [string]$CorrelationId,
        [int]$ProductId = 3,
        [int]$Quantity = 1
    )

    if ([string]::IsNullOrWhiteSpace($CorrelationId)) {
        throw 'CorrelationId cannot be empty.'
    }

    $login = Get-ShopLogin

    $headers = @{
        Authorization       = "Bearer $($login.Token)"
        'X-Correlation-ID' = $CorrelationId
        Accept              = 'application/json'
    }

    $body = @{
        items = @(
            @{
                product_id = $ProductId
                quantity   = $Quantity
            }
        )
    } | ConvertTo-Json -Depth 5

    try {
        Invoke-RestMethod `
            -Method Post `
            -Uri "$Api/orders" `
            -Headers $headers `
            -ContentType 'application/json' `
            -Body $body
    }
    catch {
        if ($_.Exception.Response -and
            [int]$_.Exception.Response.StatusCode -eq 401) {

            Reset-ShopLogin
            throw 'Order request returned 401. Login token may have expired. Run the test again.'
        }

        throw
    }
}

# Read all Prometheus alerts.
function Get-PromAlerts {
    @((Invoke-RestMethod "$Prom/api/v1/alerts").data.alerts)
}

# Return the first value of an instant query.
function Get-PromValue([string]$Query) {

    $uri = "$Prom/api/v1/query?query=" +
        [uri]::EscapeDataString($Query)

    $result = (Invoke-RestMethod $uri).data.result

    if (-not $result) {
        return $null
    }

    return [double]$result[0].value[1]
}

# Wait until an alert reaches the requested state.
function Wait-PromAlert {

    param(
        [string]$Name,

        [ValidateSet('pending', 'firing', 'inactive')]
        [string]$State,

        [int]$TimeoutSec = 150,

        # Optional: only look at the alert instance whose job label matches (e.g. 'inventory')
        [string]$Job = ''
    )

    $deadline = (Get-Date).AddSeconds($TimeoutSec)

    while ((Get-Date) -lt $deadline) {

        $alert = Get-PromAlerts |
            Where-Object {
                $_.labels.alertname -eq $Name -and
                ($Job -eq '' -or $_.labels.job -eq $Job)
            } |
            Select-Object -First 1

        $current = if ($alert) {
            $alert.state
        }
        else {
            'inactive'
        }

        if ($current -eq $State) {
            Write-Host ''
            return $true
        }

        Write-Host '.' -NoNewline
        Start-Sleep -Seconds 3
    }

    Write-Host ''
    return $false
}

# Read JSON logs from shop services.
function Get-JsonLogs {

    param(
        [string[]]$Services = @(
            'app',
            'app2',
            'app3',
            'worker',
            'inventory'
        ),

        [string]$Since = '15m'
    )

    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'

    try {
        $lines = @(
            & docker compose @ComposeArgs logs @Services `
                --no-log-prefix --since $Since 2>$null
        )
    }
    finally {
        $ErrorActionPreference = $previous
    }

    foreach ($line in $lines) {

        $cleanLine = "$line".Trim()

        if ($cleanLine.StartsWith('{')) {

            try {
                $cleanLine | ConvertFrom-Json
            }
            catch {
                # Ignore non-JSON log lines.
            }
        }
    }
}

# Return all log lines carrying the requested Correlation ID.
function Get-Trace {

    param(
        [string]$CorrelationId,
        [string]$Since = '20m'
    )

    @(
        Get-JsonLogs -Since $Since |
        Where-Object {
            $_.correlation_id -eq $CorrelationId
        } |
        Sort-Object time
    )
}
