# Installable components, in install order. Keep this file ASCII-only.
#
# Each component is a hashtable:
#   Id, Name     identifiers
#   Test         -> New-Status (OK | Missing | Residual)
#   Migrate      optional -> $true when an installed copy must be reinstalled the current way
#   Latest       -> newest version string, or $null when only the tool itself knows
#   Install      -> $true / $false
#   Update       -> $true / $false
#   Uninstall    -> $true / $false
#   DataPaths    user data removed by "Uninstall + delete data" and by "clean" on residuals
#   Processes    process names (wildcards allowed) that should not run during update/uninstall

function Test-CliComponent([string]$Command, [string[]]$ResidualPaths) {
    $exe = Get-CommandPath $Command
    if ($exe) { return New-Status 'OK' (Get-ToolVersion $exe) $exe }
    foreach ($p in $ResidualPaths) { if (Test-Path -LiteralPath $p) { return New-Status 'Residual' '' $p } }
    return New-Status 'Missing'
}

function Update-ViaWinget([string]$Id, [string]$Name) {
    $r = Update-WingetPackage $Id
    if ($r -eq 'notfound') { Write-Note "$Name was not installed with winget; update it the way it was installed." }
    return ($r -ne 'fail')
}

function Uninstall-ViaWinget([string]$Id, [string]$Name) {
    $r = Uninstall-WingetPackage $Id
    if ($r -eq 'notfound') { Write-Note "$Name was not installed with winget; uninstall it from Windows Settings > Apps." }
    return ($r -eq 'ok')
}

# ---------------------------------------------------------------- Codex CLI helpers
# Official installer (irm https://chatgpt.com/codex/install.ps1 | iex): releases in
# <CODEX_HOME>\packages\standalone with a `current` junction, and a `bin` junction in
# %LOCALAPPDATA%\Programs\OpenAI\Codex that it puts on the user PATH. Re-running it updates.
# Older versions of this tool installed Codex with winget (portable package, plus a codex.exe hard link
# when winget could not create its alias); that copy is removed once the official one is in place.

$script:CodexInstallerUrl = 'https://chatgpt.com/codex/install.ps1'

function Get-CodexBinDir { Join-Path $env:LOCALAPPDATA 'Programs\OpenAI\Codex\bin' }

function Get-CodexLatestVersion {
    $r = Invoke-RestMethod -UseBasicParsing -Uri 'https://releases.openai.com/codex/channels/latest' -TimeoutSec 30
    if ([string]$r.tag_name -match '(\d+\.\d+\.\d+\S*)$') { return $Matches[1] }
    return $null
}

function Get-CodexWingetDir {
    $root = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    $dir = Get-ChildItem -LiteralPath $root -Directory -Filter 'OpenAI.Codex_*' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($dir) { return $dir.FullName }
    return $null
}

function Remove-CodexWinget {
    # Returns $true when no winget copy is left.
    $dir = Get-CodexWingetDir
    if (-not $dir) { return $true }
    if (-not (Test-Winget)) { Write-Fail "winget is not available to remove the old Codex at $dir"; return $false }
    Remove-PathSafe (Join-Path $dir 'codex.exe')   # hard link from older versions of this tool
    if ((Uninstall-WingetPackage 'OpenAI.Codex') -eq 'fail') { Write-Fail "winget could not remove the old Codex at $dir"; return $false }
    # winget normally removes these too; clean up whatever it left (e.g. when it no longer knows the package).
    $links = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links'
    foreach ($l in @(Get-ChildItem -LiteralPath $links -Filter 'codex*.exe' -ErrorAction SilentlyContinue)) {
        if ($l.LinkType -eq 'SymbolicLink' -and ([string]$l.Target).StartsWith($dir, [StringComparison]::OrdinalIgnoreCase)) { Remove-Item -LiteralPath $l.FullName -Force }
    }
    Remove-PathSafe $dir
    Remove-UserPathEntry $dir
    Update-SessionPath
    Write-Ok 'Removed the winget copy of Codex'
    return $true
}

