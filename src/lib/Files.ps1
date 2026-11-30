# File helpers: UTF-8 without BOM, backups, JSON, marker blocks, GitHub downloads.
# Keep this file ASCII-only.

Add-Type -AssemblyName System.Web.Extensions
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Read-TextFile([string]$Path) {
    if (Test-Path -LiteralPath $Path -PathType Leaf) { return [IO.File]::ReadAllText($Path) }
    return $null
}

function Write-TextFile([string]$Path, [string]$Text) {
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllText($Path, $Text, $script:Utf8NoBom)
}

function Backup-File([string]$Path) {
    # Copies a file into this run's backup folder once, before the first change.
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    $dir = Join-Path $script:UnityAIDevkitHome "backups\$script:RunStamp"
    $full = [IO.Path]::GetFullPath($Path)
    if ($full.StartsWith($script:UserHome + '\', [StringComparison]::OrdinalIgnoreCase)) { $full = $full.Substring($script:UserHome.Length + 1) }
    $name = ($full -replace '[:\\/]+', '_').Trim('_')
    if ($name.Length -gt 120) { $name = $name.Substring($name.Length - 120) }   # stay under MAX_PATH
    $dest = Join-Path $dir $name
    if (Test-Path -LiteralPath $dest) { return }
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Copy-Item -LiteralPath $Path -Destination $dest -Force
}

# ---------------------------------------------------------------- JSON
# JavaScriptSerializer keeps keys case-sensitive. ConvertFrom-Json on PS 5.1 fails on files such as
# ~/.claude.json, which can hold keys that differ only by case ("D:/x" and "d:/x").

function ConvertFrom-JsonText([string]$Text) {
    $serializer = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $serializer.MaxJsonLength = [int]::MaxValue
    $serializer.RecursionLimit = 256
    return , $serializer.DeserializeObject($Text)
}

function New-JsonObject { return , (New-Object 'System.Collections.Generic.Dictionary[string,object]') }

function Read-JsonFile([string]$Path) {
    # Returns a dictionary; a missing or empty file gives an empty one. Throws on invalid JSON.
    $text = Read-TextFile $Path
    if ([string]::IsNullOrWhiteSpace($text)) { return , (New-JsonObject) }
    try { $obj = ConvertFrom-JsonText $text } catch { throw "Invalid JSON in ${Path}: $($_.Exception.Message)" }
    if ($obj -isnot [System.Collections.IDictionary]) { throw "Unexpected JSON in ${Path}: top level is not an object." }
    return , $obj
}

function Get-JsonValue($Object, [string[]]$Keys) {
    # Walks nested dictionaries; returns $null when any key is missing.
    $cur = $Object
    foreach ($k in $Keys) {
        if ($cur -isnot [System.Collections.IDictionary] -or -not $cur.ContainsKey($k)) { return $null }
        $cur = $cur[$k]
    }
    return , $cur
}

function Get-JsonChild($Object, [string]$Key) {
    # Returns the child dictionary under $Key, creating it when missing.
    if (-not $Object.ContainsKey($Key) -or $Object[$Key] -isnot [System.Collections.IDictionary]) {
        $Object[$Key] = New-JsonObject
    }
    return , $Object[$Key]
}

function ConvertTo-JsonString([string]$Value) {
    $s = $Value.Replace('\', '\\').Replace('"', '\"').Replace("`r", '\r').Replace("`n", '\n').Replace("`t", '\t')
    $s = [regex]::Replace($s, '[\x00-\x1f]', { param($m) '\u{0:x4}' -f [int][char]$m.Value })
    return '"' + $s + '"'
}

function ConvertTo-JsonText($Value, [int]$Indent = 0) {
    # Pretty printer (2 spaces) that keeps key order and never truncates depth.
    $pad = '  ' * ($Indent + 1)
    $end = '  ' * $Indent
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [string]) { return ConvertTo-JsonString $Value }
    if ($Value -is [bool]) { if ($Value) { return 'true' } else { return 'false' } }
    if ($Value -is [System.Collections.IDictionary]) {
        if ($Value.Count -eq 0) { return '{}' }
        $items = foreach ($k in $Value.Keys) { $pad + (ConvertTo-JsonString ([string]$k)) + ': ' + (ConvertTo-JsonText $Value[$k] ($Indent + 1)) }
        return "{`n" + ($items -join ",`n") + "`n$end}"
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        $arr = @($Value)
        if ($arr.Count -eq 0) { return '[]' }
        $items = foreach ($v in $arr) { $pad + (ConvertTo-JsonText $v ($Indent + 1)) }
        return "[`n" + ($items -join ",`n") + "`n$end]"
    }
    return [Convert]::ToString($Value, [Globalization.CultureInfo]::InvariantCulture)
}

function Write-JsonFile([string]$Path, $Object) {
    Backup-File $Path
    Write-TextFile $Path ((ConvertTo-JsonText $Object) + "`n")
}

# ---------------------------------------------------------------- marker blocks

function Get-NewLine([string]$Text) { if ($Text -and $Text.Contains("`r`n")) { return "`r`n" } return "`n" }

function ConvertTo-NewLine([string]$Text, [string]$NewLine) { return ($Text -replace "`r`n", "`n") -replace "`n", $NewLine }

function Get-MarkerPattern([string]$Name) {
    return '(?s)' + [regex]::Escape("<!-- ${Name}_START -->") + '.*?' + [regex]::Escape("<!-- ${Name}_END -->")
}

function Get-MarkedBlockState([string]$Path, [string]$Name, [string]$Content) {
    # Returns OK, Outdated or Missing.
    $text = Read-TextFile $Path
    if (-not $text) { return 'Missing' }
    $m = [regex]::Match($text, (Get-MarkerPattern $Name))
    if (-not $m.Success) { return 'Missing' }
    $inner = $m.Value -replace '^<!-- [A-Z]+_START -->', '' -replace '<!-- [A-Z]+_END -->$', ''
    if ((($inner -replace "`r`n", "`n").Trim()) -eq (($Content -replace "`r`n", "`n").Trim())) { return 'OK' }
    return 'Outdated'
}

function Set-MarkedBlock([string]$Path, [string]$Name, [string]$Content) {
    # Writes $Content between <!-- NAME_START/END --> markers; text outside the block is kept.
    # When the file has no block yet but already contains $Content verbatim, that copy is replaced.
    # Returns 'updated' or 'unchanged'.
    $text = Read-TextFile $Path
    if ($null -eq $text) { $text = '' }
    $nl = Get-NewLine $text
    $body = ConvertTo-NewLine ($Content.Trim()) $nl
    $block = "<!-- ${Name}_START -->$nl$body$nl<!-- ${Name}_END -->"
    $pattern = Get-MarkerPattern $Name
    if ([regex]::IsMatch($text, $pattern)) {
        $new = [regex]::Replace($text, $pattern, [System.Text.RegularExpressions.MatchEvaluator] { param($m) $block })
    } else {
        $rest = $text
        if ($rest.Contains($body)) { $rest = $rest.Replace($body, '') }
        $rest = [regex]::Replace($rest, "($([regex]::Escape($nl))){3,}", "$nl$nl").TrimEnd()
        if ($rest) { $new = $rest + $nl + $nl + $block + $nl } else { $new = $block + $nl }
    }
    if ($new -ceq $text) { return 'unchanged' }
    Backup-File $Path
    Write-TextFile $Path $new
    return 'updated'
}

function Remove-MarkedBlock([string]$Path, [string]$Name) {
    $text = Read-TextFile $Path
    if (-not $text) { return 'unchanged' }
    $pattern = Get-MarkerPattern $Name
    if (-not [regex]::IsMatch($text, $pattern)) { return 'unchanged' }
    $nl = Get-NewLine $text
    $new = [regex]::Replace($text, $pattern, '')
    $new = [regex]::Replace($new, "($([regex]::Escape($nl))){3,}", "$nl$nl").Trim()
    if ($new) { $new += $nl }
    Backup-File $Path
    Write-TextFile $Path $new
    return 'updated'
}

# ---------------------------------------------------------------- GitHub downloads

function Invoke-Download([string]$Url, [string]$OutFile) {
    $pp = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'   # the PS 5.1 progress bar makes downloads very slow
    try { Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $OutFile -Headers @{ 'User-Agent' = 'UnityAIDevkit' } }
    finally { $ProgressPreference = $pp }
}

function New-TempDir([string]$Name) {
    $dir = Join-Path $script:UnityAIDevkitHome "tmp\$Name"
    Remove-PathSafe $dir
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    return $dir
}

function Save-GitHubZip([string]$Repo, [string]$Ref) {
    # Downloads and extracts a branch archive; returns the extracted repository root.
    $dir = New-TempDir (($Repo -replace '/', '_') + "-$Ref")
    $zip = "$dir.zip"
    Invoke-Download "https://codeload.github.com/$Repo/zip/refs/heads/$Ref" $zip
    Expand-Archive -LiteralPath $zip -DestinationPath $dir -Force
    Remove-Item -LiteralPath $zip -Force
    return (Get-ChildItem -LiteralPath $dir -Directory | Select-Object -First 1).FullName
}

function Save-GitHubFolder([string]$Repo, [string]$Ref, [string]$Folder) {
    # Downloads one folder of a repository (git tree API + raw files) into a temp dir; returns that dir.
    $dir = New-TempDir (($Repo -replace '/', '_') + '-' + ($Folder -replace '[/.]', '_'))
    $pp = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        $tree = Invoke-RestMethod -UseBasicParsing -Uri "https://api.github.com/repos/$Repo/git/trees/${Ref}?recursive=1" -Headers @{ 'User-Agent' = 'UnityAIDevkit' }
    } finally { $ProgressPreference = $pp }
    $prefix = $Folder.TrimEnd('/') + '/'
    $files = @($tree.tree | Where-Object { $_.type -eq 'blob' -and $_.path.StartsWith($prefix) })
    if ($files.Count -eq 0) { throw "Folder '$Folder' not found in $Repo@$Ref." }
    foreach ($f in $files) {
        $dest = Join-Path $dir ($f.path.Substring($prefix.Length) -replace '/', '\')
        $parent = Split-Path -Parent $dest
        if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        Invoke-Download "https://raw.githubusercontent.com/$Repo/$Ref/$($f.path)" $dest
    }
    return $dir
}

function Copy-MarkedDir([string]$Source, [string]$Destination) {
    # Replaces $Destination with a copy of $Source and tags it with an .UnityAIDevkit marker file.
    Remove-PathSafe $Destination
    $parent = Split-Path -Parent $Destination
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    Copy-Item -LiteralPath $Source -Destination $Destination -Recurse -Force
    Write-TextFile (Join-Path $Destination '.UnityAIDevkit') "Installed by UnityAIDevkit. Removed by its uninstaller.`n"
}

function Get-MarkedDirs([string]$Root) {
    if (-not (Test-Path -LiteralPath $Root)) { return }
    Get-ChildItem -LiteralPath $Root -Directory -Force | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName '.UnityAIDevkit') }
}
