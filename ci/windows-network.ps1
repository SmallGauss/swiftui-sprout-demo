# GitHub CLI reads HTTPS_PROXY. Honor explicit settings; otherwise mirror only
# the same local Windows proxy used for all GitHub endpoints in this workflow.
function Get-SproutHttpsProxy {
    if ($env:HTTPS_PROXY -or $env:ALL_PROXY -or $env:NO_PROXY) { return $env:HTTPS_PROXY }
    try {
        $proxy = [Net.WebRequest]::GetSystemWebProxy()
        $selected = $null
        foreach ($site in 'https://github.com', 'https://api.github.com', 'https://objects.githubusercontent.com') {
            $uri = [Uri]$site
            if ($proxy.IsBypassed($uri)) { return $null }
            $route = $proxy.GetProxy($uri)
            if (-not $route.IsLoopback -or $route.UserInfo -or $route.Scheme -notin 'http','https') { return $null }
            if ($selected -and $selected -ne $route.AbsoluteUri) { return $null }
            $selected = $route.AbsoluteUri
        }
        return $selected
    } catch {
        return $null
    }
}
