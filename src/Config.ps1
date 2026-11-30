# Agent configuration: T3 + telemetry, guidelines, MCP, plugins and skills. Keep this file ASCII-only.
#
# Each item has Set / Remove / Test functions. Test returns OK | Missing | Outdated | NotApplicable.
# An agent's items are skipped (NotApplicable) until that agent is present:
#   Claude      -> `claude` on PATH
#   Codex       -> `codex` on PATH
#   Antigravity -> a T3 Antigravity profile exists (created when Antigravity first runs in T3)

$script:UnityMcpUrl = 'http://127.0.0.1:8080/mcp'
$script:UnityPluginId = 'unity@unity-agent-plugin'
$script:UnityMarketplace = 'unity-agent-plugin'
$script:UnityMarketplaceUrl = 'https://github.com/Unity-Technologies/unity-agent-plugin.git'
$script:GuidelineMarker = 'UNITYAIDEVKIT'

function Get-ClaudeHome { Join-Path $script:UserHome '.claude' }
function Get-ClaudeJsonPath { Join-Path $script:UserHome '.claude.json' }
function Get-CodexHome { if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $script:UserHome '.codex' } }
function Get-CodexConfigPath { Join-Path (Get-CodexHome) 'config.toml' }
function Get-GeminiHome { Join-Path $script:UserHome '.gemini' }
function Get-AntigravityConfigDir { Join-Path (Get-GeminiHome) 'config' }

# T3 runs Antigravity with a private GEMINI_HOME per provider instance:
# <T3 home>\userdata\providers\antigravity\<sha256 of instance id>. On each launch T3 links
# ~/.gemini/config/skills and copies ~/.gemini/GEMINI.md into it, but MCP servers are read only
# from the profile's own config\mcp_config.json.
function Get-AntigravityProfiles {
    $root = Join-Path (Get-T3Home) 'userdata\providers\antigravity'
    if (-not (Test-Path -LiteralPath $root)) { return @() }
    return @(Get-ChildItem -LiteralPath $root -Directory | ForEach-Object { $_.FullName })
}
function Get-AntigravityMcpPaths { @(Get-AntigravityProfiles | ForEach-Object { Join-Path $_ 'config\mcp_config.json' }) }

function Test-ClaudeAgent { [bool](Get-CommandPath 'claude') }
function Test-CodexAgent { [bool](Get-CommandPath 'codex') }
function Test-AntigravityAgent { @(Get-AntigravityProfiles).Count -gt 0 }

function Test-AgentPresent([string]$Agent) {
    switch ($Agent) {
        'Claude' { return Test-ClaudeAgent }
        'Codex' { return Test-CodexAgent }
        'Antigravity' { return Test-AntigravityAgent }
    }
    return $false
}

# ---------------------------------------------------------------- TOML (read-only, for Codex)

function Get-TomlSection([string]$Text, [string]$Header) {
    # Returns the body of "[Header]" up to the next table header, or $null.
    if (-not $Text) { return $null }
    $m = [regex]::Match($Text, '(?ms)^\[' + [regex]::Escape($Header) + '\][ \t]*\r?\n(.*?)(?=^\[|\z)')
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}

function Get-TomlString([string]$Section, [string]$Key) {
    if (-not $Section) { return $null }
    $m = [regex]::Match($Section, '(?m)^\s*' + [regex]::Escape($Key) + '\s*=\s*["''](.*?)["'']\s*$')
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}

# ---------------------------------------------------------------- T3 + telemetry

function Get-T3SettingsPath { Join-Path (Get-T3Home) 'userdata\settings.json' }

function Test-T3Telemetry { if ((Get-UserEnv 'T3CODE_TELEMETRY_ENABLED') -eq 'false') { 'OK' } else { 'Missing' } }
function Test-UnityMcpTelemetry { if ((Get-UserEnv 'UNITY_MCP_DISABLE_TELEMETRY') -eq '1') { 'OK' } else { 'Missing' } }

function Test-T3AgentFeedback {
    $path = Get-T3SettingsPath
    if (-not (Test-Path -LiteralPath $path)) { return 'Missing' }
    try { $mode = Get-JsonValue (Read-JsonFile $path) @('agentFeedback', 'mode') } catch { return 'Fail' }
    if ($mode -eq 'off') { return 'OK' }
    return 'Missing'
}

