# Installable components, in install order. Keep this file ASCII-only.
#
# Each component is a hashtable:
#   Id, Name     identifiers
#   Test         -> New-Status (OK | Missing | Residual)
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
# winget installs Codex as a portable package. Its `codex` alias is a symlink in WinGet\Links, which needs
# Developer Mode or admin rights; without them winget only puts the package folder on PATH, and that folder
# has no codex.exe (the binary is codex-<target>.exe). A hard link needs no special rights and sits next to
# codex-resources, so Codex still finds its files. winget can replace the folder on update: relink then.

function Get-CodexPackageDir {
    $root = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    $dir = Get-ChildItem -LiteralPath $root -Directory -Filter 'OpenAI.Codex_*' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($dir) { return $dir.FullName }
    return $null
}

function Repair-CodexCommand {
    # Returns $true when `codex` resolves afterwards.
    $dir = Get-CodexPackageDir
    $found = Get-CommandPath 'codex'
    if (-not $dir) { return [bool]$found }
    $link = Join-Path $dir 'codex.exe'
    if ($found -and $found -ne $link) { return $true }   # the winget alias works
    $entry = 'codex-x86_64-pc-windows-msvc.exe'
    try {
        $e = Get-JsonValue (Read-JsonFile (Join-Path $dir 'codex-package.json')) @('entrypoint')
        if ($e) { $entry = [string]$e }
    } catch { }
    $target = Join-Path $dir $entry
    if (-not (Test-Path -LiteralPath $target)) { Write-Fail "Codex entry point not found: $target"; return $false }
    Remove-PathSafe $link
    New-Item -ItemType HardLink -Path $link -Value $target | Out-Null
    Update-SessionPath
    Write-Ok "Linked codex.exe -> $entry (winget could not create the codex alias)"
    return [bool](Get-CommandPath 'codex')
}

function Remove-CodexLink {
    $dir = Get-CodexPackageDir
    if ($dir) { Remove-PathSafe (Join-Path $dir 'codex.exe') }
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
        Latest = { Get-WingetLatestVersion 'OpenAI.Codex' }
        Install = { (Install-WingetPackage 'OpenAI.Codex') -and (Repair-CodexCommand) }
        Update = { (Update-ViaWinget 'OpenAI.Codex' 'Codex CLI') -and (Repair-CodexCommand) }
        Uninstall = { Remove-CodexLink; Uninstall-ViaWinget 'OpenAI.Codex' 'Codex CLI' }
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
