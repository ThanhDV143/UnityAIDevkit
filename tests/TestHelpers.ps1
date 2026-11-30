# Test harness: a throw-away "machine" for each test.
#   - USERPROFILE / LOCALAPPDATA / APPDATA point into a temp folder, so the code under test only sees
#     fake .claude, .codex, .gemini, .t3 folders.
#   - PATH holds only fake CLIs (batch shims). Each shim appends its arguments to calls.log, prints a
#     canned output and exits with a configurable code. Nothing real is installed or contacted.
# Keep this file ASCII-only.

$script:SrcRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'

$script:ShimTemplate = @'
@echo off
setlocal
>>"%FAKE_DIR%\calls.log" echo %~n0 %*
set "code=0"
if exist "%FAKE_DIR%\%~n0.exit" set /p code=<"%FAKE_DIR%\%~n0.exit"
if exist "%FAKE_DIR%\%~n0.%~1.exit" set /p code=<"%FAKE_DIR%\%~n0.%~1.exit"
if "%~1"=="--version" (
    if exist "%FAKE_DIR%\%~n0.version" type "%FAKE_DIR%\%~n0.version"
) else (
    if exist "%FAKE_DIR%\%~n0.out" type "%FAKE_DIR%\%~n0.out"
)
exit /b %code%
'@

function New-TestMachine {
    $root = Join-Path ([IO.Path]::GetTempPath()) ('UnityAIDevkit-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $m = [pscustomobject]@{
        Root = $root
        Home = Join-Path $root 'home'
        Local = Join-Path $root 'local'
        Roaming = Join-Path $root 'roaming'
        Bin = Join-Path $root 'bin'
        Fake = Join-Path $root 'fake'
        Saved = @{}
    }
    foreach ($d in @($m.Home, $m.Local, $m.Roaming, $m.Bin, $m.Fake)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    foreach ($name in @('USERPROFILE', 'LOCALAPPDATA', 'APPDATA', 'Path', 'CODEX_HOME', 'T3CODE_HOME', 'FAKE_DIR')) {
        $m.Saved[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
    }
    $env:USERPROFILE = $m.Home
    $env:LOCALAPPDATA = $m.Local
    $env:APPDATA = $m.Roaming
    $env:Path = "$($m.Bin);$env:SystemRoot\System32"
    $env:FAKE_DIR = $m.Fake
    Remove-Item env:CODEX_HOME, env:T3CODE_HOME -ErrorAction SilentlyContinue
    return $m
}

function Remove-TestMachine($Machine) {
    foreach ($name in $Machine.Saved.Keys) { [Environment]::SetEnvironmentVariable($name, $Machine.Saved[$name], 'Process') }
    Remove-Item -LiteralPath $Machine.Root -Recurse -Force -ErrorAction SilentlyContinue
}

function Add-FakeTool {
    # Puts a fake CLI on PATH. -SubcommandExit @{ upgrade = -1978335212 } overrides the exit code per first argument.
    param($Machine, [string]$Name, [string]$Version = '', [string]$Output = '', [int]$Exit = 0, [hashtable]$SubcommandExit = @{})
    [IO.File]::WriteAllText((Join-Path $Machine.Bin "$Name.cmd"), $script:ShimTemplate.Replace("`n", "`r`n"))
    if ($Version) { [IO.File]::WriteAllText((Join-Path $Machine.Fake "$Name.version"), "$Version`r`n") }
    if ($Output) { [IO.File]::WriteAllText((Join-Path $Machine.Fake "$Name.out"), ($Output.Replace("`r`n", "`n").Replace("`n", "`r`n") + "`r`n")) }
    [IO.File]::WriteAllText((Join-Path $Machine.Fake "$Name.exit"), "$Exit")
    foreach ($k in $SubcommandExit.Keys) { [IO.File]::WriteAllText((Join-Path $Machine.Fake "$Name.$k.exit"), "$($SubcommandExit[$k])") }
}

function Remove-FakeTool($Machine, [string]$Name) { Remove-Item -LiteralPath (Join-Path $Machine.Bin "$Name.cmd") -Force -ErrorAction SilentlyContinue }

function Get-FakeCalls($Machine) {
    $log = Join-Path $Machine.Fake 'calls.log'
    if (-not (Test-Path -LiteralPath $log)) { return @() }
    return @(Get-Content -LiteralPath $log | ForEach-Object { $_.Trim() })
}

function Write-TestFile([string]$Path, [string]$Text) {
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

function New-FakeSkill([string]$Path, [string]$Name) {
    Write-TestFile (Join-Path $Path 'SKILL.md') "---`nname: $Name`n---`n"
    Write-TestFile (Join-Path $Path 'references\notes.md') "notes`n"
}
