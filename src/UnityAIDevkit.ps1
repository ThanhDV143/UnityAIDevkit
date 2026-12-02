#Requires -Version 5.1
# UnityAIDevkit - interactive installer for AI coding tools used with Unity.
# Entry point: shows the menu. Keep this file ASCII-only.

$ErrorActionPreference = 'Stop'
$script:Version = '0.1.0'
$script:RepoRoot = Split-Path -Parent $PSScriptRoot

. (Join-Path $PSScriptRoot 'lib\Core.ps1')
. (Join-Path $PSScriptRoot 'lib\Files.ps1')
. (Join-Path $PSScriptRoot 'lib\Ui.ps1')
. (Join-Path $PSScriptRoot 'Components.ps1')
. (Join-Path $PSScriptRoot 'Config.ps1')

# ---------------------------------------------------------------- screens

function Show-Header($Statuses) {
    Clear-Host
    Write-Rule
    Write-Host ''
    Write-Host "   UnityAIDevkit v$script:Version" -ForegroundColor White
    Write-Host ''
    $list = $script:Components
    for ($i = 0; $i -lt $list.Count; $i += 2) {
        Write-StatusCell $list[$i].Name $Statuses[$list[$i].Id]
        if ($i + 1 -lt $list.Count) { Write-StatusCell $list[$i + 1].Name $Statuses[$list[$i + 1].Id] }
        Write-Host ''
    }
    Write-Rule
}

function Show-MainMenu($Statuses) {
    Show-Header $Statuses
    Write-Host ''
    Write-Host '   [1] Install / Update all (recommended)'
    Write-Host '   [2] Install / Update components...'
    Write-Host '   [3] Configure T3 and telemetry'
    Write-Host '   [4] Sync guidelines, MCP, skills'
    Write-ShortRule
    Write-Host ''
    Write-Host '   [5] Check status (details)'
    Write-Host '   [6] Uninstall...'
    Write-Host '   [0] Exit'
    Write-Rule
    Write-Host ''
    Write-Host '   Choose a menu option [1,2,3,4,5,6,0] : ' -NoNewline -ForegroundColor Green
}

function Start-Screen([string]$Title) {
    Clear-Host
    Write-Rule
    Write-Host ''
    Write-Host "   $Title" -ForegroundColor White
    Write-Rule
    Write-Host ''
}

function Show-Reminders {
    Write-Host ''
    Write-Host '   Next steps' -ForegroundColor White
    Write-Info '1. Open T3 Code > Settings > Providers: sign in to Claude and Codex; enable Antigravity,'
    Write-Info '   install its managed runtime and sign in with Google.'
    Write-Info '2. Do not sign in to T3 Connect.'
    Write-Info '3. Restart T3 Code so it picks up the telemetry setting.'
    Write-Info '4. After Antigravity has run once in T3, run [4] Sync again to configure it.'
    Write-Info '5. In each Unity project: add com.coplaydev.unity-mcp, choose HTTP transport,'
    Write-Info '   and do not press Configure for Claude Code in the MCP for Unity window.'
    Write-Info '6. Run "codegraph init" in projects you want indexed.'
}

# ---------------------------------------------------------------- install / update

function Get-InstallPlan([string[]]$Ids) {
    Write-Step 'Checking installed and latest versions...'
    $plan = @()
    foreach ($c in ($script:Components | Where-Object { $Ids -contains $_.Id })) {
        try { $st = & $c.Test } catch { $st = New-Status 'Fail' '' $_.Exception.Message }
        $latest = $null
        try { $latest = & $c.Latest } catch { }
        switch ($st.State) {
            'Missing' { $action = 'install' }
            'Residual' { $action = 'residual' }
            'OK' {
                if ($c.Migrate -and (& $c.Migrate)) { $action = 'migrate' }
                elseif (-not $latest) { $action = 'update' }
                elseif (Test-NewerVersion $latest $st.Version) { $action = 'update' }
                else { $action = 'none' }
            }
            default { $action = 'none' }
        }
        $plan += [pscustomobject]@{ Component = $c; Status = $st; Latest = $latest; Action = $action }
    }
    return $plan
}

