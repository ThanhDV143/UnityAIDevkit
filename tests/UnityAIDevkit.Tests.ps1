# Pester 5+ tests. Run with: powershell -NoProfile -ExecutionPolicy Bypass -File tests\Run-Tests.ps1
# Every test runs on a fake machine (see TestHelpers.ps1): nothing on the real machine is read or changed.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
}

Describe 'UnityAIDevkit' {
    BeforeEach {
        $m = New-TestMachine
        . (Join-Path $SrcRoot 'UnityAIDevkit.ps1')
        $script:UserEnv = @{}
        Mock Write-Host { }
        Mock Update-SessionPath { }
        Mock Get-UserEnv { $script:UserEnv[$Name] }
        Mock Set-UserEnv { $script:UserEnv[$Name] = $Value }
        Mock Remove-UserEnv { $script:UserEnv.Remove($Name) }
        Mock Get-T3InstallEntry { $null }
        Mock Invoke-RemoteInstaller { $true }
        Mock Get-CodexLatestVersion { $null }
        Mock Get-UvLatestVersion { $null }
        Mock Remove-UserPathEntry { }
        Mock Save-GitHubFolder { throw 'network disabled in tests' }
        Mock Save-GitHubZip { throw 'network disabled in tests' }
        $claudeJson = Join-Path $m.Home '.claude.json'
        $codexToml = Join-Path $m.Home '.codex\config.toml'
        $agProfile = Join-Path $m.Home '.t3\userdata\providers\antigravity\abc123'
        $geminiMcp = Join-Path $agProfile 'config\mcp_config.json'
        $url = 'http://127.0.0.1:8080/mcp'
    }

    AfterEach {
        Remove-TestMachine $m
    }

    # ------------------------------------------------------------------ detection

    Context 'Detection' {
        It 'reports every component missing on an empty machine' {
            $st = Get-AllStatus
            foreach ($c in $script:Components) { $st[$c.Id].State | Should -Be 'Missing' -Because $c.Name }
        }

        It 'reads versions from each CLI' {
            Add-FakeTool $m 'git' -Version 'git version 2.56.0.windows.1'
            Add-FakeTool $m 'uv' -Version 'uv 0.13.10 (abcdef 2026-11-01)'
            Add-FakeTool $m 'claude' -Version '2.1.330 (Claude Code)'
            Add-FakeTool $m 'codex' -Version 'codex-cli 0.172.0'
            Add-FakeTool $m 'codegraph' -Version '1.6.2'
            $st = Get-AllStatus
            $st['git'].Version | Should -Be '2.56.0'
            $st['uv'].Version | Should -Be '0.13.10'
            $st['claude'].Version | Should -Be '2.1.330'
            $st['codex'].Version | Should -Be '0.172.0'
            $st['codegraph'].Version | Should -Be '1.6.2'
            $st['claude'].State | Should -Be 'OK'
        }

        It 'reports residual when data exists without the program' {
            New-Item -ItemType Directory (Join-Path $m.Home '.claude') | Out-Null
            New-Item -ItemType Directory (Join-Path $m.Home '.codex') | Out-Null
            New-Item -ItemType Directory (Join-Path $m.Home '.t3') | Out-Null
            $st = Get-AllStatus
            $st['claude'].State | Should -Be 'Residual'
            $st['codex'].State | Should -Be 'Residual'
            $st['t3'].State | Should -Be 'Residual'
        }

        It 'reports T3 installed when its uninstall entry points at an existing exe' {
            $dir = Join-Path $m.Local 'Programs\t3code'
            Write-TestFile (Join-Path $dir 'T3 Code (Beta).exe') 'x'
            Mock Get-T3InstallEntry { [pscustomobject]@{ DisplayName = 'T3 Code (Beta)'; DisplayVersion = '0.1.13'; InstallLocation = (Join-Path $env:LOCALAPPDATA 'Programs\t3code') } }
            $st = & (Get-Component 't3').Test
            $st.State | Should -Be 'OK'
            $st.Version | Should -Be '0.1.13'
        }

        It 'reports T3 residual when the uninstall entry remains but the exe is gone' {
            New-Item -ItemType Directory (Join-Path $m.Home '.t3') | Out-Null
            Mock Get-T3InstallEntry { [pscustomobject]@{ DisplayName = 'T3 Code (Beta)'; DisplayVersion = '0.1.13'; InstallLocation = 'C:\nowhere' } }
            (& (Get-Component 't3').Test).State | Should -Be 'Residual'
        }
    }

    # ------------------------------------------------------------------ install plan and actions

    Context 'Install plan' {
        It 'plans install, update, up to date and residual correctly' {
            Add-FakeTool $m 'winget' -Output "Found Something [Id]`nVersion: 2.56.0"
            Add-FakeTool $m 'git' -Version 'git version 2.56.0.windows.1'      # same as latest
            Add-FakeTool $m 'uv' -Version 'uv 0.13.1'                          # older than 2.56.0
            Add-FakeTool $m 'claude' -Version '2.1.330 (Claude Code)'          # latest unknown
            New-Item -ItemType Directory (Join-Path $m.Home '.t3') | Out-Null    # residual
            $plan = @(Get-InstallPlan @('git', 'uv', 'claude', 'codex', 't3'))
            ($plan | Where-Object { $_.Component.Id -eq 'git' }).Action | Should -Be 'none'
            ($plan | Where-Object { $_.Component.Id -eq 'uv' }).Action | Should -Be 'update'
            ($plan | Where-Object { $_.Component.Id -eq 'claude' }).Action | Should -Be 'update'
            ($plan | Where-Object { $_.Component.Id -eq 'codex' }).Action | Should -Be 'install'
            ($plan | Where-Object { $_.Component.Id -eq 't3' }).Action | Should -Be 'residual'
        }

        It 'keeps install order whatever order the ids are given in' {
            $plan = @(Get-InstallPlan @('t3', 'git', 'codegraph'))
            ($plan | ForEach-Object { $_.Component.Id }) -join ',' | Should -Be 'git,codegraph,t3'
        }

        It 'returns a plan for a single component without unrolling problems' {
            $plan = @(Get-InstallPlan @('codex'))
            $plan.Count | Should -Be 1
        }
    }

    Context 'Component actions' {
        It 'installs winget packages by exact id' {
            Add-FakeTool $m 'winget'
            Invoke-ComponentAction (Get-Component 't3') 'install' | Should -BeTrue
            (Get-FakeCalls $m) -join "`n" | Should -Match 'winget install --id T3Tools\.T3Code -e --silent'
        }

        It 'treats "already installed" from winget as success' {
            Add-FakeTool $m 'winget' -Exit -1978335135
            Invoke-ComponentAction (Get-Component 'git') 'install' | Should -BeTrue
        }

        It 'reports failure when winget fails' {
            Add-FakeTool $m 'winget' -Exit 1
            Invoke-ComponentAction (Get-Component 'git') 'install' | Should -BeFalse
        }

        It 'installs uv with the official installer' {
            Add-FakeTool $m 'winget'
            Invoke-ComponentAction (Get-Component 'uv') 'install' | Should -BeTrue
            Should -Invoke Invoke-RemoteInstaller -Times 1 -ParameterFilter { $Url -eq 'https://astral.sh/uv/install.ps1' }
            Get-FakeCalls $m | Where-Object { $_ -like 'winget*' } | Should -BeNullOrEmpty
        }

        It 'updates uv with "uv self update"' {
            Add-FakeTool $m 'uv' -Version 'uv 0.13.1'
            Invoke-ComponentAction (Get-Component 'uv') 'update' | Should -BeTrue
            Get-FakeCalls $m | Should -Contain 'uv self update'
        }

        It 'moves a winget uv to the official installer' {
            Add-FakeTool $m 'winget'
            $pkg = Join-Path $m.Local 'Microsoft\WinGet\Packages\astral-sh.uv_Microsoft.Winget.Source_8wekyb3d8bbwe'
            Write-TestFile (Join-Path $pkg 'uv.exe') 'x'
            Add-FakeTool $m 'uv' -Version 'uv 0.13.12'
            Mock Get-UvLatestVersion { '0.13.12' }
            (@(Get-InstallPlan @('uv'))[0]).Action | Should -Be 'migrate'
            Invoke-ComponentAction (Get-Component 'uv') 'migrate' | Should -BeTrue
            Should -Invoke Invoke-RemoteInstaller -Times 1 -ParameterFilter { $Url -eq 'https://astral.sh/uv/install.ps1' }
            (Get-FakeCalls $m) -join "`n" | Should -Match 'winget uninstall --id astral-sh\.uv -e'
            Test-Path $pkg | Should -BeFalse
            Should -Invoke Remove-UserPathEntry -Times 1 -ParameterFilter { $Dir -eq $pkg }
        }

        It 'does not fail an update of a tool installed outside winget' {
            Add-FakeTool $m 'winget' -SubcommandExit @{ upgrade = -1978335212 }
            Add-FakeTool $m 'git' -Version 'git version 2.56.0.windows.1'   # e.g. installed from git-scm.com
            Invoke-ComponentAction (Get-Component 'git') 'update' | Should -BeTrue
        }

        It 'updates Claude Code with "claude update"' {
            Add-FakeTool $m 'claude' -Version '2.1.330'
            Invoke-ComponentAction (Get-Component 'claude') 'update' | Should -BeTrue
            Get-FakeCalls $m | Should -Contain 'claude update'
        }

        It 'installs Claude Code and CodeGraph with their vendor installers' {
            Invoke-ComponentAction (Get-Component 'claude') 'install' | Should -BeTrue
            Invoke-ComponentAction (Get-Component 'codegraph') 'install' | Should -BeTrue
            Should -Invoke Invoke-RemoteInstaller -Times 1 -ParameterFilter { $Url -eq 'https://claude.ai/install.ps1' }
            Should -Invoke Invoke-RemoteInstaller -Times 1 -ParameterFilter { $Url -like '*colbymchenry/codegraph*install.ps1' }
        }

        It 'deletes residual data before installing when asked to clean' {
            Add-FakeTool $m 'winget'
            Write-TestFile (Join-Path $m.Home '.t3\userdata\settings.json') '{}'
            Invoke-ComponentAction (Get-Component 't3') 'clean' | Should -BeTrue
            Test-Path (Join-Path $m.Home '.t3') | Should -BeFalse
            (Get-FakeCalls $m) -join "`n" | Should -Match 'winget install --id T3Tools\.T3Code'
        }

        It 'removes the native Claude Code install' {
            Write-TestFile (Join-Path $m.Home '.local\bin\claude.exe') 'x'
            Write-TestFile (Join-Path $m.Home '.local\share\claude\versions\1') 'x'
            Invoke-ComponentAction (Get-Component 'claude') 'uninstall' | Should -BeTrue
            Test-Path (Join-Path $m.Home '.local\bin\claude.exe') | Should -BeFalse
            Test-Path (Join-Path $m.Home '.local\share\claude') | Should -BeFalse
        }

        It 'refuses to remove a Claude Code it did not install' {
            Add-FakeTool $m 'claude' -Version '2.1.330'
            Invoke-ComponentAction (Get-Component 'claude') 'uninstall' | Should -BeFalse
        }

        It 'removes the official uv install and keeps the rest of ~/.local/bin' {
            $bin = Join-Path $m.Home '.local\bin'
            foreach ($f in @('uv.exe', 'uvx.exe', 'uvw.exe', 'claude.exe')) { Write-TestFile (Join-Path $bin $f) 'x' }
            $receipt = Join-Path $m.Local 'uv\uv-receipt.json'
            Write-TestFile $receipt '{}'
            Write-TestFile (Join-Path $m.Local 'uv\cache\x') 'x'
            Invoke-ComponentAction (Get-Component 'uv') 'uninstall' | Should -BeTrue
            foreach ($f in @('uv.exe', 'uvx.exe', 'uvw.exe')) { Test-Path (Join-Path $bin $f) | Should -BeFalse }
            Test-Path (Join-Path $bin 'claude.exe') | Should -BeTrue
            Test-Path $receipt | Should -BeFalse
            Test-Path (Join-Path $m.Local 'uv\cache\x') | Should -BeTrue
            Should -Invoke Remove-UserPathEntry -Times 0
        }

        It 'does not claim to uninstall a uv it did not install' {
            Add-FakeTool $m 'uv' -Version 'uv 0.13.1'   # e.g. pip
            Invoke-ComponentAction (Get-Component 'uv') 'uninstall' | Should -BeFalse
        }

        It 'reads the latest CodeGraph version from "codegraph upgrade --check"' {
            Add-FakeTool $m 'codegraph' -Version '1.6.2' -Output "CodeGraph  current v1.6.2  latest v1.6.6`nAn update is available"
            & (Get-Component 'codegraph').Latest | Should -Be '1.6.6'
        }
    }

    Context 'Codex CLI (official installer, migration from winget)' {
        BeforeEach {
            Add-FakeTool $m 'winget'
            # A winget portable package as older versions of this tool left it, with their codex.exe hard link.
            $pkg = Join-Path $m.Local 'Microsoft\WinGet\Packages\OpenAI.Codex_Microsoft.Winget.Source_8wekyb3d8bbwe'
            $newPkg = {
                Write-TestFile (Join-Path $pkg 'codex-x86_64-pc-windows-msvc.exe') 'v1'
                New-Item -ItemType HardLink -Path (Join-Path $pkg 'codex.exe') -Value (Join-Path $pkg 'codex-x86_64-pc-windows-msvc.exe') | Out-Null
            }
            # The official installer layout.
            $root = Join-Path $m.Home '.codex\packages\standalone'
            $release = Join-Path $root 'releases\0.173.0-x86_64-pc-windows-msvc'
            $bin = Join-Path $m.Local 'Programs\OpenAI\Codex\bin'
            $newNative = {
                Write-TestFile (Join-Path $release 'bin\codex.exe') 'x'
                New-Item -ItemType Junction -Path (Join-Path $root 'current') -Target $release | Out-Null
                New-Item -ItemType Directory -Path (Split-Path -Parent $bin) -Force | Out-Null
                New-Item -ItemType Junction -Path $bin -Target (Join-Path $root 'current\bin') | Out-Null
            }
        }

        It 'installs with the official installer' {
            Invoke-ComponentAction (Get-Component 'codex') 'install' | Should -BeTrue
            Should -Invoke Invoke-RemoteInstaller -Times 1 -ParameterFilter { $Url -eq 'https://chatgpt.com/codex/install.ps1' }
            Get-FakeCalls $m | Where-Object { $_ -like 'winget*' } | Should -BeNullOrEmpty
        }

        It 'updates by running the official installer again' {
            Invoke-ComponentAction (Get-Component 'codex') 'update' | Should -BeTrue
            Should -Invoke Invoke-RemoteInstaller -Times 1 -ParameterFilter { $Url -eq 'https://chatgpt.com/codex/install.ps1' }
        }

        It 'plans a reinstall for a winget copy even when it is up to date' {
            & $newPkg
            Add-FakeTool $m 'codex' -Version 'codex-cli 0.173.0'
            Mock Get-CodexLatestVersion { '0.173.0' }
            (@(Get-InstallPlan @('codex'))[0]).Action | Should -Be 'migrate'
        }

        It 'plans nothing for an up-to-date official install' {
            Add-FakeTool $m 'codex' -Version 'codex-cli 0.173.0'
            Mock Get-CodexLatestVersion { '0.173.0' }
            (@(Get-InstallPlan @('codex'))[0]).Action | Should -Be 'none'
        }

        It 'moves a winget copy to the official installer' {
            & $newPkg
            Invoke-ComponentAction (Get-Component 'codex') 'migrate' | Should -BeTrue
            Should -Invoke Invoke-RemoteInstaller -Times 1
            (Get-FakeCalls $m) -join "`n" | Should -Match 'winget uninstall --id OpenAI\.Codex -e'
            Test-Path $pkg | Should -BeFalse
        }

        It 'removes winget links and the PATH entry that winget left behind' {
            & $newPkg
            Add-FakeTool $m 'winget' -SubcommandExit @{ uninstall = -1978335212 }   # winget no longer knows the package
            $links = Join-Path $m.Local 'Microsoft\WinGet\Links'
            Write-TestFile (Join-Path $links 'other.txt') 'x'
            $codexLink = Join-Path $links 'codex.exe'
            $otherLink = Join-Path $links 'codex-other.exe'
            $otherTarget = Join-Path $m.Root 'other.exe'
            Write-TestFile $otherTarget 'x'
            # mklink, unlike New-Item in PowerShell 5.1, can use Developer Mode instead of admin rights.
            cmd /c "mklink `"$codexLink`" `"$(Join-Path $pkg 'codex-x86_64-pc-windows-msvc.exe')`" >nul 2>&1"
            cmd /c "mklink `"$otherLink`" `"$otherTarget`" >nul 2>&1"
            if (-not (Test-Path $codexLink) -or -not (Test-Path $otherLink)) {
                Set-ItResult -Skipped -Because 'creating symlinks needs Developer Mode or admin rights'
                return
            }
            Invoke-ComponentAction (Get-Component 'codex') 'migrate' | Should -BeTrue
            # Get-ChildItem also lists dangling links, which Test-Path would report as missing.
            $left = @(Get-ChildItem -LiteralPath $links -Force | ForEach-Object { $_.Name })
            $left | Should -Not -Contain 'codex.exe'
            $left | Should -Contain 'codex-other.exe'
            Test-Path $pkg | Should -BeFalse
            Should -Invoke Remove-UserPathEntry -Times 1 -ParameterFilter { $Dir -eq $pkg }
        }

        It 'keeps the winget copy when the official installer fails' {
            & $newPkg
            Mock Invoke-RemoteInstaller { $false }
            Invoke-ComponentAction (Get-Component 'codex') 'migrate' | Should -BeFalse
            Get-FakeCalls $m | Where-Object { $_ -like 'winget uninstall*' } | Should -BeNullOrEmpty
            Test-Path (Join-Path $pkg 'codex.exe') | Should -BeTrue
        }

        It 'reports failure when winget cannot remove the old copy' {
            & $newPkg
            Add-FakeTool $m 'winget' -SubcommandExit @{ uninstall = 1 }
            Invoke-ComponentAction (Get-Component 'codex') 'migrate' | Should -BeFalse
        }

        It 'uninstalls the official install and keeps user data' {
            & $newPkg
            & $newNative
            Write-TestFile (Join-Path $m.Home '.codex\config.toml') 'x'
            Invoke-ComponentAction (Get-Component 'codex') 'uninstall' | Should -BeTrue
            Test-Path $bin | Should -BeFalse
            Test-Path $root | Should -BeFalse
            Test-Path $pkg | Should -BeFalse
            Test-Path (Join-Path $m.Home '.codex\config.toml') | Should -BeTrue
            Should -Invoke Remove-UserPathEntry -Times 1 -ParameterFilter { $Dir -eq $bin }
        }

        It 'removes a junction without touching its target' {
            $target = Join-Path $m.Root 'target'
            Write-TestFile (Join-Path $target 'keep.txt') 'x'
            $j = Join-Path $m.Root 'link'
            New-Item -ItemType Junction -Path $j -Target $target | Out-Null
            Remove-Junction $j
            Test-Path $j | Should -BeFalse
            Test-Path (Join-Path $target 'keep.txt') | Should -BeTrue
        }

        It 'does not claim to uninstall a Codex it did not install' {
            Add-FakeTool $m 'codex' -Version 'codex-cli 0.172.0'   # e.g. npm
            Invoke-ComponentAction (Get-Component 'codex') 'uninstall' | Should -BeFalse
        }
    }

    # ------------------------------------------------------------------ T3 and telemetry

    Context 'T3 and telemetry' {
        It 'turns agent feedback off and keeps every other T3 setting' {
            $path = Join-Path $m.Home '.t3\userdata\settings.json'
            Write-TestFile $path '{"idleCompaction":"onReturn","providerInstances":{"codex":{"driver":"codex","enabled":false}},"agentFeedback":{"mode":"auto"}}'
            Set-T3AndTelemetry
            $json = Read-JsonFile $path
            $json['agentFeedback']['mode'] | Should -Be 'off'
            $json['idleCompaction'] | Should -Be 'onReturn'
            $json['providerInstances']['codex']['enabled'] | Should -BeFalse
            $script:UserEnv['T3CODE_TELEMETRY_ENABLED'] | Should -Be 'false'
            $script:UserEnv['UNITY_MCP_DISABLE_TELEMETRY'] | Should -Be '1'
        }

        It 'does not create ~/.t3 before T3 has run' {
            Set-T3AndTelemetry
            Test-Path (Join-Path $m.Home '.t3') | Should -BeFalse
        }

        It 'leaves an invalid T3 settings file untouched' {
            $path = Join-Path $m.Home '.t3\userdata\settings.json'
            Write-TestFile $path '{ not json'
            Set-T3AndTelemetry
            [IO.File]::ReadAllText($path) | Should -Be '{ not json'
        }

        It 'turns CodeGraph telemetry off when CodeGraph is installed' {
            Add-FakeTool $m 'codegraph' -Version '1.6.2'
            Set-T3AndTelemetry
            Get-FakeCalls $m | Should -Contain 'codegraph telemetry off'
        }

        It 'never sets DO_NOT_TRACK or DISABLE_TELEMETRY' {
            Set-T3AndTelemetry
            $script:UserEnv.ContainsKey('DO_NOT_TRACK') | Should -BeFalse
            $script:UserEnv.ContainsKey('DISABLE_TELEMETRY') | Should -BeFalse
        }

        It 'removes the telemetry variables on uninstall' {
            Set-T3AndTelemetry
            Remove-T3AndTelemetry
            $script:UserEnv.Count | Should -Be 0
        }
    }

    # ------------------------------------------------------------------ guidelines

    Context 'Guidelines' {
        It 'skips agents that are not present' {
            Set-Guidelines
            Test-Path (Join-Path $m.Home '.claude\CLAUDE.md') | Should -BeFalse
            Test-Path (Join-Path $m.Home '.gemini') | Should -BeFalse
        }

        It 'adds the block once, keeps other blocks, and is idempotent' {
            Add-FakeTool $m 'claude'
            $path = Join-Path $m.Home '.claude\CLAUDE.md'
            Write-TestFile $path "<!-- CODEGRAPH_START -->`ncg`n<!-- CODEGRAPH_END -->`n"
            Set-Guidelines
            $first = [IO.File]::ReadAllText($path)
            $first | Should -Match '<!-- CODEGRAPH_START -->'
            ([regex]::Matches($first, 'UNITYAIDEVKIT_START')).Count | Should -Be 1
            Set-Guidelines
            [IO.File]::ReadAllText($path) | Should -BeExactly $first
            Test-Guideline 'Claude' | Should -Be 'OK'
        }

        It 'replaces an identical copy of the rules that sits outside the block' {
            Add-FakeTool $m 'claude'
            $path = Join-Path $m.Home '.claude\CLAUDE.md'
            Write-TestFile $path ("intro`n`n" + (Get-GuidelineContent) + "`n")
            Set-Guidelines
            $text = [IO.File]::ReadAllText($path)
            ([regex]::Matches($text, '# Global guidelines')).Count | Should -Be 1
            $text | Should -Match '^intro'
        }

        It 'keeps CRLF files CRLF and writes no BOM' {
            Add-FakeTool $m 'claude'
            $path = Join-Path $m.Home '.claude\CLAUDE.md'
            Write-TestFile $path "line one`r`nline two`r`n"
            Set-Guidelines
            $bytes = [IO.File]::ReadAllBytes($path)
            $bytes[0] | Should -Not -Be 0xEF
            ([IO.File]::ReadAllText($path) -replace "`r`n", '') | Should -Not -Match "`n"
        }

        It 'reports outdated when the block differs from the repo' {
            Add-FakeTool $m 'claude'
            Write-TestFile (Join-Path $m.Home '.claude\CLAUDE.md') "<!-- UNITYAIDEVKIT_START -->`nold`n<!-- UNITYAIDEVKIT_END -->`n"
            Test-Guideline 'Claude' | Should -Be 'Outdated'
        }

        It 'removes only its own block' {
            Add-FakeTool $m 'claude'
            $path = Join-Path $m.Home '.claude\CLAUDE.md'
            Write-TestFile $path "mine`n"
            Set-Guidelines
            Remove-Guidelines
            [IO.File]::ReadAllText($path).Trim() | Should -Be 'mine'
        }

        It 'writes ~/.gemini/GEMINI.md once Antigravity has run in T3' {
            New-Item -ItemType Directory $agProfile -Force | Out-Null
            Set-Guidelines
            Test-Path (Join-Path $m.Home '.gemini\GEMINI.md') | Should -BeTrue
            Test-Guideline 'Antigravity' | Should -Be 'OK'
        }
    }

    # ------------------------------------------------------------------ UnityMCP

    Context 'UnityMCP for Claude Code' {
        BeforeEach { Add-FakeTool $m 'claude' }

        It 'adds UnityMCP at user scope over HTTP' {
            Write-TestFile $claudeJson '{}'
            Set-ClaudeUnityMcp
            Get-FakeCalls $m | Should -Contain "claude mcp add -s user -t http UnityMCP $url"
        }

        It 'does nothing when UnityMCP is already correct' {
            Write-TestFile $claudeJson ('{"mcpServers":{"UnityMCP":{"type":"http","url":"' + $url + '"}}}')
            Set-ClaudeUnityMcp
            Get-FakeCalls $m | Should -BeNullOrEmpty
            Test-ClaudeUnityMcp | Should -Be 'OK'
        }

        It 'replaces an entry with the wrong transport' {
            Write-TestFile $claudeJson '{"mcpServers":{"UnityMCP":{"type":"stdio","command":"uvx"}}}'
            Set-ClaudeUnityMcp
            $calls = Get-FakeCalls $m
            $calls | Should -Contain 'claude mcp remove -s user UnityMCP'
            $calls | Should -Contain "claude mcp add -s user -t http UnityMCP $url"
        }

        It 'removes the legacy unityMCP name at user scope' {
            Write-TestFile $claudeJson ('{"mcpServers":{"unityMCP":{"type":"http","url":"' + $url + '"}}}')
            Set-ClaudeUnityMcp
            Get-FakeCalls $m | Should -Contain 'claude mcp remove -s user unityMCP'
        }

        It 'handles projects without stale entries (regression: empty-array foreach)' {
            $proj = (Join-Path $m.Root 'proj') -replace '\\', '/'
            Write-TestFile $claudeJson ('{"mcpServers":{"UnityMCP":{"type":"http","url":"' + $url + '"}},"projects":{"' + $proj + '":{"mcpServers":{"UnityMCP":{"type":"http","url":"' + $url + '"}}}}}')
            { Set-ClaudeUnityMcp } | Should -Not -Throw
            @(Get-StaleClaudeUnityEntries).Count | Should -Be 0
            (Get-FakeCalls $m) -join "`n" | Should -Not -Match 'remove -s local'
        }

        It 'removes stale stdio entries in projects that still exist' {
            $proj = Join-Path $m.Root 'proj'
            New-Item -ItemType Directory $proj | Out-Null
            $gone = Join-Path $m.Root 'gone'
            $json = '{"projects":{"P1":{"mcpServers":{"UnityMCP":{"type":"stdio","command":"uvx"}}},"P2":{"mcpServers":{"unityMCP":{"type":"stdio"}}}}}'
            Write-TestFile $claudeJson $json.Replace('P1', ($proj -replace '\\', '/')).Replace('P2', ($gone -replace '\\', '/'))
            @(Get-StaleClaudeUnityEntries).Count | Should -Be 2
            Set-ClaudeUnityMcp
            $calls = Get-FakeCalls $m
            # -ceq: Pester's -Contain ignores case, and UnityMCP vs unityMCP is the point here.
            @($calls | Where-Object { $_ -ceq 'claude mcp remove -s local UnityMCP' }).Count | Should -Be 1
            @($calls | Where-Object { $_ -ceq 'claude mcp remove -s local unityMCP' }).Count | Should -Be 0
        }

        It 'reads ~/.claude.json with keys that differ only by case' {
            Write-TestFile $claudeJson ('{"projects":{"D:/x":{"a":1},"d:/x":{"a":2}},"mcpServers":{"UnityMCP":{"type":"http","url":"' + $url + '"}}}')
            Test-ClaudeUnityMcp | Should -Be 'OK'
        }

        It 'never writes ~/.claude.json itself' {
            Write-TestFile $claudeJson '{}'
            Set-ClaudeUnityMcp
            [IO.File]::ReadAllText($claudeJson) | Should -Be '{}'
        }
    }

    Context 'UnityMCP for Codex and Antigravity' {
        It 'adds unityMCP to Codex when missing' {
            Add-FakeTool $m 'codex'
            Write-TestFile $codexToml "model = `"x`"`n"
            Set-CodexUnityMcp
            Get-FakeCalls $m | Should -Contain "codex mcp add unityMCP --url $url"
        }

        It 'leaves a correct Codex entry alone' {
            Add-FakeTool $m 'codex'
            Write-TestFile $codexToml "[mcp_servers.unityMCP]`nurl = `"$url`"`n`n[features]`nx = true`n"
            Test-CodexUnityMcp | Should -Be 'OK'
            Set-CodexUnityMcp
            Get-FakeCalls $m | Should -BeNullOrEmpty
        }

        It 'replaces a Codex entry with another URL' {
            Add-FakeTool $m 'codex'
            Write-TestFile $codexToml "[mcp_servers.unityMCP]`nurl = `"http://localhost:9999/mcp`"`n"
            Set-CodexUnityMcp
            $calls = Get-FakeCalls $m
            $calls | Should -Contain 'codex mcp remove unityMCP'
            $calls | Should -Contain "codex mcp add unityMCP --url $url"
        }

        It 'skips Codex when its CLI is missing' {
            Test-CodexUnityMcp | Should -Be 'NotApplicable'
            { Set-CodexUnityMcp } | Should -Not -Throw
        }

        It 'does not create ~/.gemini before Antigravity has run' {
            Set-AntigravityUnityMcp
            Test-Path (Join-Path $m.Home '.gemini') | Should -BeFalse
            Test-AntigravityUnityMcp | Should -Be 'NotApplicable'
        }

        It 'adds unityMCP to the empty config of a fresh T3 Antigravity profile' {
            Write-TestFile $geminiMcp ''
            Set-AntigravityUnityMcp
            (Read-JsonFile $geminiMcp)['mcpServers']['unityMCP']['serverUrl'] | Should -Be $url
            Test-Path (Join-Path $m.Home '.gemini') | Should -BeFalse
        }

        It 'adds unityMCP to Antigravity and keeps other servers' {
            Write-TestFile $geminiMcp '{"mcpServers":{"other":{"command":"x","args":["a"]}}}'
            Set-AntigravityUnityMcp
            $cfg = Read-JsonFile $geminiMcp
            $cfg['mcpServers']['unityMCP']['serverUrl'] | Should -Be $url
            $cfg['mcpServers']['unityMCP']['disabled'] | Should -BeFalse
            $cfg['mcpServers']['other']['args'][0] | Should -Be 'a'
            Test-AntigravityUnityMcp | Should -Be 'OK'
        }

        It 'backs up a config file before changing it' {
            Write-TestFile $geminiMcp '{"mcpServers":{}}'
            Set-AntigravityUnityMcp
            @(Get-ChildItem -Recurse -File (Join-Path $m.Local 'UnityAIDevkit\backups')).Count | Should -Be 1
        }

        It 'removes unityMCP from Antigravity only' {
            Write-TestFile $geminiMcp '{"mcpServers":{"other":{"command":"x"}}}'
            Set-AntigravityUnityMcp
            Remove-AntigravityUnityMcp
            $cfg = Read-JsonFile $geminiMcp
            $cfg['mcpServers'].ContainsKey('unityMCP') | Should -BeFalse
            $cfg['mcpServers'].ContainsKey('other') | Should -BeTrue
        }
    }

    # ------------------------------------------------------------------ plugins and skills

    Context 'Unity plugin' {
        It 'adds the marketplace and installs the plugin in Claude Code' {
            Add-FakeTool $m 'claude'
            Set-ClaudeUnityPlugin
            $calls = Get-FakeCalls $m
            $calls | Should -Contain 'claude plugin marketplace add https://github.com/Unity-Technologies/unity-agent-plugin.git'
            $calls | Should -Contain 'claude plugin install unity@unity-agent-plugin'
        }

        It 'updates an installed Claude plugin instead of reinstalling it' {
            Add-FakeTool $m 'claude'
            Write-TestFile (Join-Path $m.Home '.claude\plugins\known_marketplaces.json') '{"unity-agent-plugin":{}}'
            Write-TestFile (Join-Path $m.Home '.claude\plugins\installed_plugins.json') '{"plugins":{"unity@unity-agent-plugin":[{}]}}'
            Set-ClaudeUnityPlugin
            $calls = Get-FakeCalls $m
            $calls | Should -Contain 'claude plugin marketplace update unity-agent-plugin'
            $calls | Should -Contain 'claude plugin update unity@unity-agent-plugin'
            $calls | Should -Not -Contain 'claude plugin install unity@unity-agent-plugin'
        }

        It 'adds the marketplace and plugin in Codex' {
            Add-FakeTool $m 'codex'
            Write-TestFile $codexToml ''
            Set-CodexUnityPlugin
            $calls = Get-FakeCalls $m
            $calls | Should -Contain 'codex plugin marketplace add https://github.com/Unity-Technologies/unity-agent-plugin.git'
            $calls | Should -Contain 'codex plugin add unity@unity-agent-plugin'
        }

        It 'detects the Codex plugin from config.toml' {
            Add-FakeTool $m 'codex'
            Write-TestFile $codexToml "[plugins.`"unity@unity-agent-plugin`"]`nenabled = true`n"
            Test-CodexUnityPlugin | Should -Be 'OK'
        }
    }

    Context 'Skills' {
        BeforeEach {
            $skillSrc = Join-Path $m.Root 'src-skill'
            New-FakeSkill $skillSrc 'unity-mcp-orchestrator'
            $repo = Join-Path $m.Root 'skills-repo'
            New-FakeSkill (Join-Path $repo 'skills\create-ui') 'create-ui'
            New-FakeSkill (Join-Path $repo 'skills\sprite-editor') 'sprite-editor'
            New-Item -ItemType Directory (Join-Path $repo 'skills\not-a-skill') -Force | Out-Null
            Mock Save-GitHubFolder { Join-Path $env:USERPROFILE '..\src-skill' }
            Mock Save-GitHubZip { Join-Path $env:USERPROFILE '..\skills-repo' }
            $agSkills = Join-Path $m.Home '.gemini\config\skills'
        }

        It 'installs unity-mcp-skill only for agents that are present' {
            Add-FakeTool $m 'claude'
            Set-Skills
            Test-Path (Join-Path $m.Home '.claude\skills\unity-mcp-skill\SKILL.md') | Should -BeTrue
            Test-Path (Join-Path $m.Home '.claude\skills\unity-mcp-skill\.UnityAIDevkit') | Should -BeTrue
            Test-Path (Join-Path $m.Home '.codex\skills') | Should -BeFalse
            Test-Path (Join-Path $m.Home '.gemini') | Should -BeFalse
        }

        It 'copies Unity skills to Antigravity and drops ones Unity removed' {
            New-Item -ItemType Directory $agProfile -Force | Out-Null
            New-Item -ItemType Directory $agSkills -Force | Out-Null
            New-FakeSkill (Join-Path $agSkills 'old-unity-skill') 'old'
            Write-TestFile (Join-Path $agSkills 'old-unity-skill\.UnityAIDevkit') 'x'
            New-FakeSkill (Join-Path $agSkills 'my-own-skill') 'mine'
            Set-Skills
            Test-Path (Join-Path $agSkills 'create-ui\SKILL.md') | Should -BeTrue
            Test-Path (Join-Path $agSkills 'sprite-editor\SKILL.md') | Should -BeTrue
            Test-Path (Join-Path $agSkills 'not-a-skill') | Should -BeFalse
            Test-Path (Join-Path $agSkills 'unity-mcp-skill\SKILL.md') | Should -BeTrue
            Test-Path (Join-Path $agSkills 'old-unity-skill') | Should -BeFalse
            Test-Path (Join-Path $agSkills 'my-own-skill') | Should -BeTrue
            Test-AntigravityUnitySkills | Should -Be 'OK'
        }

        It 'removes only skill folders it installed' {
            New-Item -ItemType Directory $agSkills -Force | Out-Null
            New-FakeSkill (Join-Path $agSkills 'my-own-skill') 'mine'
            Add-FakeTool $m 'claude'
            Set-Skills
            Remove-Skills
            @(Get-ChildItem $agSkills -Directory).Name | Should -Be @('my-own-skill')
            Test-Path (Join-Path $m.Home '.claude\skills\unity-mcp-skill') | Should -BeFalse
        }

        It 'keeps going when a download fails' {
            Add-FakeTool $m 'claude'
            Mock Save-GitHubFolder { throw 'offline' }
            { Set-Skills } | Should -Not -Throw
        }
    }

    # ------------------------------------------------------------------ whole flows

    Context 'Sync' {
        It 'runs on a machine with no agents without creating agent folders' {
            { Invoke-Sync } | Should -Not -Throw
            Test-Path (Join-Path $m.Home '.claude') | Should -BeFalse
            Test-Path (Join-Path $m.Home '.codex') | Should -BeFalse
            Test-Path (Join-Path $m.Home '.gemini') | Should -BeFalse
        }

        It 'wires CodeGraph only into agents that are present' {
            Add-FakeTool $m 'codegraph'
            Add-FakeTool $m 'claude'
            New-Item -ItemType Directory $agProfile -Force | Out-Null
            Set-CodeGraphWiring
            Get-FakeCalls $m | Should -Contain 'codegraph install --yes --target=claude'
            $entry = (Read-JsonFile $geminiMcp)['mcpServers']['codegraph']
            $entry['command'] | Should -Be 'codegraph'
            $entry['args'] -join ' ' | Should -Be 'serve --mcp'
            Test-CodeGraphWiring 'Antigravity' | Should -Be 'OK'
        }

        It 'wires CodeGraph into Antigravity alone without running codegraph install' {
            Add-FakeTool $m 'codegraph'
            New-Item -ItemType Directory $agProfile -Force | Out-Null
            Set-CodeGraphWiring
            Get-FakeCalls $m | Should -BeNullOrEmpty
            Test-CodeGraphWiring 'Antigravity' | Should -Be 'OK'
            Remove-CodeGraphWiring
            (Read-JsonFile $geminiMcp)['mcpServers'].ContainsKey('codegraph') | Should -BeFalse
        }
    }

    Context 'Install / Update flow' {
        BeforeEach {
            Mock Start-Screen { }
            Mock Write-Plan { }
            Mock Show-Reminders { }
            Mock Get-RunningProcessLines { }
            Mock Read-YesNo { $true }
            Mock Set-T3AndTelemetry { }
            Mock Invoke-Sync { }
            Add-FakeTool $m 'winget' -Output 'Version: 1.0.0'
        }

        It 'installs missing components in order, then configures and syncs' {
            Invoke-InstallUpdate @('t3', 'codex', 'git')
            $installs = @(Get-FakeCalls $m | Where-Object { $_ -like 'winget install*' })
            $installs.Count | Should -Be 2
            $installs[0] | Should -Match 'Git\.Git'
            $installs[1] | Should -Match 'T3Tools\.T3Code'
            Should -Invoke Invoke-RemoteInstaller -Times 1 -ParameterFilter { $Url -eq 'https://chatgpt.com/codex/install.ps1' }
            Should -Invoke Set-T3AndTelemetry -Times 1
            Should -Invoke Invoke-Sync -Times 1
        }

        It 'does nothing when the plan is declined' {
            Mock Read-YesNo { $false }
            Invoke-InstallUpdate @('codex')
            Should -Invoke Invoke-RemoteInstaller -Times 0
            Should -Invoke Invoke-Sync -Times 0
        }

        It 'cleans a residual T3 when C is chosen' {
            Write-TestFile (Join-Path $m.Home '.t3\junk.txt') 'x'
            Mock Read-Choice { 'C' }
            Invoke-InstallUpdate @('t3')
            Test-Path (Join-Path $m.Home '.t3') | Should -BeFalse
            (Get-FakeCalls $m) -join "`n" | Should -Match 'winget install --id T3Tools\.T3Code'
        }

        It 'keeps residual data when K is chosen' {
            Write-TestFile (Join-Path $m.Home '.codex\config.toml') 'x'
            Mock Read-Choice { 'K' }
            Invoke-InstallUpdate @('codex')
            Test-Path (Join-Path $m.Home '.codex\config.toml') | Should -BeTrue
            Should -Invoke Invoke-RemoteInstaller -Times 1 -ParameterFilter { $Url -eq 'https://chatgpt.com/codex/install.ps1' }
        }

        It 'skips a residual component when S is chosen' {
            Write-TestFile (Join-Path $m.Home '.t3\junk.txt') 'x'
            Mock Read-Choice { 'S' }
            Invoke-InstallUpdate @('t3')
            Get-FakeCalls $m | Where-Object { $_ -like 'winget install*' } | Should -BeNullOrEmpty
            Test-Path (Join-Path $m.Home '.t3\junk.txt') | Should -BeTrue
        }

        It 'stops before changing anything when winget is missing' {
            Remove-FakeTool $m 'winget'
            Invoke-InstallUpdate @('git')
            Should -Invoke Set-T3AndTelemetry -Times 0
            Should -Invoke Invoke-Sync -Times 0
        }

        It 'still configures when everything is up to date' {
            Add-FakeTool $m 'git' -Version 'git version 1.0.0'
            Invoke-InstallUpdate @('git')
            Get-FakeCalls $m | Where-Object { $_ -like 'winget upgrade*' } | Should -BeNullOrEmpty
            Should -Invoke Invoke-Sync -Times 1
        }
    }

    Context 'Programs in use during Install / Update' {
        BeforeEach {
            Mock Start-Screen { }
            Mock Write-Plan { }
            Mock Show-Reminders { }
            Mock Set-T3AndTelemetry { }
            Mock Invoke-Sync { }
            Add-FakeTool $m 'winget' -Output 'Version: 1.0.0' -SubcommandExit @{ upgrade = -1978335212 }
            Add-FakeTool $m 'uv' -Version 'uv 0.13.1'                       # standalone uv, older than 1.0.0
            # uvx is held open by an MCP server that Claude Desktop started.
            Mock Get-Process { [pscustomobject]@{ ProcessName = 'uvx'; Id = 4242 } } -ParameterFilter { $Name -eq 'uvx' }
            Mock Get-Process { } -ParameterFilter { $Name -ne 'uvx' }
            Mock Get-ParentProcessName { 'claude.exe (pid 17804)' }
            # First answer: apply the plan. Second answer: update programs in use anyway?
            $script:Answers = New-Object System.Collections.Queue
            Mock Read-YesNo { $script:Answers.Dequeue() }
        }

        It 'names the program that keeps uvx running' {
            @(Get-RunningProcessLines (Get-Component 'uv')) | Should -Be @('uv: uvx (pid 4242), started by claude.exe (pid 17804)')
        }

        It 'skips only the busy component when the user says no' {
            $script:Answers.Enqueue($true); $script:Answers.Enqueue($false)
            Invoke-InstallUpdate @('uv', 'codex')
            $calls = Get-FakeCalls $m
            $calls | Should -Not -Contain 'uv self update'
            ($calls -join "`n") | Should -Not -Match 'winget upgrade --id astral-sh\.uv'
            Should -Invoke Invoke-RemoteInstaller -Times 1 -ParameterFilter { $Url -eq 'https://chatgpt.com/codex/install.ps1' }
            Should -Invoke Invoke-Sync -Times 1
        }

        It 'updates the busy component when the user says yes' {
            $script:Answers.Enqueue($true); $script:Answers.Enqueue($true)
            Invoke-InstallUpdate @('uv')
            Get-FakeCalls $m | Should -Contain 'uv self update'
        }

        It 'does not ask when nothing to update is running' {
            Mock Get-RunningProcessLines { }   # a filtered Get-Process mock from BeforeEach would still win
            $script:Answers.Enqueue($true)
            Invoke-InstallUpdate @('uv')
            Should -Invoke Read-YesNo -Times 1
            Get-FakeCalls $m | Should -Contain 'uv self update'
        }
    }

    Context 'Native command output' {
        It 'prints stderr text instead of "System.Management.Automation.RemoteException"' {
            $cmd = "@echo off`r`necho out line`r`necho err line 1>&2`r`necho. 1>&2`r`nexit /b 3`r`n"
            [IO.File]::WriteAllText((Join-Path $m.Bin 'noisy.cmd'), $cmd)
            $script:HostLines = New-Object System.Collections.Generic.List[string]
            Mock Write-Host { $script:HostLines.Add([string]$Object) }
            Invoke-Native 'noisy' @() | Should -Be 3
            $text = $script:HostLines -join "`n"
            $text | Should -Match 'out line'
            $text | Should -Match 'err line'
            $text | Should -Not -Match 'RemoteException'
        }
    }

    Context 'Uninstall flow' {
        BeforeEach {
            Mock Start-Screen { }
            Mock Confirm-NoRunningProcess { $true }
            Mock Read-YesNo { $true }
            Add-FakeTool $m 'winget'
            Add-FakeTool $m 'codex' -Version 'codex-cli 0.172.0'
            Add-FakeTool $m 'claude' -Version '2.1.330'
            Write-TestFile (Join-Path $m.Home '.codex\config.toml') 'x'
            Write-TestFile (Join-Path $m.Home '.claude\CLAUDE.md') "mine`n"
            Set-Guidelines
        }

        It 'level 1 removes configuration and keeps programs' {
            Mock Read-Choice { '1' }
            Invoke-Uninstall
            [IO.File]::ReadAllText((Join-Path $m.Home '.claude\CLAUDE.md')).Trim() | Should -Be 'mine'
            Get-FakeCalls $m | Where-Object { $_ -like 'winget uninstall*' } | Should -BeNullOrEmpty
        }

        It 'level 2 uninstalls the chosen programs and keeps their data' {
            Mock Read-Choice { '2' }
            Mock Select-Items { , @('codex', 't3') }
            New-Item -ItemType Directory (Join-Path $m.Local 'Microsoft\WinGet\Packages\OpenAI.Codex_x') -Force | Out-Null
            Invoke-Uninstall
            $calls = (Get-FakeCalls $m) -join "`n"
            $calls | Should -Match 'winget uninstall --id OpenAI\.Codex'
            $calls | Should -Match 'winget uninstall --id T3Tools\.T3Code'
            Test-Path (Join-Path $m.Home '.codex\config.toml') | Should -BeTrue
        }

        It 'level 3 deletes data only after DELETE is typed' {
            Mock Read-Choice { '3' }
            Mock Select-Items { , @('codex') }
            Mock Read-Host { 'DELETE' }
            Invoke-Uninstall
            Test-Path (Join-Path $m.Home '.codex') | Should -BeFalse
            Test-Path (Join-Path $m.Home '.claude\CLAUDE.md') | Should -BeTrue
        }

        It 'level 3 is cancelled by anything other than DELETE' {
            Mock Read-Choice { '3' }
            Mock Select-Items { , @('codex') }
            Mock Read-Host { 'delete' }
            Invoke-Uninstall
            Test-Path (Join-Path $m.Home '.codex\config.toml') | Should -BeTrue
            Get-FakeCalls $m | Where-Object { $_ -like 'winget uninstall*' } | Should -BeNullOrEmpty
        }

        It 'going back from the program list changes nothing' {
            Mock Read-Choice { '2' }
            Mock Select-Items { $null }
            Invoke-Uninstall
            Get-FakeCalls $m | Where-Object { $_ -like 'winget uninstall*' } | Should -BeNullOrEmpty
            [IO.File]::ReadAllText((Join-Path $m.Home '.claude\CLAUDE.md')) | Should -Match 'UNITYAIDEVKIT_START'
        }
    }
}