function Install-Codex {
    # Official installer first, so a failed download leaves the winget copy working.
    if (-not (Invoke-RemoteInstaller $script:CodexInstallerUrl)) { return $false }
    return (Remove-CodexWinget)
}

function Remove-Junction([string]$Path) {
    # Remove-Item -Recurse in PowerShell 5.1 follows junctions into their target: delete the link only.
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $item) { return }
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { [IO.Directory]::Delete($Path) } else { Remove-PathSafe $Path }
}

function Uninstall-Codex {
    $ok = Remove-CodexWinget
    $bin = Get-CodexBinDir
    $root = Join-Path (Get-CodexHome) 'packages\standalone'
    Remove-Junction $bin
    Remove-Junction (Join-Path $root 'current')
    Remove-PathSafe $root
    Remove-UserPathEntry $bin
    Update-SessionPath
    $exe = Get-CommandPath 'codex'
    if ($exe) { Write-Note "Codex CLI at $exe was not installed by the official installer; remove it manually."; return $false }
    return $ok
}

# ---------------------------------------------------------------- T3 Code helpers

function Get-T3InstallEntry {
    $roots = @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($r in $roots) {
        $e = Get-ItemProperty -Path $r -ErrorAction SilentlyContinue |
            Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -like 'T3 Code*' } |
            Select-Object -First 1
        if ($e) { return $e }
    }
    return $null
}

function Get-T3Exe($Entry) {
    $dirs = @()
    if ($Entry.PSObject.Properties['InstallLocation'] -and $Entry.InstallLocation) { $dirs += $Entry.InstallLocation.Trim('"') }
    $dirs += (Join-Path $env:LOCALAPPDATA 'Programs\t3code')
    foreach ($d in $dirs) {
        $exe = Get-ChildItem -LiteralPath $d -Filter 'T3 Code*.exe' -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($exe) { return $exe.FullName }
    }
    return $null
}

function Get-T3Home {
    if ($env:T3CODE_HOME) { return $env:T3CODE_HOME }
    return (Join-Path $script:UserHome '.t3')
}

# ---------------------------------------------------------------- components