function Test-CodeGraphTelemetry {
    if (-not (Get-CommandPath 'codegraph')) { return 'NotApplicable' }
    foreach ($l in (Get-NativeOutput 'codegraph' @('telemetry'))) { if ($l -match 'Telemetry:\s*disabled') { return 'OK' } }
    return 'Missing'
}

function Set-T3AgentFeedback {
    # Writing settings before T3's first launch would create ~/.t3 and make T3 look residual.
    if (-not (Test-Path -LiteralPath (Get-T3Home))) {
        Write-Note 'T3 Code has not run yet - agent feedback is off by default; run this again after first launch.'
        return
    }
    $path = Get-T3SettingsPath
    try {
        $settings = Read-JsonFile $path
        if ((Get-JsonValue $settings @('agentFeedback', 'mode')) -ne 'off') {
            (Get-JsonChild $settings 'agentFeedback')['mode'] = 'off'
            Write-JsonFile $path $settings
        }
        Write-Ok 'T3 agent feedback off'
    } catch {
        Write-Fail "T3 settings not changed: $($_.Exception.Message)"
    }
}

function Set-T3AndTelemetry {
    Write-Step 'Configure T3 and telemetry'
    Set-UserEnv 'T3CODE_TELEMETRY_ENABLED' 'false'
    Write-Ok 'T3 telemetry off (T3CODE_TELEMETRY_ENABLED=false, restart T3 to apply)'

    Set-T3AgentFeedback

    Set-UserEnv 'UNITY_MCP_DISABLE_TELEMETRY' '1'
    Write-Ok 'Unity MCP telemetry off (UNITY_MCP_DISABLE_TELEMETRY=1)'

    if (Get-CommandPath 'codegraph') {
        if ((Invoke-Native 'codegraph' @('telemetry', 'off')) -eq 0) { Write-Ok 'CodeGraph telemetry off' } else { Write-Fail 'codegraph telemetry off failed' }
    } else {
        Write-Note 'CodeGraph not installed; its telemetry is set when it is.'
    }
    Write-Info 'T3 Connect: nothing to change - just do not sign in to T3 Connect.'
}

function Remove-T3AndTelemetry {
    Remove-UserEnv 'T3CODE_TELEMETRY_ENABLED'
    Remove-UserEnv 'UNITY_MCP_DISABLE_TELEMETRY'
    Write-Ok 'Telemetry environment variables removed'
}

# ---------------------------------------------------------------- guidelines

function Get-GuidelineContent {
    $dir = Join-Path $script:RepoRoot 'guidelines'
    $parts = Get-ChildItem -LiteralPath $dir -Filter '*.md' -File | Sort-Object Name | ForEach-Object { ([IO.File]::ReadAllText($_.FullName)).Trim() }
    return ($parts -join "`n`n")
}

function Get-GuidelineTargets {
    return @(
        @{ Agent = 'Claude'; Path = (Join-Path (Get-ClaudeHome) 'CLAUDE.md') },
        @{ Agent = 'Codex'; Path = (Join-Path (Get-CodexHome) 'AGENTS.md') },
        @{ Agent = 'Antigravity'; Path = (Join-Path (Get-GeminiHome) 'GEMINI.md') }
    )
}

function Test-Guideline([string]$Agent) {
    if (-not (Test-AgentPresent $Agent)) { return 'NotApplicable' }
    $t = Get-GuidelineTargets | Where-Object { $_.Agent -eq $Agent }
    return Get-MarkedBlockState $t.Path $script:GuidelineMarker (Get-GuidelineContent)
}

function Set-Guidelines {
    Write-Step 'Guidelines'
    $content = Get-GuidelineContent
    foreach ($t in Get-GuidelineTargets) {
        if (-not (Test-AgentPresent $t.Agent)) { Write-Note "$($t.Agent) not present - skipped"; continue }
        $r = Set-MarkedBlock $t.Path $script:GuidelineMarker $content
        Write-Ok "$($t.Agent): $($t.Path) ($r)"
    }
}

