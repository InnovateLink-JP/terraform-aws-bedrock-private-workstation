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
Push-Location $repo
try {
    $endpoint = terraform "-chdir=$ConfigDir" output -raw vpn_endpoint_id
    if ($LASTEXITCODE -ne 0 -or $endpoint -notmatch '^cvpn-endpoint-') { throw 'Missing VPN endpoint.' }
    $response = aws ec2 export-client-vpn-client-configuration --client-vpn-endpoint-id $endpoint --region $Region --profile $Profile --no-cli-pager --output json
    if ($LASTEXITCODE -ne 0) { throw 'Could not export the VPN configuration.' }
    $config = ($response | ConvertFrom-Json).ClientConfiguration.TrimEnd()
    if ($config -match '<cert>|<key>') { throw 'Unexpected preexisting client credentials in template.' }
    $certificate = (Get-Content -Raw -LiteralPath (Join-Path $storage "client-$UserId.cert.pem")).Trim()
    $key = (Get-Content -Raw -LiteralPath (Join-Path $storage "client-$UserId.key.pem")).Trim()
    if ($config -notmatch '<ca>') {
        $ca = (Get-Content -Raw -LiteralPath (Join-Path $storage 'ca.cert.pem')).Trim()
        $config += "`n<ca>`n$ca`n</ca>"
    }
    if ($config -notmatch '(?m)^mssfix\s') { $config += "`nmssfix 1250" }
    $destination = Join-Path $repo ".local/$UserId.ovpn"
    [IO.File]::WriteAllText($destination, ("$config`n<cert>`n$certificate`n</cert>`n<key>`n$key`n</key>`n").Replace("`r`n","`n"))
    Write-Output "VPN configuration saved under .local/$UserId.ovpn."
}
finally {
    Pop-Location
}
