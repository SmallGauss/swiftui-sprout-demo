[CmdletBinding()]
param()

# Initial setup is deliberately read-only with respect to Git repositories.
# Authentication is interactive and never passes credentials through the project.
$ErrorActionPreference = 'Stop'
$oldProxy = $env:HTTPS_PROXY
try {
    . (Join-Path $PSScriptRoot 'ci\windows-network.ps1')
    $env:HTTPS_PROXY = Get-SproutHttpsProxy
    $gh = Join-Path $PSScriptRoot '.tools\gh\bin\gh.exe'
    if (-not (Test-Path -LiteralPath $gh -PathType Leaf)) {
        $gh = Get-Command gh.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1 -ExpandProperty Source
    }
    $ErrorActionPreference = 'Continue'
    & $gh auth status --hostname github.com --active 1>$null 2>$null
    $status = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($status -ne 0) {
        & $gh auth login --hostname github.com --git-protocol https --web --skip-ssh-key --scopes workflow
        if ($LASTEXITCODE -ne 0) { throw 'GitHub authorization was not completed.' }
    }
    & (Join-Path $PSScriptRoot 'ios.ps1') doctor
    exit $LASTEXITCODE
} finally {
    $env:HTTPS_PROXY = $oldProxy
}