function Write-Plan($Plan) {
    Write-Host ''
    Write-Host ('   ' + 'Component'.PadRight(14) + 'Installed'.PadRight(14) + 'Latest'.PadRight(12) + 'Action') -ForegroundColor White
    foreach ($p in $Plan) {
        $installed = if ($p.Status.State -eq 'OK') { $p.Status.Version } elseif ($p.Status.State -eq 'Residual') { 'residual' } else { '--' }
        $latest = if ($p.Latest) { $p.Latest } else { '?' }
        switch ($p.Action) {
            'install' { $text = 'install'; $color = 'Cyan' }
            'update' { if ($p.Latest) { $text = 'update' } else { $text = 'update (tool checks)' }; $color = 'Cyan' }
            'migrate' { $text = 'reinstall (official installer)'; $color = 'Cyan' }
            'clean' { $text = 'delete data, then install'; $color = 'Yellow' }
            'keep' { $text = 'install, keep config'; $color = 'Cyan' }
            'skip' { $text = 'skip'; $color = 'DarkGray' }
            'residual' { $text = '? (residual)'; $color = 'Yellow' }
            default { $text = 'up to date'; $color = 'DarkGray' }
        }
        Write-Host ('   ' + $p.Component.Name.PadRight(14) + ([string]$installed).PadRight(14) + ([string]$latest).PadRight(12)) -NoNewline
        Write-Host $text -ForegroundColor $color
    }
}

function Resolve-Residuals($Plan) {
    foreach ($p in ($Plan | Where-Object { $_.Action -eq 'residual' })) {
        Write-Host ''
        Write-Note "$($p.Component.Name): found data but no program ($($p.Status.Path))."
        foreach ($d in $p.Component.DataPaths) { if (Test-Path -LiteralPath $d) { Write-Info "   $d ($(Format-Size (Get-PathSize $d)))" } }
        Write-Info '[K] install and keep this data   [C] delete this data, then install   [S] skip'
        switch (Read-Choice 'Choose' @('K', 'C', 'S')) {
            'K' { $p.Action = 'keep' }
            'C' { $p.Action = 'clean' }
            'S' { $p.Action = 'skip' }
        }
    }
}

function Get-ParentProcessName([int]$Id) {
    # Name of the program that started process $Id, e.g. claude.exe for an MCP server; '' when unknown.
    try {
        $p = Get-CimInstance Win32_Process -Filter "ProcessId=$Id" -ErrorAction Stop
        $parent = Get-CimInstance Win32_Process -Filter "ProcessId=$($p.ParentProcessId)" -ErrorAction Stop
        # The path tells apart programs with the same name (Claude Desktop and Claude Code are both claude.exe).
        if ($parent -and $parent.ExecutablePath) { return "$($parent.Name) (pid $($parent.ProcessId)) - $($parent.ExecutablePath)" }
        if ($parent) { return "$($parent.Name) (pid $($parent.ProcessId))" }
    } catch { }
    return ''
}

function Get-RunningProcessLines($Component) {
    # One line per running process of the component, naming the program that started it.
    foreach ($name in $Component.Processes) {
        foreach ($p in @(Get-Process -Name $name -ErrorAction SilentlyContinue)) {
            $line = "$($Component.Name): $($p.ProcessName) (pid $($p.Id))"
            $parent = Get-ParentProcessName $p.Id
            if ($parent) { $line += ", started by $parent" }
            $line
        }
    }
}

function Write-RunningNote([string[]]$Lines) {
    Write-Host ''
    Write-Note 'These programs are running. Windows cannot replace a program while it runs, so updating or'
    Write-Note 'removing it now will likely fail, and open sessions may break. Close the program that started'
    Write-Note 'them first (an MCP server under uvx closes with the app that launched it).'
    $Lines | ForEach-Object { Write-Info "   $_" }
}

function Confirm-NoRunningProcess($Components) {
    $running = @(foreach ($c in $Components) { Get-RunningProcessLines $c })
    if ($running.Count -eq 0) { return $true }
    Write-RunningNote $running
    return (Read-YesNo 'Continue anyway?')
}

function Invoke-ComponentAction($Component, [string]$Action) {
    Write-Step "$($Component.Name): $Action"
    try {
        if ($Action -eq 'clean') {
            foreach ($d in $Component.DataPaths) { Remove-PathSafe $d }
            Write-Ok 'Old data deleted'
        }
        switch ($Action) {
            'update' { $ok = & $Component.Update }
            'uninstall' { $ok = & $Component.Uninstall }
            default { $ok = & $Component.Install }
        }
    } catch {
        Write-Fail $_.Exception.Message
        return $false
    }
    if ($ok) { Write-Ok $Component.Name } else { Write-Fail "$($Component.Name) $Action failed (see output above)" }
    return [bool]$ok
}