function Remove-Guidelines {
    foreach ($t in Get-GuidelineTargets) {
        if ((Remove-MarkedBlock $t.Path $script:GuidelineMarker) -eq 'updated') { Write-Ok "Guideline block removed from $($t.Path)" }
    }
}

# ---------------------------------------------------------------- UnityMCP

function Get-ClaudeJson { try { return , (Read-JsonFile (Get-ClaudeJsonPath)) } catch { return , (New-JsonObject) } }

function Get-StaleClaudeUnityEntries {
    # Local-scope UnityMCP/unityMCP entries that are not HTTP. Unity rewrites these and, when it does,
    # deletes UnityMCP from every scope - including the user-scope entry this tool adds.
    $result = @()
    $projects = Get-JsonValue (Get-ClaudeJson) @('projects')
    if ($projects -isnot [System.Collections.IDictionary]) { return }
    foreach ($dir in $projects.Keys) {
        $servers = Get-JsonValue $projects[$dir] @('mcpServers')
        if ($servers -isnot [System.Collections.IDictionary]) { continue }
        foreach ($name in @('UnityMCP', 'unityMCP')) {
            if (-not $servers.ContainsKey($name)) { continue }
            $type = Get-JsonValue $servers[$name] @('type')
            if ($type -ne 'http') { $result += [pscustomobject]@{ Project = $dir; Name = $name } }
        }
    }
    return $result
}

function Test-ClaudeUnityMcp {
    if (-not (Test-ClaudeAgent)) { return 'NotApplicable' }
    $entry = Get-JsonValue (Get-ClaudeJson) @('mcpServers', 'UnityMCP')
    if (-not $entry) { return 'Missing' }
    if ((Get-JsonValue $entry @('type')) -ne 'http' -or (Get-JsonValue $entry @('url')) -ne $script:UnityMcpUrl) { return 'Outdated' }
    if (@(Get-StaleClaudeUnityEntries).Count -gt 0) { return 'Outdated' }
    return 'OK'
}

function Set-ClaudeUnityMcp {
    $state = Test-ClaudeUnityMcp
    if ($state -eq 'NotApplicable') { Write-Note 'Claude not present - UnityMCP skipped'; return }
    $user = Get-JsonValue (Get-ClaudeJson) @('mcpServers')
    if ($user -is [System.Collections.IDictionary] -and $user.ContainsKey('unityMCP')) {
        [void](Invoke-Native 'claude' @('mcp', 'remove', '-s', 'user', 'unityMCP'))   # legacy name, avoid duplicates
    }
    $entry = Get-JsonValue $user @('UnityMCP')
    if ($entry -and ((Get-JsonValue $entry @('type')) -ne 'http' -or (Get-JsonValue $entry @('url')) -ne $script:UnityMcpUrl)) {
        [void](Invoke-Native 'claude' @('mcp', 'remove', '-s', 'user', 'UnityMCP'))
        $entry = $null
    }
    if (-not $entry) {
        if ((Invoke-Native 'claude' @('mcp', 'add', '-s', 'user', '-t', 'http', 'UnityMCP', $script:UnityMcpUrl)) -ne 0) { Write-Fail 'Claude: UnityMCP not added'; return }
    }
    foreach ($s in Get-StaleClaudeUnityEntries) {
        $dir = $s.Project -replace '/', '\'
        if (-not (Test-Path -LiteralPath $dir)) { Write-Note "Stale $($s.Name) in missing project $($s.Project) left as is"; continue }
        Push-Location -LiteralPath $dir
        try { [void](Invoke-Native 'claude' @('mcp', 'remove', '-s', 'local', $s.Name)) } finally { Pop-Location }
        Write-Ok "Removed stale stdio $($s.Name) from $($s.Project)"
    }
    Write-Ok "Claude: UnityMCP -> $script:UnityMcpUrl (user scope)"
}

function Remove-ClaudeUnityMcp {
    if (-not (Test-ClaudeAgent)) { return }
    if (Get-JsonValue (Get-ClaudeJson) @('mcpServers', 'UnityMCP')) {
        [void](Invoke-Native 'claude' @('mcp', 'remove', '-s', 'user', 'UnityMCP'))
        Write-Ok 'Claude: UnityMCP removed'
    }
}

