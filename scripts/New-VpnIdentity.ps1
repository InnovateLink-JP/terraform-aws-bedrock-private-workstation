param(
    [Parameter(Mandatory)][ValidatePattern('^[a-z0-9][a-z0-9-]{0,31}$')][string]$UserId,
    [string]$Region = 'ap-northeast-1',
    [string]$Profile = 'default',
    [switch]$RegisterServer,
    [switch]$Renew,
    [switch]$RenewServer
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$storage = Join-Path $repo '.local/pki'
if (-not (Test-Path -LiteralPath $storage)) {
    New-Item -ItemType Directory -Path $storage | Out-Null
}
$openssl = Get-Command openssl -ErrorAction SilentlyContinue
$opensslPath = if ($openssl) { $openssl.Source } else { 'C:/Program Files/Git/usr/bin/openssl.exe' }
if (-not (Test-Path -LiteralPath $opensslPath)) { throw 'OpenSSL is required.' }

function Invoke-OpenSsl([string[]]$OpenSslArgs) {
    & $opensslPath @OpenSslArgs
    if ($LASTEXITCODE -ne 0) { throw "OpenSSL operation failed ($($OpenSslArgs[0]))." }
}

Push-Location $storage
try {
    if (-not (Test-Path -LiteralPath 'ca.cert.pem')) {
        if (Test-Path -LiteralPath 'ca.key.pem') { throw 'Incomplete CA state requires review.' }
        New-Item -ItemType Directory -Path issued | Out-Null
        [IO.File]::WriteAllText((Join-Path $storage 'index.txt'), '')
        [IO.File]::WriteAllText((Join-Path $storage 'serial'), "1000`n")
        [IO.File]::WriteAllText((Join-Path $storage 'crlnumber'), "1000`n")
        Invoke-OpenSsl @('req','-x509','-newkey','rsa:2048','-nodes','-sha256','-days','1825',
            '-subj','/CN=Bedrock Private Workstation Client VPN CA','-addext','basicConstraints=critical,CA:TRUE,pathlen:0',
            '-addext','keyUsage=critical,keyCertSign,cRLSign','-keyout','ca.key.pem','-out','ca.cert.pem')
    }

    @'
[ca]
default_ca = local
[local]
database = index.txt
new_certs_dir = issued
certificate = ca.cert.pem
private_key = ca.key.pem
serial = serial
crlnumber = crlnumber
default_md = sha256
default_days = 90
default_crl_days = 1825
policy = common_name
unique_subject = no
[common_name]
commonName = supplied
[vpn_server]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = DNS:vpn.bedrock-private-workstation.internal
[vpn_client]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = clientAuth
'@ | Set-Content -LiteralPath 'openssl.cnf' -Encoding ascii

    function New-Certificate($Stem, $SubjectName, $Extension, $Days, [bool]$Replace) {
        if ($Replace) { Remove-Item -LiteralPath "$Stem.cert.pem", "$Stem.key.pem", "$Stem.csr.pem" -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath "$Stem.cert.pem") { return }
        if (Test-Path -LiteralPath "$Stem.key.pem") { throw "Incomplete certificate: $Stem" }
        Invoke-OpenSsl @('req','-new','-newkey','rsa:2048','-nodes','-sha256',
            '-subj',"/CN=$SubjectName",'-keyout',"$Stem.key.pem",'-out',"$Stem.csr.pem")
        Invoke-OpenSsl @('ca','-config','openssl.cnf','-batch','-notext','-extensions',$Extension,
            '-days',"$Days",'-in',"$Stem.csr.pem",'-out',"$Stem.cert.pem")
    }

    New-Certificate 'server' 'vpn.bedrock-private-workstation.internal' 'vpn_server' 365 $RenewServer
    New-Certificate "client-$UserId" $UserId 'vpn_client' 90 $Renew
    Invoke-OpenSsl @('verify','-CAfile','ca.cert.pem','-purpose','sslclient',"client-$UserId.cert.pem")

    if ($RegisterServer -or $RenewServer) {
        $arnFile = Join-Path $storage 'server-acm-arn.txt'
        if (Test-Path -LiteralPath $arnFile) {
            if ($RenewServer) {
                $existingArn = (Get-Content -Raw -LiteralPath $arnFile).Trim()
                aws acm import-certificate --profile $Profile --region $Region --no-cli-pager --certificate-arn $existingArn `
                    --certificate "fileb://$(Join-Path $storage 'server.cert.pem')" `
                    --private-key "fileb://$(Join-Path $storage 'server.key.pem')" `
                    --certificate-chain "fileb://$(Join-Path $storage 'ca.cert.pem')" | Out-Null
                if ($LASTEXITCODE -ne 0) { throw 'ACM re-import failed.' }
            }
        }
        else {
            $arn = aws acm import-certificate --profile $Profile --region $Region --no-cli-pager --output text --query CertificateArn `
                --certificate "fileb://$(Join-Path $storage 'server.cert.pem')" `
                --private-key "fileb://$(Join-Path $storage 'server.key.pem')" `
                --certificate-chain "fileb://$(Join-Path $storage 'ca.cert.pem')" `
                --tags Key=Project,Value=bedrock-private-workstation
            if ($LASTEXITCODE -ne 0 -or $arn -notmatch '^arn:aws:acm:') { throw 'ACM import failed.' }
            $arn | Set-Content -LiteralPath $arnFile -Encoding ascii
        }
        Write-Output "ACM certificate registered for $Region."
    }
}
finally {
    Pop-Location
}
