[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('doctor', 'push', 'fetch')]
    [string]$Command = 'doctor',
    [ValidateRange(1, [long]::MaxValue)]
    [long]$RunId
)

$ErrorActionPreference = 'Stop'
$savedPath = $env:PATH
$savedHost = $env:GH_HOST
$savedHttpsProxy = $env:HTTPS_PROXY
$savedPrompt = $env:GH_PROMPT_DISABLED
$savedGitPrompt = $env:GIT_TERMINAL_PROMPT
$savedEncoding = [Console]::OutputEncoding

function Invoke-Tool([string]$Exe, [string[]]$Arguments, [int]$Tries = 1) {
    # Windows PowerShell 5.1 wraps native stderr in ErrorRecords even on success.
    for ($i = 1; $i -le $Tries; $i++) {
        $ErrorActionPreference = 'Continue'
        $lines = @(& $Exe @Arguments 2>&1)
        $code = $LASTEXITCODE
        $ErrorActionPreference = 'Stop'
        if ($code -eq 0) {
            return ($lines | Where-Object { $_ -is [string] })
        }
        if ($i -lt $Tries) { Start-Sleep -Seconds (2 * $i) }
    }
    throw "$([IO.Path]::GetFileName($Exe)) failed ($code). $($lines -join [Environment]::NewLine)"
}

function Get-GitHubJson([string]$Endpoint) {
    $result = Invoke-Tool $gh @('api', '--hostname', 'github.com', $Endpoint) 3
    return ($result -join "`n" | ConvertFrom-Json)
}

