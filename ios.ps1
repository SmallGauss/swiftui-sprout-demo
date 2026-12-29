[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('doctor', 'push', 'dispatch', 'fetch')]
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
    if ($Command -in 'push', 'dispatch' -and $repo -ne 'SmallGauss/swiftui-sprout-demo') {
        throw 'Push and dispatch are restricted to SmallGauss/swiftui-sprout-demo.'
    }
    $info = Get-GitHubJson "repos/$repo"
    if ($info.full_name -ne $repo -or $info.visibility -ne 'public') {
        throw 'Stopped: origin must point directly to a public GitHub repository.'
    }
    Write-Host "Public repository: https://github.com/$repo"
    if ($Command -eq 'doctor') {
        Write-Host 'Ready. Review and commit your changes before running .\ios.ps1 push.'
        exit 0
    }

    $explicitRun = [bool]$RunId
    $sha = $null
    $event = 'push'
    if (-not $RunId) {
        $branch = Invoke-Tool $git @('symbolic-ref', '--short', 'HEAD')
        $sha = Invoke-Tool $git @('rev-parse', 'HEAD')
        $ref = [Uri]::EscapeDataString($branch)
        $runs = "repos/$repo/actions/workflows/ios.yml/runs?head_sha=$sha&branch=$ref"
        if ($Command -in 'push', 'dispatch') {
            if ($branch -cnotmatch '^(main|dev/.+)$') { throw 'Use main or dev/**.' }
            if (Invoke-Tool $git @('status', '--porcelain')) { throw 'Review and commit or stash your changes first.' }
        }
        if ($Command -eq 'push') {
            Write-Host "Pushing $branch at $sha"
            Invoke-Tool $git @('-c', 'credential.helper=', '-c', 'credential.helper=!gh auth git-credential',
                'push', '--no-follow-tags', '--recurse-submodules=no', 'origin', "HEAD:refs/heads/$branch")
        } elseif ($Command -eq 'dispatch') {
            $event = 'workflow_dispatch'
            if ((Get-GitHubJson "repos/$repo/git/ref/heads/$ref").object.sha -ne $sha) {
                throw 'The remote branch does not match HEAD. Use .\ios.ps1 push for a new commit.'
            }
            $actor = (Get-GitHubJson 'user').login
            $old = (Get-GitHubJson "$runs&per_page=30").workflow_runs
            foreach ($item in $old) {
                if ($item.status -ne 'completed') {
                    throw "Already running. Use .\ios.ps1 fetch -RunId $($item.id)"
                }
            }
            $lastId = [long]($old | Measure-Object -Property id -Maximum).Maximum
            # Dispatch exactly once. Older CLI versions may not print a run URL.
            $reply = Invoke-Tool $gh @('workflow', 'run', 'ios.yml', '--ref', $branch, '-R', "github.com/$repo")
            if ("$reply" -match "https://github\.com/$([regex]::Escape($repo))/actions/runs/(\d+)\b") {
                $RunId = $Matches[1]
            }
            $runs += "&actor=$([Uri]::EscapeDataString($actor))"
        }
        for ($i = 0; -not $RunId -and $i -lt 20; $i++) {
            $list = Get-GitHubJson "$runs&event=$event&per_page=2"
            $found = @($list.workflow_runs)
            if ($Command -eq 'dispatch') {
                $found = @($found | Where-Object { $_.id -gt $lastId -and $_.actor.login -eq $actor })
                if ($found.Count -gt 1) { throw 'Multiple new runs. Select one with .\ios.ps1 fetch -RunId ID.' }
            }
            if ($found.Count) { $RunId = $found[0].id; break }
            Start-Sleep -Seconds 5
        }
        if (-not $RunId) { throw "No ios.yml $event run found for $sha. Check Actions and use .\ios.ps1 fetch -RunId ID." }
    }

    Write-Host "https://github.com/$repo/actions/runs/$RunId"
    $deadline = [DateTime]::UtcNow.AddMinutes(45)
    $previous = ''
    do {
        $run = Get-GitHubJson "repos/$repo/actions/runs/$RunId"
        if ($run.repository.full_name -ne $repo -or $run.id -ne $RunId -or $run.path -cne '.github/workflows/ios.yml' -or
            ($sha -and ($run.head_sha -ne $sha -or $run.head_branch -cne $branch -or $run.event -ne $event)) -or
            ($Command -eq 'dispatch' -and $run.actor.login -ne $actor)) {
            throw 'The repository, workflow, actor, branch or commit did not match.'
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
    $ipa = Join-Path $folder 'Sprout-unsigned.ipa'
    $checksum = "$ipa.sha256"
    if ($explicitRun -and -not (Test-Path -LiteralPath $ipa) -and -not (Test-Path -LiteralPath $checksum)) {
        Write-Warning 'This older run contains no IPA. Use dispatch on the updated branch to build one.'
        exit 0
    }
    $line = (Get-Content -LiteralPath $checksum -Encoding UTF8 -Raw).TrimEnd()
    if ($line -cnotmatch '^([0-9A-Fa-f]{64}) [ *]Sprout-unsigned\.ipa$' -or
        (Get-FileHash -LiteralPath $ipa -Algorithm SHA256).Hash -ne $Matches[1]) {
        throw "Invalid or mismatched SHA-256 for $ipa"
    }
    Write-Host "SHA-256 verified: $checksum"
    Write-Host "Unsigned IPA: $ipa"
    Write-Host 'Re-sign with a valid iOS identity and provisioning profile before installing on a device.'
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
