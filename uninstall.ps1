# uninstall.ps1 -- revert the Zed + Keil kit
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File uninstall.ps1                 # restore newest backups, then delete the kit
#   powershell ... -File uninstall.ps1 -KeepFiles                                     # restore backups only
#   powershell ... -File uninstall.ps1 -KeepConfig                                    # delete kit only, leave Zed config alone

[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'Programs\zed-keil-kit'),
    [string]$ZedConfigDir = (Join-Path $env:APPDATA 'Zed'),
    [switch]$KeepFiles,
    [switch]$KeepConfig
)

$ErrorActionPreference = 'Continue'
$backupDir = Join-Path $InstallDir 'backup'

function Restore-Latest([string]$leaf, [string]$target) {
    $latest = Get-ChildItem -LiteralPath $backupDir -Filter ($leaf + '.*.bak') -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($latest) {
        Copy-Item -LiteralPath $latest.FullName -Destination $target -Force
        Write-Host "  restored $target from $($latest.Name)" -ForegroundColor Green
    }
    else {
        Write-Host "  no backup found for $leaf" -ForegroundColor Yellow
    }
}

if (-not $KeepConfig) {
    Write-Host "Restoring Zed configuration..." -ForegroundColor Cyan
    Restore-Latest 'settings.json' (Join-Path $ZedConfigDir 'settings.json')
    Restore-Latest 'keymap.json'   (Join-Path $ZedConfigDir 'keymap.json')
    Write-Host "  restart Zed to apply." -ForegroundColor DarkGray
}

if (-not $KeepFiles) {
    Write-Host "Removing $InstallDir ..." -ForegroundColor Cyan
    if (Test-Path -LiteralPath $InstallDir) {
        Remove-Item -LiteralPath $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "  removed" -ForegroundColor Green
    }
    Write-Host "Note: compile_commands.json and .cache\ were written into Keil project folders." -ForegroundColor Yellow
    Write-Host "      They do not affect Keil builds; delete them manually if you want a clean tree." -ForegroundColor DarkGray
}
exit 0