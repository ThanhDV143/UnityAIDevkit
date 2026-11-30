# Console UI: rules, single-key input, Y/N prompts, checkbox lists. Keep this file ASCII-only.

$script:RuleWidth = 62

function Write-Rule { Write-Host (' ' + ('_' * $script:RuleWidth)) -ForegroundColor DarkGray }
function Write-ShortRule { Write-Host ('   ' + ('_' * 46)) -ForegroundColor DarkGray }

function Read-Key([string[]]$Allowed) {
    # Waits for one of the allowed keys (upper-case chars, or 'ENTER' / 'ESC'); returns it.
    while ($true) {
        $k = [Console]::ReadKey($true)
        if ($k.Key -eq [ConsoleKey]::Enter) { $c = 'ENTER' }
        elseif ($k.Key -eq [ConsoleKey]::Escape) { $c = 'ESC' }
        else { $c = ([string]$k.KeyChar).ToUpperInvariant() }
        if ($Allowed -contains $c) { return $c }
    }
}

function Read-YesNo([string]$Prompt) {
    Write-Host ''
    Write-Host "   $Prompt [Y/N] : " -NoNewline -ForegroundColor Yellow
    $k = Read-Key @('Y', 'N')
    Write-Host $k
    return ($k -eq 'Y')
}

function Read-Choice([string]$Prompt, [string[]]$Keys) {
    Write-Host "   $Prompt [$($Keys -join ',')] : " -NoNewline -ForegroundColor Yellow
    $k = Read-Key $Keys
    Write-Host $k
    return $k
}

function Wait-AnyKey {
    Write-Host ''
    Write-Host '   Press any key to return...' -ForegroundColor DarkGray
    [void][Console]::ReadKey($true)
}

function Get-StateColor([string]$State) {
    switch ($State) {
        'OK' { return 'Green' }
        'Missing' { return 'DarkGray' }
        'Residual' { return 'Yellow' }
        'Outdated' { return 'Yellow' }
        'Fail' { return 'Red' }
        default { return 'Gray' }
    }
}

function Get-StateLabel([string]$State) {
    switch ($State) {
        'OK' { return '[ OK ]' }
        'Missing' { return '[ -- ]' }
        'Residual' { return '[RESID]' }
        'Outdated' { return '[ OLD]' }
        'NotApplicable' { return '[ n/a]' }
        default { return "[$State]" }
    }
}

function Write-StatusCell([string]$Name, $Status) {
    # One "Name [ OK ] 1.2.3" cell of the status header, without a line break.
    Write-Host ('   ' + $Name.PadRight(13)) -NoNewline
    Write-Host (Get-StateLabel $Status.State).PadRight(8) -NoNewline -ForegroundColor (Get-StateColor $Status.State)
    Write-Host ([string]$Status.Version).PadRight(10) -NoNewline
}

function Select-Items {
    # Checkbox list. $Items: array of @{ Key; Label; Selected }. Returns the selected keys, or $null on back.
    param([string]$Title, [object[]]$Items, [string]$Hint = '')
    $sel = @{}
    foreach ($i in $Items) { $sel[$i.Key] = [bool]$i.Selected }
    $digits = @()
    for ($n = 1; $n -le $Items.Count; $n++) { $digits += [string]$n }
    while ($true) {
        Clear-Host
        Write-Rule
        Write-Host ''
        Write-Host "   $Title" -ForegroundColor White
        if ($Hint) { Write-Host "   $Hint" -ForegroundColor DarkGray }
        Write-Host ''
        for ($n = 0; $n -lt $Items.Count; $n++) {
            $it = $Items[$n]
            if ($sel[$it.Key]) { $mark = '[x]'; $color = 'White' } else { $mark = '[ ]'; $color = 'DarkGray' }
            Write-Host ("   $mark $($n + 1). $($it.Label)") -ForegroundColor $color
        }
        Write-Rule
        Write-Host ''
        Write-Host '   [1-9] toggle   [A] all   [N] none   [Enter] continue   [0] back' -ForegroundColor DarkGray
        $k = Read-Key ($digits + @('A', 'N', 'ENTER', '0', 'ESC'))
        switch ($k) {
            'A' { foreach ($i in $Items) { $sel[$i.Key] = $true } }
            'N' { foreach ($i in $Items) { $sel[$i.Key] = $false } }
            '0' { return $null }
            'ESC' { return $null }
            'ENTER' { return , @($Items | Where-Object { $sel[$_.Key] } | ForEach-Object { $_.Key }) }
            default { $key = $Items[[int]$k - 1].Key; $sel[$key] = -not $sel[$key] }
        }
    }
}
