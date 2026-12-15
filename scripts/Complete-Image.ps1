param(
    [string]$Region = 'ap-northeast-1',
    [string]$Profile = 'default'
)
$ErrorActionPreference = 'Stop'
$env:AWS_CLI_OUTPUT_ENCODING = 'UTF-8'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$repo = Split-Path -Parent $PSScriptRoot
$idFile = Join-Path $repo '.local/ami-id.txt'
$builderFile = Join-Path $repo '.local/ami-builder-id.txt'

Push-Location $repo
try {
    $builder = (terraform -chdir=image output -raw builder_instance_id 2>$null)
    $builder = if ($LASTEXITCODE -eq 0 -and $builder) { $builder.Trim() } else { $null }
    if (Test-Path -LiteralPath $idFile) {
        $existing = (Get-Content -Raw -LiteralPath $idFile).Trim()
        if ($existing -notmatch '^ami-[a-f0-9]+$') { throw 'Invalid saved AMI ID.' }
        $recorded = if (Test-Path -LiteralPath $builderFile) { (Get-Content -Raw -LiteralPath $builderFile).Trim() } else { $null }
        if (-not $builder -or $builder -eq $recorded) {
            aws ec2 wait image-available --image-ids $existing --profile $Profile --region $Region
            if ($LASTEXITCODE -ne 0) { throw 'Saved AMI is not available.' }
            Write-Output $existing
            return
        }
    }

    if ($builder -notmatch '^i-[a-f0-9]+$') { throw 'Missing builder.' }
    $ready = $false
    $deadline = [DateTime]::UtcNow.AddMinutes(8)
    do {
        $console = aws ec2 get-console-output --latest --instance-id $builder --profile $Profile --region $Region --output json --no-cli-pager
        if ($LASTEXITCODE -ne 0) { throw 'Unable to read image-builder console output.' }
        $serial = ($console | ConvertFrom-Json).Output
        $serial | Set-Content -LiteralPath '.local/image-console.log' -Encoding utf8
        if ($serial -match 'CLAUDE_IMAGE_FAILED line=(\d+)') { throw "AMI build failed at line $($Matches[1]); see .local/image-console.log." }
        $ready = $serial -match 'CLAUDE_IMAGE_READY version=([0-9][^\r\n]*)'
        if (-not $ready) { Start-Sleep -Seconds 10 }
    } while (-not $ready -and [DateTime]::UtcNow -lt $deadline)
    if (-not $ready) { throw 'AMI build did not produce a success marker.' }
    $version = $Matches[1].Trim()
    $version | Set-Content -LiteralPath '.local/claude-code-version.txt' -Encoding utf8

    aws ec2 stop-instances --instance-ids $builder --region $Region --profile $Profile --output json --no-cli-pager | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not stop builder.' }
    aws ec2 wait instance-stopped --instance-ids $builder --region $Region --profile $Profile
    if ($LASTEXITCODE -ne 0) { throw 'Builder did not stop.' }

    $name = "bedrock-private-workstation-ubuntu-$([DateTime]::UtcNow.ToString('yyyyMMddHHmmss'))"
    $ami = aws ec2 create-image --instance-id $builder --name $name --region $Region --profile $Profile --no-cli-pager --query ImageId --output text `
        --tag-specifications 'ResourceType=image,Tags=[{Key=Project,Value=bedrock-private-workstation}]' 'ResourceType=snapshot,Tags=[{Key=Project,Value=bedrock-private-workstation}]'
    if ($LASTEXITCODE -ne 0 -or $ami -notmatch '^ami-[a-f0-9]+$') { throw 'CreateImage failed.' }
    $ami | Set-Content -LiteralPath $idFile -Encoding ascii
    $builder | Set-Content -LiteralPath $builderFile -Encoding ascii
    aws ec2 wait image-available --image-ids $ami --region $Region --profile $Profile
    if ($LASTEXITCODE -ne 0) { throw 'AMI has not become available; its ID is saved in .local/ami-id.txt.' }
    Write-Output $ami
}
finally {
    Pop-Location
}