function Get-CodexUnityUrl { Get-TomlString (Get-TomlSection (Read-TextFile (Get-CodexConfigPath)) 'mcp_servers.unityMCP') 'url' }

function Test-CodexUnityMcp {
    if (-not (Test-CodexAgent)) { return 'NotApplicable' }
    $url = Get-CodexUnityUrl
    if (-not $url) { return 'Missing' }
    if ($url -ne $script:UnityMcpUrl) { return 'Outdated' }
    return 'OK'
}

function Set-CodexUnityMcp {
    $state = Test-CodexUnityMcp
    if ($state -eq 'NotApplicable') { Write-Note 'Codex not present - unityMCP skipped'; return }
    if ($state -eq 'OK') { Write-Ok "Codex: unityMCP -> $script:UnityMcpUrl"; return }
    Backup-File (Get-CodexConfigPath)
    if ($state -eq 'Outdated' -or (Get-TomlSection (Read-TextFile (Get-CodexConfigPath)) 'mcp_servers.unityMCP')) {
        [void](Invoke-Native 'codex' @('mcp', 'remove', 'unityMCP'))
    }
    if ((Invoke-Native 'codex' @('mcp', 'add', 'unityMCP', '--url', $script:UnityMcpUrl)) -eq 0) { Write-Ok "Codex: unityMCP -> $script:UnityMcpUrl" }
    else { Write-Fail 'Codex: unityMCP not added' }
}

function Remove-CodexUnityMcp {
    if (-not (Test-CodexAgent)) { return }
    if (Get-TomlSection (Read-TextFile (Get-CodexConfigPath)) 'mcp_servers.unityMCP') {
        Backup-File (Get-CodexConfigPath)
        [void](Invoke-Native 'codex' @('mcp', 'remove', 'unityMCP'))
        Write-Ok 'Codex: unityMCP removed'
    }
}

function Test-AntigravityMcpServer([string]$Name, [scriptblock]$IsCurrent) {
    # OK only when every T3 Antigravity profile has the server and $IsCurrent accepts each entry.
    if (-not (Test-AntigravityAgent)) { return 'NotApplicable' }
    $state = 'OK'
    foreach ($path in Get-AntigravityMcpPaths) {
        try { $entry = Get-JsonValue (Read-JsonFile $path) @('mcpServers', $Name) } catch { return 'Fail' }
        if (-not $entry) { return 'Missing' }
        if (-not (& $IsCurrent $entry)) { $state = 'Outdated' }
    }
    return $state
}

function Set-AntigravityMcpServer([string]$Name, $Entry) {
    foreach ($path in Get-AntigravityMcpPaths) {
        try {
            $cfg = Read-JsonFile $path
            $servers = Get-JsonChild $cfg 'mcpServers'
            $servers[$Name] = $Entry
            Write-JsonFile $path $cfg
            Write-Ok "Antigravity: $Name -> $path"
        } catch {
            Write-Fail "Antigravity MCP config not changed: $($_.Exception.Message)"
        }
    }
}

function Remove-AntigravityMcpServer([string]$Name) {
    foreach ($path in Get-AntigravityMcpPaths) {
        if (-not (Test-Path -LiteralPath $path)) { continue }
        try {
            $cfg = Read-JsonFile $path
            $servers = Get-JsonValue $cfg @('mcpServers')
            if ($servers -is [System.Collections.IDictionary] -and $servers.Remove($Name)) {
                Write-JsonFile $path $cfg
                Write-Ok "Antigravity: $Name removed"
            }
        } catch {
            Write-Fail "Antigravity MCP config not changed: $($_.Exception.Message)"
        }
    }
}

function Test-AntigravityUnityMcp {
    return Test-AntigravityMcpServer 'unityMCP' { param($entry) (Get-JsonValue $entry @('serverUrl')) -eq $script:UnityMcpUrl }
}

function Set-AntigravityUnityMcp {
    if (-not (Test-AntigravityAgent)) { Write-Note 'Antigravity not set up yet (open it once in T3) - unityMCP skipped'; return }
    $entry = New-JsonObject
    $entry['serverUrl'] = $script:UnityMcpUrl
    $entry['disabled'] = $false
    Set-AntigravityMcpServer 'unityMCP' $entry
}

