param(
    [string]$WowAddOnsPath = 'C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns',
    [switch]$PullFromWow,
    [switch]$Install
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$addonName = 'DualBoxHelper'
$wowAddonDir = Join-Path $WowAddOnsPath $addonName

$addonFiles = @(
    'DualBoxHelper.toc',
    'Core.lua',
    'Comm.lua',
    'ProfSync.lua',
    'BagSync.lua',
    'BankSync.lua',
    'GearSync.lua',
    'QuestSync.lua',
    'BagOverlay.lua',
    'TradeHelper.lua',
    'UI.lua'
)

if ($PullFromWow) {
    foreach ($file in $addonFiles) {
        Copy-Item -LiteralPath (Join-Path $wowAddonDir $file) -Destination (Join-Path $repoRoot $file) -Force
    }
    Write-Output "Synced addon files from $wowAddonDir"
}

$tocPath = Join-Path $repoRoot 'DualBoxHelper.toc'
$version = ((Get-Content -LiteralPath $tocPath | Where-Object { $_ -match '^## Version:' }) -replace '^## Version:\s*', '').Trim()

$distDir = Join-Path $repoRoot 'dist'
$stageRoot = Join-Path $distDir $addonName
if (Test-Path -LiteralPath $stageRoot) {
    Remove-Item -LiteralPath $stageRoot -Recurse -Force
}
New-Item -ItemType Directory -Force -Path $stageRoot | Out-Null

foreach ($file in ($addonFiles + @('README.md', 'CHANGELOG.md', 'LICENSE'))) {
    $src = Join-Path $repoRoot $file
    if (Test-Path -LiteralPath $src) {
        Copy-Item -LiteralPath $src -Destination (Join-Path $stageRoot $file) -Force
    }
}

$zipPath = Join-Path $distDir "$addonName-$version.zip"
if (Test-Path -LiteralPath $zipPath) {
    Remove-Item -LiteralPath $zipPath -Force
}
Compress-Archive -LiteralPath $stageRoot -DestinationPath $zipPath -Force
Remove-Item -LiteralPath $stageRoot -Recurse -Force
Write-Output "Packaged $zipPath"

if ($Install) {
    New-Item -ItemType Directory -Force -Path $wowAddonDir | Out-Null
    foreach ($file in $addonFiles) {
        Copy-Item -LiteralPath (Join-Path $repoRoot $file) -Destination (Join-Path $wowAddonDir $file) -Force
    }
    Write-Output "Installed to $wowAddonDir"
}
