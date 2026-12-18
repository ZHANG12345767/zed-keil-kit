# clangd-wrap.ps1 -- Zed clangd launcher with automatic Keil compile-database generation
#
# Invoked by Zed as the "clangd" binary (see Zed settings -> lsp.clangd.binary.path).
# Before starting the real clangd it:
#   1. looks for a Keil .uvprojx in the current directory or one level below
#   2. regenerates <project-root>\compile_commands.json when missing or older than the .uvprojx
#   3. starts clangd, forwarding all arguments and stdio
#
# NOTE: this script owns clangd's stdio pipe. Never write to stdout here.
# All diagnostics go to %LOCALAPPDATA%\Zed\keil-kit.log
#
# Overrides:
#   $env:ZED_KEIL_CLANGD   absolute path to clangd.exe
#   state\config.json      {"clangd": "...", "astyle": "..."} written by install.ps1

$ErrorActionPreference = 'Continue'

$kitRoot    = Split-Path -Parent $PSScriptRoot
$configPath = Join-Path $kitRoot 'state\config.json'
$logFile    = Join-Path $env:LOCALAPPDATA 'Zed\keil-kit.log'

function Write-Log([string]$msg) {
    try {
        $dir = Split-Path -Parent $logFile
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        Add-Content -LiteralPath $logFile -Encoding UTF8 -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg) -ErrorAction Stop
    } catch { }
}

# ---- resolve clangd ----
$clangd = $env:ZED_KEIL_CLANGD
if (-not $clangd -and (Test-Path -LiteralPath $configPath)) {
    try {
        $cfg = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($cfg.clangd) { $clangd = $cfg.clangd }
    } catch { }
}
if (-not $clangd) {
    $bundled = Join-Path $kitRoot 'clangd\clangd_23.1.0\bin\clangd.exe'
    if (Test-Path -LiteralPath $bundled) { $clangd = $bundled }
}
if (-not $clangd) { $clangd = 'clangd' }

