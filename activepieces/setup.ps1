# Generates the Activepieces secrets into gitignored files next to this script.
# Run once:  powershell -ExecutionPolicy Bypass -File .\setup.ps1
# It never overwrites: losing AP_ENCRYPTION_KEY makes every saved connection unreadable.
$ErrorActionPreference = 'Stop'

$targets = '.env.local', '.env.db.local', '.env.redis.local', '.env.worker.local' |
    ForEach-Object { Join-Path $PSScriptRoot $_ }
$existing = @($targets | Where-Object { Test-Path -LiteralPath $_ })
if ($existing.Count -gt 0) {
    throw "Secret files already exist, nothing changed: $($existing -join ', ')"
}

function New-HexSecret([int]$Bytes) {
    $buffer = New-Object byte[] $Bytes
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($buffer) } finally { $rng.Dispose() }
    -join ($buffer | ForEach-Object { $_.ToString('x2') })
}

function ConvertTo-Base64Url([byte[]]$Data) {
    [Convert]::ToBase64String($Data).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

# Same token the image's entrypoint builds from the JWT secret. The worker gets only
# this token, so it never holds the JWT secret itself.
function New-WorkerToken([string]$JwtSecret) {
    $utf8 = [System.Text.Encoding]::UTF8
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $header = '{"alg":"HS256","typ":"JWT","kid":"1"}'
    $payload = '{{"id":"{0}","type":"WORKER","iat":{1},"exp":{2},"iss":"activepieces"}}' -f `
        [guid]::NewGuid(), $now, ($now + 3155760000)
    $unsigned = (ConvertTo-Base64Url $utf8.GetBytes($header)) + '.' + (ConvertTo-Base64Url $utf8.GetBytes($payload))
    $hmac = New-Object System.Security.Cryptography.HMACSHA256 (, $utf8.GetBytes($JwtSecret))
    try { "$unsigned." + (ConvertTo-Base64Url $hmac.ComputeHash($utf8.GetBytes($unsigned))) } finally { $hmac.Dispose() }
}

function Write-EnvFile([string]$Name, [string[]]$Lines) {
    $noBom = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText((Join-Path $PSScriptRoot $Name), (($Lines -join "`n") + "`n"), $noBom)
}

$encryptionKey = New-HexSecret 16   # 32 hex characters, as Activepieces requires
$jwtSecret = New-HexSecret 32
$dbPassword = New-HexSecret 32
$redisPassword = New-HexSecret 32

Write-EnvFile '.env.local' @(
    "AP_ENCRYPTION_KEY=$encryptionKey"
    "AP_JWT_SECRET=$jwtSecret"
    "AP_POSTGRES_PASSWORD=$dbPassword"
    "AP_REDIS_PASSWORD=$redisPassword"
)
Write-EnvFile '.env.db.local' @("POSTGRES_PASSWORD=$dbPassword")
Write-EnvFile '.env.redis.local' @("REDIS_PASSWORD=$redisPassword")
Write-EnvFile '.env.worker.local' @("AP_WORKER_TOKEN=$(New-WorkerToken $jwtSecret)")

Write-Output 'Secrets written (not shown). Back up activepieces\.env.local somewhere safe.'