Push-Location -LiteralPath $PSScriptRoot
try {
    if ($RunId -and $Command -ne 'fetch') { throw 'Use -RunId only with fetch.' }
    . (Join-Path $PSScriptRoot 'ci\windows-network.ps1')
    $env:HTTPS_PROXY = Get-SproutHttpsProxy
    [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
    $env:GH_HOST = 'github.com'
    $env:GH_PROMPT_DISABLED = '1'
    $env:GIT_TERMINAL_PROMPT = '0'
    $git = Get-Command 'git.exe' -CommandType Application -ErrorAction Stop | Select-Object -First 1 -ExpandProperty Source
    $gh = Join-Path $PSScriptRoot '.tools\gh\bin\gh.exe'
    if (-not (Test-Path -LiteralPath $gh -PathType Leaf)) {
        $gh = Get-Command 'gh.exe' -CommandType Application -ErrorAction Stop | Select-Object -First 1 -ExpandProperty Source
    }
    $env:PATH = "$(Split-Path -Parent $gh);$savedPath"
    if ($Command -eq 'doctor') {
        Invoke-Tool $git @('--version')
        Invoke-Tool $gh @('--version')
        Write-Host "If signed out, run: & '$gh' auth login -h github.com -p https -w -s workflow"
        Write-Host "GitHub account: $((Get-GitHubJson 'user').login)"
    }

    $root = Invoke-Tool $git @('rev-parse', '--show-toplevel')
    if ([IO.Path]::GetFullPath($root) -ne $PSScriptRoot) { throw 'Run from a standalone Sprout repository.' }
    $urls = @(Invoke-Tool $git @('remote', 'get-url', '--all', 'origin'))
    $pushUrls = @(Invoke-Tool $git @('remote', 'get-url', '--push', '--all', 'origin'))
    if ($urls.Count -ne 1 -or $pushUrls.Count -ne 1 -or $pushUrls[0] -ne $urls[0] -or
        $urls[0] -notmatch '^https://github\.com/([A-Za-z0-9-]+)/([A-Za-z0-9_.-]+?)\.git$') {
        throw 'Set a single HTTPS origin: https://github.com/OWNER/REPO.git'
    }
    $repo = "$($Matches[1])/$($Matches[2])"
    $info = Get-GitHubJson "repos/$repo"
    if ($info.full_name -ne $repo -or $info.visibility -ne 'public') {
        throw 'Stopped: origin must point directly to a public GitHub repository.'
    }
    Write-Host "Public repository: https://github.com/$repo"
    if ($Command -eq 'doctor') {
        Write-Host 'Ready. Review and commit your changes before running .\ios.ps1 push.'
        exit 0
    }

    $sha = $null
    if (-not $RunId) {
        $branch = Invoke-Tool $git @('symbolic-ref', '--short', 'HEAD')
        $sha = Invoke-Tool $git @('rev-parse', 'HEAD')
        if ($Command -eq 'push') {
            if ($branch -cnotmatch '^(main|dev/.+)$') { throw 'Push is limited to main or dev/**.' }
            if (Invoke-Tool $git @('status', '--porcelain')) { throw 'Review and commit or stash your changes first.' }
            Write-Host "Pushing $branch at $sha"
            Invoke-Tool $git @('-c', 'credential.helper=', '-c', 'credential.helper=!gh auth git-credential',
                'push', '--no-follow-tags', '--recurse-submodules=no', 'origin', "HEAD:refs/heads/$branch")
        }
        $filter = "head_sha=$sha&branch=$([Uri]::EscapeDataString($branch))&event=push&per_page=1"
        for ($i = 0; $i -lt 20; $i++) {
            $list = Get-GitHubJson "repos/$repo/actions/workflows/ios.yml/runs?$filter"
            if ($list.workflow_runs.Count) {
                $RunId = $list.workflow_runs[0].id
                break
            }
            Start-Sleep -Seconds 5
        }
        if (-not $RunId) { throw "No ios.yml push run for $sha. Check Actions, then retry .\ios.ps1 fetch." }
    }

    Write-Host "https://github.com/$repo/actions/runs/$RunId"
    $deadline = [DateTime]::UtcNow.AddMinutes(45)
    $previous = ''
    do {
        $run = Get-GitHubJson "repos/$repo/actions/runs/$RunId"
        if ($run.path -ne '.github/workflows/ios.yml' -or ($sha -and $run.head_sha -ne $sha)) {
            throw 'The workflow or commit did not match.'
        }
        if ($run.status -ne $previous) { Write-Host $run.status; $previous = $run.status }
        if ($run.status -eq 'completed') { break }
        if ([DateTime]::UtcNow -ge $deadline) { throw "Still waiting. Resume with .\ios.ps1 fetch -RunId $RunId" }
        Start-Sleep -Seconds 12
    } while ($true)

    $attempt = [int]$run.run_attempt
    $folder = Join-Path $PSScriptRoot ".runs\$RunId-$attempt"
    [IO.Directory]::CreateDirectory($folder) | Out-Null
    Write-Host "$($run.conclusion) - $($run.head_sha) - $folder"
    try {
        Invoke-Tool $gh @('run', 'download', "$RunId", '-R', "github.com/$repo",
            '--name', "ios-$RunId-$attempt", '--dir', $folder) 3
    } catch {
        Write-Warning $_.Exception.Message
        $logs = Invoke-Tool $gh @('run', 'view', "$RunId", '-R', "github.com/$repo",
            '--attempt', "$attempt", '--log') 2
        [IO.File]::WriteAllLines((Join-Path $folder 'actions.log'), [string[]]$logs, [Text.UTF8Encoding]::new($false))
        throw 'Artifact unavailable. See actions.log or the run URL above.'
    }
    $errorsFile = Join-Path $folder 'errors.txt'
    if (Test-Path -LiteralPath $errorsFile) { Get-Content -LiteralPath $errorsFile -Encoding UTF8 -TotalCount 35 }
    if ($run.conclusion -ne 'success') { throw 'Check the logs, edit, commit and run .\ios.ps1 push again.' }
    foreach ($name in '01-start', '02-watered', '03-grown') {
        $png = Join-Path $folder "screenshots\$name.png"
        if (-not (Test-Path -LiteralPath $png -PathType Leaf)) { throw "Missing $png" }
        Write-Host $png
    }
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
} finally {
    $env:HTTPS_PROXY = $savedHttpsProxy
    $env:PATH = $savedPath
    $env:GH_HOST = $savedHost
    $env:GH_PROMPT_DISABLED = $savedPrompt
    $env:GIT_TERMINAL_PROMPT = $savedGitPrompt
    [Console]::OutputEncoding = $savedEncoding
    Pop-Location
}
exit 0