function New-CompileCommand([string]$src, [string[]]$includes, [string[]]$defines, [string]$cpu) {
    $parts = @('clang', '--target=arm-none-eabi', "-mcpu=$cpu", '-mthumb', '-std=gnu11', '-Wno-everything', '-ferror-limit=0')
    foreach ($d in $defines) {
        if ($d -match '=') { $parts += "-D$d" } else { $parts += "-D$d=1" }
    }
    foreach ($inc in $includes) {
        if (Test-Path -LiteralPath $inc) { $parts += "-I$inc" }
    }
    $parts += @('-c', $src, '-o', 'NUL')
    return (($parts | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' ')
}

function Write-CleanupScript([string]$projectRoot) {
    # Drops a double-clickable cleaner into the project root. It removes the
    # artifacts this kit writes (compile_commands.json, .cache) and then deletes
    # itself, so an uploaded source tree contains nothing of ours.
    $target = Join-Path $projectRoot 'clean-zed-artifacts.cmd'
    $body = @'
@echo off
setlocal EnableExtensions
title Clean Zed / clangd artifacts
cd /d "%~dp0"

echo.
echo   Clean Zed / clangd artifacts
echo   Folder: %CD%
echo.

set "FOUND=0"
if exist "compile_commands.json" set "FOUND=1"
if exist ".cache" set "FOUND=1"

if "%FOUND%"=="0" goto nothing

echo   Will delete:
if exist "compile_commands.json" echo     - compile_commands.json
if exist ".cache"                echo     - .cache\   (clangd index)
echo.
echo   Source code is NOT touched.
echo   Press Ctrl+C to cancel, deleting in 3 seconds...
ping -n 4 127.0.0.1 >nul

if exist "compile_commands.json" del /f /q "compile_commands.json" >nul 2>&1
if exist ".cache" rmdir /s /q ".cache" >nul 2>&1

echo.
if exist "compile_commands.json" (echo   FAILED : compile_commands.json) else (echo   removed: compile_commands.json)
if exist ".cache"                (echo   FAILED : .cache)                else (echo   removed: .cache)

:nothing
if "%FOUND%"=="0" echo   Nothing to clean. Source files untouched.
echo.
echo   Removing this cleanup script and closing...
timeout /t 2 /nobreak >nul >nul
(goto) 2>nul & del /f /q "%~f0" & exit /b
'@
    try {
        [IO.File]::WriteAllText($target, $body, (New-Object Text.ASCIIEncoding))
        Write-Log "  [clean] script: $target"
    }
    catch { Write-Log "  [err] cleanup script: $($_.Exception.Message)" }
}

function Invoke-KeilProject([string]$uvprojx) {
    $uvDir = Split-Path -Parent $uvprojx
    $projectRoot = Split-Path -Parent $uvDir
    $cdb = Join-Path $projectRoot 'compile_commands.json'

    $uvItem = Get-Item -LiteralPath $uvprojx
    if ((Test-Path -LiteralPath $cdb) -and ((Get-Item -LiteralPath $cdb).LastWriteTime -gt $uvItem.LastWriteTime)) {
        Write-Log "  [skip] up to date: $cdb"
        return
    }

    $doc = New-Object System.Xml.XmlDocument
    $doc.Load($uvprojx)

    $includes = @()
    foreach ($n in $doc.SelectNodes('//IncludePath')) {
        foreach ($p in ($n.InnerText -split ';')) {
            $p = $p.Trim()
            if ($p) {
                $full = [IO.Path]::GetFullPath((Join-Path $uvDir $p))
                if (Test-Path -LiteralPath $full) { $includes += $full }
            }
        }
    }
    $includes = @($includes | Select-Object -Unique)

    $defines = @()
    foreach ($n in $doc.SelectNodes('//Define')) {
        foreach ($d in ($n.InnerText -replace ',', ';' -split ';')) {
            $d = $d.Trim()
            if ($d) { $defines += $d }
        }
    }
    $defines = @($defines | Select-Object -Unique)

    $sources = @()
    foreach ($n in $doc.SelectNodes('//File/FilePath')) {
        $rel = $n.InnerText.Trim()
        if ($rel -and [IO.Path]::GetExtension($rel).ToLower() -eq '.c') {
            $sources += [IO.Path]::GetFullPath((Join-Path $uvDir $rel))
        }
    }
    $sources = @($sources | Select-Object -Unique)

    if ($sources.Count -eq 0) { Write-Log "  [skip] no C sources: $uvprojx"; return }

    $entries = foreach ($src in $sources) {
        [pscustomobject]@{
            directory = $projectRoot
            file      = $src
            command   = (New-CompileCommand $src $includes $defines 'cortex-m0')
        }
    }

    $json = ConvertTo-Json -InputObject @($entries) -Depth 4
    [IO.File]::WriteAllText($cdb, $json, (New-Object Text.UTF8Encoding($false)))
    Write-Log "  [ok] $uvprojx -> $cdb ($($sources.Count) sources, $($includes.Count) includes, defines=$($defines -join ','))"
}

# ---- main ----
$workdir = (Get-Location).Path
Write-Log "clangd start: cwd=$workdir clangd=$clangd args=$($args -join ' ')"

try {
    $uvprojx = @(Get-ChildItem -LiteralPath $workdir -Filter '*.uvprojx' -File -ErrorAction SilentlyContinue)
    if ($uvprojx.Count -eq 0) {
        foreach ($d in @(Get-ChildItem -LiteralPath $workdir -Directory -ErrorAction SilentlyContinue)) {
            $uvprojx += @(Get-ChildItem -LiteralPath $d.FullName -Filter '*.uvprojx' -File -ErrorAction SilentlyContinue)
        }
    }

    if ($uvprojx.Count -gt 0) {
        Write-Log "  found $($uvprojx.Count) Keil project(s)"
        foreach ($uv in $uvprojx) {
            try { Invoke-KeilProject $uv.FullName }
            catch { Write-Log "  [err] $($uv.FullName): $($_.Exception.Message)" }

            try {
                $root = Split-Path -Parent (Split-Path -Parent $uv.FullName)
                if ($root) { Write-CleanupScript $root }
            }
            catch { Write-Log "  [err] cleanup script for $($uv.FullName): $($_.Exception.Message)" }
        }
    } else {
        Write-Log "  no .uvprojx found, skipping"
    }
} catch {
    Write-Log "  [err] scan failed: $($_.Exception.Message)"
}

if (-not (Test-Path -LiteralPath $clangd) -and -not (Get-Command $clangd -ErrorAction SilentlyContinue)) {
    Write-Log "  [fatal] clangd not found: $clangd"
    exit 1
}

Write-Log "  starting clangd..."
& $clangd @args
exit $LASTEXITCODE