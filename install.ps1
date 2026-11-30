# UnityAIDevkit bootstrap.
#   irm https://raw.githubusercontent.com/ThanhDV143/UnityAIDevkit/main/install.ps1 | iex
# Downloads the latest version of the repository and opens the menu. Keep this file ASCII-only.

& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    if ($PSVersionTable.PSVersion -lt [version]'5.1') { throw 'UnityAIDevkit needs Windows PowerShell 5.1 or newer.' }
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $repo = 'ThanhDV143/UnityAIDevkit'
    $branch = 'main'
    $home_ = Join-Path $env:LOCALAPPDATA 'UnityAIDevkit'
    $app = Join-Path $home_ 'app'
    $stage = Join-Path $home_ ('stage-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $zip = "$stage.zip"

    New-Item -ItemType Directory -Path $home_ -Force | Out-Null
    Write-Host "Downloading UnityAIDevkit ($repo@$branch)..."
    try {
        Invoke-WebRequest -UseBasicParsing -Uri "https://codeload.github.com/$repo/zip/refs/heads/$branch" -OutFile $zip
        Expand-Archive -LiteralPath $zip -DestinationPath $stage -Force
        $root = Get-ChildItem -LiteralPath $stage -Directory | Select-Object -First 1
        if (Test-Path -LiteralPath $app) { Remove-Item -LiteralPath $app -Recurse -Force }
        Move-Item -LiteralPath $root.FullName -Destination $app
    } finally {
        if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    }

    $entry = Join-Path $app 'src\UnityAIDevkit.ps1'
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $entry
}
