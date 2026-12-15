param(
    [Parameter(Mandatory)][ValidatePattern('^[a-z0-9][a-z0-9-]{0,31}$')][string]$UserId,
    [string]$Region = 'ap-northeast-1',
    [string]$Profile = 'default',
    [string]$DockerImage = 'bedrock-private-workstation-vpn-check:local',
    [string]$ConfigDir,
    [switch]$HostKeyOnly
)
$ErrorActionPreference = 'Stop'
$env:AWS_CLI_OUTPUT_ENCODING = 'UTF-8'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$repo = Split-Path -Parent $PSScriptRoot
$ConfigDir = if ($ConfigDir) { (Resolve-Path -LiteralPath $ConfigDir).Path } else { Join-Path $repo 'examples/complete' }
Push-Location $repo
try {
    $workstations = terraform "-chdir=$ConfigDir" output -json workstations | ConvertFrom-Json -AsHashtable
    if ($LASTEXITCODE -ne 0 -or -not $workstations.ContainsKey($UserId)) { throw 'Unknown workstation.' }
    $work = $workstations[$UserId]
    $raw = aws ec2 get-console-output --latest --instance-id $work.instance_id --region $Region --profile $Profile --no-cli-pager --output json
    if ($LASTEXITCODE -ne 0) { throw 'Unable to read workstation console output.' }
    $serial = ($raw | ConvertFrom-Json).Output
    $serial | Set-Content -LiteralPath ".local/workstation-$UserId-console.log" -Encoding utf8
    $serial -split "`n" | Select-String 'WORKSTATION_READY|PROVISION_FAILED|SMOKE_'
    $hostSection = [regex]::Match($serial, '(?s)BEGIN SSH HOST KEY KEYS\s*.*?END SSH HOST KEY KEYS')
    $publicHostKey = [regex]::Match($hostSection.Value, 'ssh-ed25519 [A-Za-z0-9+/=]+').Value
    if (-not $publicHostKey) { throw 'No EC2 host public key found in the AWS console output.' }
    $knownHosts = Join-Path $repo ".local/known-hosts-$UserId"
    [IO.File]::WriteAllText($knownHosts, "$($work.private_ip) $publicHostKey`n")
    if ($HostKeyOnly) {
        Write-Output "SSH host key saved under .local/known-hosts-$UserId."
        return
    }
    $localScript = (Resolve-Path 'scripts/vpn-smoke.sh').Path
    $vpn = (Resolve-Path ".local/$UserId.ovpn").Path
    $key = (Resolve-Path ".local/ssh-$UserId.key").Path

    docker run --rm --cap-add NET_ADMIN --device /dev/net/tun `
        --mount "type=bind,source=$localScript,target=/test/run.sh,readonly" `
        --mount "type=bind,source=$vpn,target=/test/client.ovpn,readonly" `
        --mount "type=bind,source=$key,target=/test/identity,readonly" `
        --mount "type=bind,source=$knownHosts,target=/test/known_hosts,readonly" `
        $DockerImage sh /test/run.sh $work.private_ip
    if ($LASTEXITCODE -ne 0) { throw 'Remote VPN and SSH verification failed.' }
}
finally {
    Pop-Location
}
