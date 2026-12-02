# Core helpers: console output, native commands, environment, PATH, versions, winget.
# Keep this file ASCII-only: Windows PowerShell 5.1 reads BOM-less scripts as ANSI.

$script:UnityAIDevkitHome = Join-Path $env:LOCALAPPDATA 'UnityAIDevkit'
$script:RunStamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$script:UserHome = $env:USERPROFILE
# winget progress bars use these block characters; built from code points to keep the file ASCII.
$script:ProgressBarPattern = '[' + [char]0x2588 + [char]0x2592 + ']'

function Write-Step([string]$Message) { Write-Host ">> $Message" -ForegroundColor Cyan }
function Write-Ok([string]$Message) { Write-Host "   [ OK ] $Message" -ForegroundColor Green }
function Write-Note([string]$Message) { Write-Host "   [NOTE] $Message" -ForegroundColor Yellow }
function Write-Fail([string]$Message) { Write-Host "   [FAIL] $Message" -ForegroundColor Red }
function Write-Info([string]$Message) { Write-Host "   $Message" -ForegroundColor Gray }

function New-Status([string]$State, [string]$Version = '', [string]$Path = '') {
    # State: OK | Missing | Residual
    [pscustomobject]@{ State = $State; Version = $Version; Path = $Path }
}

function Invoke-Native {
    # Runs a native command, streams its output to the host (and so to the transcript), returns the exit code.
    param([Parameter(Mandatory = $true)][string]$FilePath, [string[]]$ArgumentList = @())
    $eap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        # PS 5.1 wraps each stderr line in an ErrorRecord; "$_" of an empty one prints
        # "System.Management.Automation.RemoteException", so take the message text instead.
        & $FilePath @ArgumentList 2>&1 |
            ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" } } |
            Where-Object { $_ -notmatch '^\s*[-\\|/]\s*$' -and $_ -notmatch $script:ProgressBarPattern } |
            ForEach-Object { Write-Host "      $_" -ForegroundColor DarkGray }
        return $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $eap
    }
}

function Get-NativeOutput {
    # Runs a native command quietly and returns its stdout lines (empty array on failure).
    param([Parameter(Mandatory = $true)][string]$FilePath, [string[]]$ArgumentList = @())
    $eap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $FilePath @ArgumentList 2>$null | ForEach-Object { "$_" }
        return $out
    } catch {
        return
    } finally {
        $ErrorActionPreference = $eap
    }
}

function Get-CommandPath([string]$Name) {
    $cmd = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return $null
}

function Get-ToolVersion([string]$Exe, [string[]]$ArgumentList = @('--version')) {
    foreach ($line in (Get-NativeOutput $Exe $ArgumentList)) {
        if ($line -match '(\d+\.\d+(?:\.\d+)?(?:-[0-9A-Za-z.]+)?)') { return $Matches[1] }
    }
    return ''
}

function ConvertTo-VersionObject([string]$Text) {
    if ($Text -match '(\d+)\.(\d+)(?:\.(\d+))?(?:\.(\d+))?') {
        $parts = @($Matches[1], $Matches[2], $Matches[3], $Matches[4]) | ForEach-Object { if ($_) { [int]$_ } else { 0 } }
        return New-Object System.Version($parts[0], $parts[1], $parts[2], $parts[3])
    }
    return $null
}

function Test-NewerVersion([string]$Latest, [string]$Current) {
    # True when $Latest is strictly newer than $Current; false when either is unknown.
    $l = ConvertTo-VersionObject $Latest
    $c = ConvertTo-VersionObject $Current
    if (-not $l -or -not $c) { return $false }
    return $l -gt $c
}

function Update-SessionPath {
    # Installers update the registry PATH, not this process: reload it so new tools are found.
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = (@($machine, $user) | Where-Object { $_ }) -join ';'
}

function Get-UserEnv([string]$Name) { [Environment]::GetEnvironmentVariable($Name, 'User') }