function Remove-AntigravityUnityMcp { Remove-AntigravityMcpServer 'unityMCP' }

# ---------------------------------------------------------------- CodeGraph wiring

function Test-CodeGraphWiring([string]$Agent) {
    if (-not (Get-CommandPath 'codegraph')) { return 'NotApplicable' }
    if (-not (Test-AgentPresent $Agent)) { return 'NotApplicable' }
    switch ($Agent) {
        'Claude' { $ok = [bool](Get-JsonValue (Get-ClaudeJson) @('mcpServers', 'codegraph')) }
        'Codex' { $ok = [bool](Get-TomlSection (Read-TextFile (Get-CodexConfigPath)) 'mcp_servers.codegraph') }
        'Antigravity' { return Test-AntigravityMcpServer 'codegraph' { $true } }
    }
    if ($ok) { return 'OK' }
    return 'Missing'
}

function Set-CodeGraphWiring {
    Write-Step 'CodeGraph agent wiring'
    if (-not (Get-CommandPath 'codegraph')) { Write-Note 'CodeGraph not installed - skipped'; return }
    $targets = @()
    if (Test-ClaudeAgent) { $targets += 'claude' }
    if (Test-CodexAgent) { $targets += 'codex' }
    if ($targets.Count -eq 0 -and -not (Test-AntigravityAgent)) { Write-Note 'No agent present - skipped'; return }
    if ($targets.Count -gt 0) {
        Backup-File (Join-Path (Get-ClaudeHome) 'CLAUDE.md')
        Backup-File (Join-Path (Get-CodexHome) 'AGENTS.md')
        Backup-File (Get-CodexConfigPath)
        if ((Invoke-Native 'codegraph' @('install', '--yes', "--target=$($targets -join ',')")) -eq 0) { Write-Ok "CodeGraph wired into: $($targets -join ', ')" }
        else { Write-Fail 'codegraph install failed' }
    }
    # codegraph's own antigravity target writes ~/.gemini, which T3's Antigravity profile does not read.
    if (Test-AntigravityAgent) {
        $entry = New-JsonObject
        $entry['command'] = 'codegraph'
        $entry['args'] = @('serve', '--mcp')
        Set-AntigravityMcpServer 'codegraph' $entry
    }
}

function Remove-CodeGraphWiring {
    Remove-AntigravityMcpServer 'codegraph'
    if (-not (Get-CommandPath 'codegraph')) { return }
    if ((Invoke-Native 'codegraph' @('uninstall', '--keep-cli', '--yes')) -eq 0) { Write-Ok 'CodeGraph removed from agents (CLI kept)' }
    else { Write-Fail 'codegraph uninstall --keep-cli failed' }
}

# ---------------------------------------------------------------- Unity agent plugin

function Test-ClaudeUnityPlugin {
    if (-not (Test-ClaudeAgent)) { return 'NotApplicable' }
    try { $p = Get-JsonValue (Read-JsonFile (Join-Path (Get-ClaudeHome) 'plugins\installed_plugins.json')) @('plugins', $script:UnityPluginId) } catch { $p = $null }
    if ($p) { return 'OK' }
    return 'Missing'
}

function Set-ClaudeUnityPlugin {
    if (-not (Test-ClaudeAgent)) { Write-Note 'Claude not present - Unity plugin skipped'; return }
    try { $known = Get-JsonValue (Read-JsonFile (Join-Path (Get-ClaudeHome) 'plugins\known_marketplaces.json')) @($script:UnityMarketplace) } catch { $known = $null }
    if ($known) { [void](Invoke-Native 'claude' @('plugin', 'marketplace', 'update', $script:UnityMarketplace)) }
    else { [void](Invoke-Native 'claude' @('plugin', 'marketplace', 'add', $script:UnityMarketplaceUrl)) }
    if ((Test-ClaudeUnityPlugin) -eq 'OK') { $code = Invoke-Native 'claude' @('plugin', 'update', $script:UnityPluginId) }
    else { $code = Invoke-Native 'claude' @('plugin', 'install', $script:UnityPluginId) }
    if ($code -eq 0 -and (Test-ClaudeUnityPlugin) -eq 'OK') { Write-Ok "Claude: $script:UnityPluginId" } else { Write-Fail "Claude: $script:UnityPluginId failed" }
}