$script:Components = @(
    @{
        Id = 'git'; Name = 'Git'
        Test = { Test-CliComponent 'git' @() }
        Latest = { Get-WingetLatestVersion 'Git.Git' }
        Install = { Install-WingetPackage 'Git.Git' }
        Update = { Update-ViaWinget 'Git.Git' 'Git' }
        Uninstall = { Uninstall-ViaWinget 'Git.Git' 'Git' }
        DataPaths = @()
        Processes = @()
    },
    @{
        Id = 'uv'; Name = 'uv'
        Test = { Test-CliComponent 'uv' @() }
        Latest = { Get-WingetLatestVersion 'astral-sh.uv' }
        Install = { Install-WingetPackage 'astral-sh.uv' }
        Update = {
            $r = Update-WingetPackage 'astral-sh.uv'
            if ($r -eq 'notfound') { return ((Invoke-Native 'uv' @('self', 'update')) -eq 0) }   # standalone install
            return ($r -eq 'ok')
        }
        Uninstall = {
            $r = Uninstall-WingetPackage 'astral-sh.uv'
            if ($r -ne 'notfound') { return ($r -eq 'ok') }
            # Standalone install: remove the binaries next to uv.exe.
            $exe = Get-CommandPath 'uv'
            if (-not $exe) { return $true }
            $dir = Split-Path -Parent $exe
            foreach ($f in @('uv.exe', 'uvx.exe', 'uvw.exe')) { Remove-PathSafe (Join-Path $dir $f) }
            return $true
        }
        DataPaths = @((Join-Path $env:LOCALAPPDATA 'uv'), (Join-Path $env:APPDATA 'uv'))
        # MCP servers run through uvx (Unity MCP over stdio): Windows cannot replace uv/uvx.exe while they run.
        Processes = @('uv', 'uvx', 'uvw')
    },
    @{
        Id = 'claude'; Name = 'Claude Code'
        Test = { Test-CliComponent 'claude' @((Join-Path $script:UserHome '.claude')) }
        Latest = { $null }   # `claude update` decides
        Install = { Invoke-RemoteInstaller 'https://claude.ai/install.ps1' }
        Update = { (Invoke-Native 'claude' @('update')) -eq 0 }
        Uninstall = {
            # Native installer layout: ~/.local/bin/claude.exe + ~/.local/share/claude.
            $exe = Get-CommandPath 'claude'
            $native = Join-Path $script:UserHome '.local\bin\claude.exe'
            if ($exe -and $exe -ne $native) { Write-Note "Claude Code at $exe was not installed by the native installer; remove it manually."; return $false }
            Remove-PathSafe $native
            Remove-PathSafe (Join-Path $script:UserHome '.local\share\claude')
            return $true
        }
        DataPaths = @((Join-Path $script:UserHome '.claude'), (Join-Path $script:UserHome '.claude.json'))
        Processes = @('claude')
    },
    @{
        Id = 'codex'; Name = 'Codex CLI'
        Test = { Test-CliComponent 'codex' @((Join-Path $script:UserHome '.codex')) }
        Migrate = { [bool](Get-CodexWingetDir) }
        Latest = { Get-CodexLatestVersion }
        Install = { Install-Codex }
        Update = { Install-Codex }
        Uninstall = { Uninstall-Codex }
        DataPaths = @((Join-Path $script:UserHome '.codex'))
        Processes = @('codex')
    },
    @{
        Id = 'codegraph'; Name = 'CodeGraph'
        Test = { Test-CliComponent 'codegraph' @((Join-Path $script:UserHome '.codegraph')) }
        Latest = {
            foreach ($l in (Get-NativeOutput 'codegraph' @('upgrade', '--check'))) { if ($l -match 'latest v?(\d+\.\d+\.\d+)') { return $Matches[1] } }
            return $null
        }
        Install = { Invoke-RemoteInstaller 'https://raw.githubusercontent.com/colbymchenry/codegraph/main/install.ps1' }
        Update = { (Invoke-Native 'codegraph' @('upgrade')) -eq 0 }
        Uninstall = { $ok = ((Invoke-Native 'codegraph' @('uninstall', '--yes')) -eq 0); Update-SessionPath; return $ok }
        DataPaths = @((Join-Path $script:UserHome '.codegraph'), (Join-Path $env:LOCALAPPDATA 'codegraph'))
        Processes = @()
    },
    @{
        Id = 't3'; Name = 'T3 Code'
        Test = {
            $entry = Get-T3InstallEntry
            $exe = $null
            if ($entry) { $exe = Get-T3Exe $entry }
            if ($exe) {
                $ver = ''
                if ($entry.PSObject.Properties['DisplayVersion']) { $ver = $entry.DisplayVersion }
                return New-Status 'OK' $ver $exe
            }
            $t3home = Get-T3Home
            if (Test-Path -LiteralPath $t3home) { return New-Status 'Residual' '' $t3home }
            return New-Status 'Missing'
        }
        Latest = { Get-WingetLatestVersion 'T3Tools.T3Code' }
        Install = { Install-WingetPackage 'T3Tools.T3Code' }
        Update = { Update-ViaWinget 'T3Tools.T3Code' 'T3 Code' }
        Uninstall = { Uninstall-ViaWinget 'T3Tools.T3Code' 'T3 Code' }
        DataPaths = @((Get-T3Home), (Join-Path $env:APPDATA 't3code-v2'))
        Processes = @('T3 Code*')
    }
)

function Get-Component([string]$Id) { return ($script:Components | Where-Object { $_.Id -eq $Id } | Select-Object -First 1) }

function Get-AllStatus {
    # Returns @{ <id> = status } for every component (no network calls).
    $result = @{}
    foreach ($c in $script:Components) {
        try { $result[$c.Id] = & $c.Test } catch { $result[$c.Id] = New-Status 'Fail' '' $_.Exception.Message }
    }
    return $result
}