function Set-UserEnv([string]$Name, [string]$Value) {
    if ((Get-UserEnv $Name) -ne $Value) { [Environment]::SetEnvironmentVariable($Name, $Value, 'User') }
    Set-Item -Path "env:$Name" -Value $Value
}

function Remove-UserEnv([string]$Name) {
    if ($null -ne (Get-UserEnv $Name)) { [Environment]::SetEnvironmentVariable($Name, $null, 'User') }
    Remove-Item -Path "env:$Name" -ErrorAction SilentlyContinue
}

function Remove-UserPathEntry([string]$Dir) {
    $path = Get-UserEnv 'Path'
    if (-not $path) { return }
    $parts = @($path.Split(';'))
    $keep = @($parts | Where-Object { $_.TrimEnd('\') -ine $Dir.TrimEnd('\') })
    if ($keep.Count -ne $parts.Count) { [Environment]::SetEnvironmentVariable('Path', ($keep -join ';'), 'User') }
}

function Invoke-RemoteInstaller([string]$Url) {
    # Runs a vendor's "irm <url> | iex" installer in a child process so it cannot touch this session.
    $cmd = "[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; irm '$Url' | iex"
    $code = Invoke-Native 'powershell.exe' @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $cmd)
    Update-SessionPath
    return ($code -eq 0)
}

function Remove-PathSafe([string]$Path) {
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop }
}

function Get-PathSize([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return 0 }
    $item = Get-Item -LiteralPath $Path -Force
    if (-not $item.PSIsContainer) { return $item.Length }
    $sum = (Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
    if ($sum) { return [long]$sum }
    return 0
}

function Format-Size([long]$Bytes) {
    if ($Bytes -ge 1GB) { return '{0:N1} GB' -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return '{0:N1} MB' -f ($Bytes / 1MB) }
    if ($Bytes -ge 1KB) { return '{0:N0} KB' -f ($Bytes / 1KB) }
    return "$Bytes B"
}

# ---------------------------------------------------------------- winget

$script:WingetCommon = @('--accept-source-agreements', '--disable-interactivity')
# 0x8A15002B: no applicable update. 0x8A150061: already installed.
$script:WingetOkCodes = @(0, -1978335189, -1978335135)
# 0x8A150014: no installed package matches (installed outside winget).
$script:WingetNotFoundCode = -1978335212

function Test-Winget { [bool](Get-CommandPath 'winget') }

function Get-WingetLatestVersion([string]$Id) {
    foreach ($line in (Get-NativeOutput 'winget' (@('show', '--id', $Id, '-e') + $script:WingetCommon))) {
        if ($line -match '^\s*Version:\s*(\S+)') { return $Matches[1] }
    }
    return $null
}

function Install-WingetPackage([string]$Id) {
    $code = Invoke-Native 'winget' (@('install', '--id', $Id, '-e', '--silent', '--accept-package-agreements') + $script:WingetCommon)
    Update-SessionPath
    return ($script:WingetOkCodes -contains $code)
}

function Update-WingetPackage([string]$Id) {
    # Returns 'ok', 'notfound' (not managed by winget) or 'fail'.
    $code = Invoke-Native 'winget' (@('upgrade', '--id', $Id, '-e', '--silent', '--accept-package-agreements') + $script:WingetCommon)
    Update-SessionPath
    if ($script:WingetOkCodes -contains $code) { return 'ok' }
    if ($code -eq $script:WingetNotFoundCode) { return 'notfound' }
    return 'fail'
}

function Uninstall-WingetPackage([string]$Id) {
    # Returns 'ok', 'notfound' or 'fail'.
    $code = Invoke-Native 'winget' (@('uninstall', '--id', $Id, '-e', '--silent') + $script:WingetCommon)
    Update-SessionPath
    if ($code -eq 0) { return 'ok' }
    if ($code -eq $script:WingetNotFoundCode) { return 'notfound' }
    return 'fail'
}