function Remove-ClaudeUnityPlugin {
    if ((Test-ClaudeUnityPlugin) -ne 'OK') { return }
    [void](Invoke-Native 'claude' @('plugin', 'uninstall', $script:UnityPluginId))
    [void](Invoke-Native 'claude' @('plugin', 'marketplace', 'remove', $script:UnityMarketplace))
    Write-Ok 'Claude: Unity plugin removed'
}

function Test-CodexUnityPlugin {
    if (-not (Test-CodexAgent)) { return 'NotApplicable' }
    if (Get-TomlSection (Read-TextFile (Get-CodexConfigPath)) "plugins.`"$script:UnityPluginId`"") { return 'OK' }
    return 'Missing'
}

function Set-CodexUnityPlugin {
    if (-not (Test-CodexAgent)) { Write-Note 'Codex not present - Unity plugin skipped'; return }
    Backup-File (Get-CodexConfigPath)
    if (Get-TomlSection (Read-TextFile (Get-CodexConfigPath)) "marketplaces.$script:UnityMarketplace") {
        [void](Invoke-Native 'codex' @('plugin', 'marketplace', 'upgrade', $script:UnityMarketplace))
    } else {
        [void](Invoke-Native 'codex' @('plugin', 'marketplace', 'add', $script:UnityMarketplaceUrl))
    }
    if ((Test-CodexUnityPlugin) -ne 'OK') { [void](Invoke-Native 'codex' @('plugin', 'add', $script:UnityPluginId)) }
    if ((Test-CodexUnityPlugin) -eq 'OK') { Write-Ok "Codex: $script:UnityPluginId" } else { Write-Fail "Codex: $script:UnityPluginId failed" }
}

function Remove-CodexUnityPlugin {
    if ((Test-CodexUnityPlugin) -ne 'OK') { return }
    Backup-File (Get-CodexConfigPath)
    [void](Invoke-Native 'codex' @('plugin', 'remove', $script:UnityPluginId))
    [void](Invoke-Native 'codex' @('plugin', 'marketplace', 'remove', $script:UnityMarketplace))
    Write-Ok 'Codex: Unity plugin removed'
}

# ---------------------------------------------------------------- skills

function Get-SkillRoots {
    return @(
        @{ Agent = 'Claude'; Path = (Join-Path (Get-ClaudeHome) 'skills') },
        @{ Agent = 'Codex'; Path = (Join-Path (Get-CodexHome) 'skills') },
        @{ Agent = 'Antigravity'; Path = (Join-Path (Get-AntigravityConfigDir) 'skills') }
    )
}

function Test-UnityMcpSkill([string]$Agent) {
    if (-not (Test-AgentPresent $Agent)) { return 'NotApplicable' }
    $root = (Get-SkillRoots | Where-Object { $_.Agent -eq $Agent }).Path
    if (Test-Path -LiteralPath (Join-Path $root 'unity-mcp-skill\SKILL.md')) { return 'OK' }
    return 'Missing'
}

function Test-AntigravityUnitySkills {
    if (-not (Test-AntigravityAgent)) { return 'NotApplicable' }
    $marked = Get-MarkedDirs (Join-Path (Get-AntigravityConfigDir) 'skills') | Where-Object { $_.Name -ne 'unity-mcp-skill' }
    if (@($marked).Count -gt 0) { return 'OK' }
    return 'Missing'
}

function Set-Skills {
    Write-Step 'Skills'
    $roots = @(Get-SkillRoots | Where-Object { Test-AgentPresent $_.Agent })
    if ($roots.Count -eq 0) { Write-Note 'No agent present - skipped'; return }

    try {
        $src = Save-GitHubFolder 'CoplayDev/unity-mcp' 'main' '.claude/skills/unity-mcp-skill'
        foreach ($r in $roots) {
            Copy-MarkedDir $src (Join-Path $r.Path 'unity-mcp-skill')
            Write-Ok "$($r.Agent): unity-mcp-skill"
        }
    } catch {
        Write-Fail "unity-mcp-skill: $($_.Exception.Message)"
    }

    if (-not (Test-AntigravityAgent)) { Write-Note 'Antigravity not set up yet - Unity skills skipped'; return }
    try {
        $repo = Save-GitHubZip 'Unity-Technologies/skills' 'main'
        $dest = Join-Path (Get-AntigravityConfigDir) 'skills'
        $names = @()
        foreach ($d in Get-ChildItem -LiteralPath (Join-Path $repo 'skills') -Directory) {
            if (-not (Test-Path -LiteralPath (Join-Path $d.FullName 'SKILL.md'))) { continue }
            Copy-MarkedDir $d.FullName (Join-Path $dest $d.Name)
            $names += $d.Name
        }
        # Drop skills this tool installed earlier that Unity has since removed.
        foreach ($old in Get-MarkedDirs $dest) {
            if ($old.Name -ne 'unity-mcp-skill' -and $names -notcontains $old.Name) { Remove-PathSafe $old.FullName }
        }
        Write-Ok "Antigravity: $($names.Count) Unity skills"
    } catch {
        Write-Fail "Unity skills: $($_.Exception.Message)"
    }
}

function Remove-Skills {
    foreach ($r in Get-SkillRoots) {
        $dirs = @(Get-MarkedDirs $r.Path)
        foreach ($d in $dirs) { Remove-PathSafe $d.FullName }
        if ($dirs.Count -gt 0) { Write-Ok "$($r.Agent): removed $($dirs.Count) skill folder(s)" }
    }
}

# ---------------------------------------------------------------- entry points

function Invoke-Sync {
    Set-Guidelines
    Set-CodeGraphWiring
    Write-Step 'UnityMCP'
    Set-ClaudeUnityMcp
    Set-CodexUnityMcp
    Set-AntigravityUnityMcp
    Write-Step 'Unity agent plugin'
    Set-ClaudeUnityPlugin
    Set-CodexUnityPlugin
    Set-Skills
}

function Remove-AllConfig {
    Write-Step 'Remove configuration'
    Remove-Guidelines
    Remove-ClaudeUnityMcp
    Remove-CodexUnityMcp
    Remove-AntigravityUnityMcp
    Remove-ClaudeUnityPlugin
    Remove-CodexUnityPlugin
    Remove-Skills
    Remove-T3AndTelemetry
    Remove-CodeGraphWiring
}

function Get-ConfigChecks {
    # Rows for the status screen: @{ Group; Name; Claude; Codex; Antigravity } with Test states.
    return @(
        [pscustomobject]@{ Name = 'Guidelines'; Claude = (Test-Guideline 'Claude'); Codex = (Test-Guideline 'Codex'); Antigravity = (Test-Guideline 'Antigravity') },
        [pscustomobject]@{ Name = 'CodeGraph MCP'; Claude = (Test-CodeGraphWiring 'Claude'); Codex = (Test-CodeGraphWiring 'Codex'); Antigravity = (Test-CodeGraphWiring 'Antigravity') },
        [pscustomobject]@{ Name = 'UnityMCP'; Claude = (Test-ClaudeUnityMcp); Codex = (Test-CodexUnityMcp); Antigravity = (Test-AntigravityUnityMcp) },
        [pscustomobject]@{ Name = 'Unity plugin/skills'; Claude = (Test-ClaudeUnityPlugin); Codex = (Test-CodexUnityPlugin); Antigravity = (Test-AntigravityUnitySkills) },
        [pscustomobject]@{ Name = 'unity-mcp-skill'; Claude = (Test-UnityMcpSkill 'Claude'); Codex = (Test-UnityMcpSkill 'Codex'); Antigravity = (Test-UnityMcpSkill 'Antigravity') }
    )
}

function Get-PrivacyChecks {
    return @(
        [pscustomobject]@{ Name = 'T3 telemetry off'; State = (Test-T3Telemetry) },
        [pscustomobject]@{ Name = 'T3 agent feedback off'; State = (Test-T3AgentFeedback) },
        [pscustomobject]@{ Name = 'CodeGraph telemetry off'; State = (Test-CodeGraphTelemetry) },
        [pscustomobject]@{ Name = 'Unity MCP telemetry off'; State = (Test-UnityMcpTelemetry) }
    )
}