function Invoke-InstallUpdate([string[]]$Ids) {
    Start-Screen 'Install / Update'
    $plan = @(Get-InstallPlan $Ids)
    Write-Plan $plan
    $hadResidual = @($plan | Where-Object { $_.Action -eq 'residual' }).Count -gt 0
    Resolve-Residuals $plan
    if ($hadResidual) { Write-Plan $plan }
    $todo = @($plan | Where-Object { @('install', 'update', 'migrate', 'keep', 'clean') -contains $_.Action })

    if ($todo.Count -gt 0) {
        $wingetIds = @('git', 'uv', 't3')
        if (-not (Test-Winget) -and @($todo | Where-Object { $wingetIds -contains $_.Component.Id }).Count -gt 0) {
            Write-Fail 'winget is not available. Update "App Installer" from the Microsoft Store, then run this again.'
            return
        }
        if (-not (Read-YesNo 'Apply this plan, then configure T3 and sync agents?')) { return }
        $busy = @($todo | Where-Object { $_.Action -ne 'install' -and @(Get-RunningProcessLines $_.Component).Count -gt 0 })
        if ($busy.Count -gt 0) {
            Write-RunningNote @($busy | ForEach-Object { Get-RunningProcessLines $_.Component })
            if (-not (Read-YesNo 'Update them anyway? (N skips only these)')) {
                foreach ($p in $busy) { $p.Action = 'skip'; Write-Note "$($p.Component.Name) skipped: close the programs above, then run Install / Update again." }
            }
        }
        foreach ($p in ($todo | Where-Object { $_.Action -ne 'skip' })) { [void](Invoke-ComponentAction $p.Component $p.Action) }
    } else {
        Write-Host ''
        Write-Ok 'All selected components are up to date.'
        if (-not (Read-YesNo 'Configure T3 and sync agents now?')) { return }
    }

    Write-Host ''
    Set-T3AndTelemetry
    Write-Host ''
    Invoke-Sync
    Show-Reminders
}

function Select-Components {
    $st = Get-AllStatus
    $items = foreach ($c in $script:Components) {
        @{ Key = $c.Id; Label = ($c.Name.PadRight(14) + (Get-StateLabel $st[$c.Id].State) + ' ' + $st[$c.Id].Version); Selected = ($st[$c.Id].State -ne 'OK') }
    }
    return (Select-Items 'Install / Update components' @($items) 'Missing and residual components are pre-selected.')
}

# ---------------------------------------------------------------- status

function Show-Status {
    Start-Screen 'Status'
    $st = Get-AllStatus
    Write-Host ('   ' + 'Component'.PadRight(14) + 'State'.PadRight(9) + 'Version'.PadRight(12) + 'Path') -ForegroundColor White
    foreach ($c in $script:Components) {
        $s = $st[$c.Id]
        Write-Host ('   ' + $c.Name.PadRight(14)) -NoNewline
        Write-Host (Get-StateLabel $s.State).PadRight(9) -NoNewline -ForegroundColor (Get-StateColor $s.State)
        Write-Host (([string]$s.Version).PadRight(12) + $s.Path)
    }

    Write-Host ''
    Write-Host ('   ' + 'Configuration'.PadRight(22) + 'Claude'.PadRight(10) + 'Codex'.PadRight(10) + 'Antigravity') -ForegroundColor White
    foreach ($row in Get-ConfigChecks) {
        Write-Host ('   ' + $row.Name.PadRight(22)) -NoNewline
        foreach ($agent in @('Claude', 'Codex', 'Antigravity')) {
            $state = $row.$agent
            Write-Host (Get-StateLabel $state).PadRight(10) -NoNewline -ForegroundColor (Get-StateColor $state)
        }
        Write-Host ''
    }

    Write-Host ''
    Write-Host '   Privacy' -ForegroundColor White
    foreach ($row in Get-PrivacyChecks) {
        Write-Host ('   ' + $row.Name.PadRight(30)) -NoNewline
        Write-Host (Get-StateLabel $row.State) -ForegroundColor (Get-StateColor $row.State)
    }

    $stale = @(Get-StaleClaudeUnityEntries)
    if ($stale.Count -gt 0) {
        Write-Host ''
        Write-Note "Stale stdio UnityMCP entries in Claude projects (removed by [4] Sync):"
        $stale | ForEach-Object { Write-Info "   $($_.Project) ($($_.Name))" }
    }
    Write-Host ''
    Write-Info "n/a = agent not present yet. Logs and backups: $script:UnityAIDevkitHome"
}

# ---------------------------------------------------------------- uninstall

