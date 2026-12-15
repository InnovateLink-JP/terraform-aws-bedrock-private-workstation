param(
    [Parameter(Mandatory)][ValidatePattern('^[a-z0-9][a-z0-9-]{0,31}$')][string]$UserId,
    [string]$Region = 'ap-northeast-1',
    [string]$Profile = 'default',
    [string]$ConfigDir
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$ConfigDir = if ($ConfigDir) { (Resolve-Path -LiteralPath $ConfigDir).Path } else { Join-Path $repo 'examples/complete' }
$storage = Join-Path $repo '.local/pki'
$openssl = Get-Command openssl -ErrorAction SilentlyContinue
$opensslPath = if ($openssl) { $openssl.Source } else { 'C:/Program Files/Git/usr/bin/openssl.exe' }
if (-not (Test-Path -LiteralPath $opensslPath)) { throw 'OpenSSL is required.' }

function Invoke-OpenSsl([string[]]$OpenSslArgs) {
    & $opensslPath @OpenSslArgs
    if ($LASTEXITCODE -ne 0) { throw "OpenSSL operation failed ($($OpenSslArgs[0]))." }
}

Push-Location $repo
try {
    $endpoint = terraform "-chdir=$ConfigDir" output -raw vpn_endpoint_id
    if ($LASTEXITCODE -ne 0 -or $endpoint -notmatch '^cvpn-endpoint-') { throw 'Missing VPN endpoint.' }

    Push-Location $storage
    try {
        # index.txt columns: status, expiry, revocation, serial, file, subject. Renewals leave earlier certificates valid.
        $serials = @(Get-Content -LiteralPath 'index.txt' | ForEach-Object { ,($_ -split "`t") } |
            Where-Object { $_.Count -ge 6 -and $_[0] -eq 'V' -and $_[5] -eq "/CN=$UserId" } | ForEach-Object { $_[3] })
        foreach ($serial in $serials) {
            if ($serial -notmatch '^[0-9A-F]+$') { throw 'Unexpected serial in index.txt.' }
            Invoke-OpenSsl @('ca', '-config', 'openssl.cnf', '-revoke', "issued/$serial.pem")
        }
        Invoke-OpenSsl @('ca', '-config', 'openssl.cnf', '-gencrl', '-out', 'crl.pem')
        $crl = Join-Path $storage 'crl.pem'
    }
    finally {
        Pop-Location
    }

    aws ec2 import-client-vpn-client-certificate-revocation-list --client-vpn-endpoint-id $endpoint `
        --certificate-revocation-list "file://$crl" --region $Region --profile $Profile --no-cli-pager --output json | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not import the revocation list.' }

    $raw = aws ec2 describe-client-vpn-connections --client-vpn-endpoint-id $endpoint --region $Region --profile $Profile --no-cli-pager `
        --query "Connections[?CommonName=='$UserId' && Status.Code=='active'].ConnectionId" --output json
    if ($LASTEXITCODE -ne 0) { throw 'Could not list the VPN connections.' }
    $ids = @($raw | ConvertFrom-Json)
    foreach ($id in $ids) {
        aws ec2 terminate-client-vpn-connections --client-vpn-endpoint-id $endpoint --connection-id $id --region $Region --profile $Profile --no-cli-pager --output json | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Could not terminate connection $id." }
    }

    Remove-Item -LiteralPath (Join-Path $storage "client-$UserId.cert.pem"), (Join-Path $storage "client-$UserId.key.pem"), (Join-Path $storage "client-$UserId.csr.pem"), (Join-Path $repo ".local/$UserId.ovpn") -Force -ErrorAction SilentlyContinue
    Write-Output "Revoked $($serials.Count) VPN certificate(s) of $UserId and ended $($ids.Count) active connection(s)."
}
finally {
    Pop-Location
}
