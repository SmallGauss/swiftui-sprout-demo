[CmdletBinding()]
param(
    [switch]$PublishPublicDemo
)

$ErrorActionPreference = 'Stop'
$oldHostName = $env:GH_HOST
$oldHttpsProxy = $env:HTTPS_PROXY
Push-Location -LiteralPath $PSScriptRoot
try {
    $env:GH_HOST = 'github.com'
    if (-not $PublishPublicDemo) {
        Write-Host 'Creates public github.com/<your-account>/swiftui-sprout-demo.'
        Write-Host 'The committed history, test logs and screenshots will be public.'
        Write-Host 'Review git log and git ls-files, then run .\first-run.ps1 -PublishPublicDemo'
        exit 0
    }
    . (Join-Path $PSScriptRoot 'ci\windows-network.ps1')
    $env:HTTPS_PROXY = Get-SproutHttpsProxy
    $gh = Join-Path $PSScriptRoot '.tools\gh\bin\gh.exe'
    if (-not (Test-Path -LiteralPath $gh -PathType Leaf)) {
        $gh = Get-Command gh.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1 -ExpandProperty Source
    }
    $root = git rev-parse --show-toplevel
    if ($LASTEXITCODE -ne 0 -or [IO.Path]::GetFullPath($root) -ne $PSScriptRoot) {
        throw 'A standalone local Git checkout is required.'
    }
    $branch = git symbolic-ref --short HEAD
    if ($LASTEXITCODE -ne 0 -or $branch -cne 'main') { throw 'Start from the main branch.' }
    $pending = git status --porcelain
    if ($LASTEXITCODE -ne 0 -or $pending) { throw 'Review uncommitted changes before publishing.' }
    $remotes = git remote
    if ($LASTEXITCODE -ne 0 -or $remotes) { throw 'A remote is already configured. Use .\ios.ps1 doctor and .\ios.ps1 push.' }
    $files = git ls-files
    if ($LASTEXITCODE -ne 0 -or !($files -contains '.github/workflows/ios.yml')) {
        throw 'Missing the committed demo workflow.'
    }
    $ErrorActionPreference = 'Continue'
    & $gh auth status --hostname github.com --active 1>$null 2>$null
    $authStatus = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($authStatus -ne 0) {
        & $gh auth login --hostname github.com --git-protocol https --web --skip-ssh-key --scopes workflow
        if ($LASTEXITCODE -ne 0) { throw 'GitHub authorization was not completed.' }
    }
    $account = & $gh api --hostname github.com user --jq .login
    if ($LASTEXITCODE -ne 0 -or $account -notmatch '^[A-Za-z0-9-]+$') { throw 'Could not identify the GitHub user.' }
    $repo = "$account/swiftui-sprout-demo"
    Write-Host "Creating public repository https://github.com/$repo"
    & $gh repo create $repo --public --description 'Sprout | SwiftUI, XCTest and iOS Simulator screenshots from Windows'
    if ($LASTEXITCODE -ne 0) { throw 'Repository creation failed. No existing repository was modified.' }
    git remote add origin "https://github.com/$repo.git"
    if ($LASTEXITCODE -ne 0) { throw 'Could not set the new remote.' }
    & (Join-Path $PSScriptRoot 'ios.ps1') push
    exit $LASTEXITCODE
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
} finally {
    $env:HTTPS_PROXY = $oldHttpsProxy
    $env:GH_HOST = $oldHostName
    Pop-Location
}