function Invoke-Uninstall {
    Start-Screen 'Uninstall'
    Write-Host '   [1] Remove configuration only (keep programs)'
    Write-Host '   [2] Remove programs, keep data (chat history, sign-ins, settings)'
    Write-Host '   [3] Remove programs AND delete their data'
    Write-Host '   [0] Back'
    Write-Host ''
    $level = Read-Choice 'Choose' @('1', '2', '3', '0')
    if ($level -eq '0') { return }

    $selected = @()
    if ($level -ne '1') {
        $st = Get-AllStatus
        $items = foreach ($c in $script:Components) {
            @{ Key = $c.Id; Label = ($c.Name.PadRight(14) + (Get-StateLabel $st[$c.Id].State)); Selected = ($st[$c.Id].State -ne 'Missing') }
        }
        $keys = Select-Items 'Uninstall: choose programs' @($items)
        if ($null -eq $keys) { return }
        $selected = @($script:Components | Where-Object { $keys -contains $_.Id })
        Start-Screen 'Uninstall'
    }

    Write-Host '   This will:' -ForegroundColor White
    Write-Info '- remove the UNITYAIDEVKIT guideline block, UnityMCP, the Unity plugin, skills installed by this tool,'
    Write-Info '  the telemetry environment variables and CodeGraph agent wiring'
    if ($selected.Count -gt 0) { Write-Info "- uninstall: $(($selected | ForEach-Object { $_.Name }) -join ', ')" }

    $dataPaths = @()
    if ($level -eq '3') {
        $dataPaths = @($selected | ForEach-Object { $_.DataPaths } | Where-Object { Test-Path -LiteralPath $_ })
        if ($dataPaths.Count -gt 0) {
            Write-Info '- DELETE these folders and files permanently (no undo):'
            foreach ($d in $dataPaths) { Write-Host "      $d ($(Format-Size (Get-PathSize $d)))" -ForegroundColor Red }
        }
    }

    if ($dataPaths.Count -gt 0) {
        Write-Host ''
        $typed = Read-Host '   Type DELETE to confirm'
        if ($typed -cne 'DELETE') { Write-Note 'Cancelled.'; return }
    } elseif (-not (Read-YesNo 'Continue?')) {
        return
    }
    if (-not (Confirm-NoRunningProcess $selected)) { return }

    Write-Host ''
    Remove-AllConfig
    [array]::Reverse($selected)
    foreach ($c in $selected) { [void](Invoke-ComponentAction $c 'uninstall') }
    if ($dataPaths.Count -gt 0) {
        Write-Step 'Delete data'
        foreach ($d in $dataPaths) {
            try { Remove-PathSafe $d; Write-Ok "Deleted $d" } catch { Write-Fail "${d}: $($_.Exception.Message)" }
        }
    }
}

# ---------------------------------------------------------------- main

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action } catch { Write-Host ''; Write-Fail $_.Exception.Message }
    Write-Host ''
    Write-Info "Log: $script:LogPath"
    Wait-AnyKey
}

function Start-UnityAIDevkit {
    if ([Console]::IsInputRedirected) { throw 'Run UnityAIDevkit in an interactive PowerShell window.' }
    $Host.UI.RawUI.WindowTitle = "UnityAIDevkit v$script:Version"
    $logDir = Join-Path $script:UnityAIDevkitHome 'logs'
    if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    $script:LogPath = Join-Path $logDir "$script:RunStamp.log"
    Start-Transcript -Path $script:LogPath -Append | Out-Null
    # Tools such as codegraph, claude and winget print UTF-8. PS 5.1 decodes piped native output with
    # the console code page (OEM 437 by default), which garbles box-drawing characters and dashes.
    # The console is shared with the parent shell, so restore the old encoding on exit.
    $oldOutputEncoding = [Console]::OutputEncoding
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
    try {
        Update-SessionPath
        while ($true) {
            Show-MainMenu (Get-AllStatus)
            $k = Read-Key @('1', '2', '3', '4', '5', '6', '0', 'ESC')
            Write-Host $k
            switch ($k) {
                '1' { Invoke-Safely { Invoke-InstallUpdate @($script:Components | ForEach-Object { $_.Id }) } }
                '2' {
                    $ids = Select-Components
                    if ($ids -and $ids.Count -gt 0) { Invoke-Safely { Invoke-InstallUpdate $ids } }
                }
                '3' { Invoke-Safely { Start-Screen 'Configure T3 and telemetry'; Set-T3AndTelemetry } }
                '4' { Invoke-Safely { Start-Screen 'Sync guidelines, MCP, skills'; Invoke-Sync } }
                '5' { Invoke-Safely { Show-Status } }
                '6' { Invoke-Safely { Invoke-Uninstall } }
                default { return }
            }
        }
    } finally {
        [Console]::OutputEncoding = $oldOutputEncoding
        Stop-Transcript | Out-Null
    }
}

if ($MyInvocation.InvocationName -ne '.') { Start-UnityAIDevkit }
