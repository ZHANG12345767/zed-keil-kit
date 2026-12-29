# verify.ps1 -- post-install checks for the Zed + Keil kit
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File verify.ps1
#   powershell ... -File verify.ps1 -ProjectDir "D:\zq\Firmware\...\AC88_..."   # also test CDB generation
#
# Exit codes: 0 all checks passed, 1 at least one check failed.

[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'Programs\zed-keil-kit'),
    [string]$ZedConfigDir = (Join-Path $env:APPDATA 'Zed'),
    [string]$ProjectDir = ''
)

$ErrorActionPreference = 'Continue'
$script:Failures = 0

function Check([string]$name, [scriptblock]$test) {
    try {
        $result = & $test
        if ($result -eq $true -or $result) {
            Write-Host ("  PASS  {0}" -f $name) -ForegroundColor Green
        }
        else {
            Write-Host ("  FAIL  {0}" -f $name) -ForegroundColor Red
            $script:Failures++
        }
    }
    catch {
        Write-Host ("  FAIL  {0}  ({1})" -f $name, $_.Exception.Message) -ForegroundColor Red
        $script:Failures++
    }
}

function Get-Jsonc([string]$path) {
    $t = Get-Content -LiteralPath $path -Raw -Encoding UTF8
    $sb = New-Object System.Text.StringBuilder
    $i = 0; $inStr = $false; $esc = $false
    while ($i -lt $t.Length) {
        $c = $t[$i]
        if ($inStr) {
            [void]$sb.Append($c)
            if ($esc) { $esc = $false }
            elseif ($c -eq '\') { $esc = $true }
            elseif ($c -eq '"') { $inStr = $false }
            $i++
        }
        elseif ($c -eq '"') { $inStr = $true; [void]$sb.Append($c); $i++ }
        elseif ($c -eq '/' -and ($i + 1) -lt $t.Length -and $t[$i + 1] -eq '/') {
            while ($i -lt $t.Length -and $t[$i] -ne "`n") { $i++ }
        }
        else { [void]$sb.Append($c); $i++ }
    }
    return ([regex]::Replace($sb.ToString(), ',(\s*[}\]])', '$1') | ConvertFrom-Json)
}

$state = $null
$statePath = Join-Path $InstallDir 'state\config.json'
$settingsPath = Join-Path $ZedConfigDir 'settings.json'
$keymapPath = Join-Path $ZedConfigDir 'keymap.json'
$clangdWrap = Join-Path $InstallDir 'bin\clangd-wrap.ps1'
$astyleWrap = Join-Path $InstallDir 'bin\astyle-wrap.ps1'
$ps = Join-Path $PSHOME 'powershell.exe'
if (-not (Test-Path -LiteralPath $ps)) { $ps = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' }

Write-Host "== Files ==" -ForegroundColor Cyan
Check "kit directory exists"            { Test-Path -LiteralPath $InstallDir }
Check "clangd-wrap.ps1 present"         { Test-Path -LiteralPath $clangdWrap }
Check "astyle-wrap.ps1 present"         { Test-Path -LiteralPath $astyleWrap }
Check "keil-project-info.ps1 present"   { Test-Path -LiteralPath (Join-Path $InstallDir 'bin\keil-project-info.ps1') }
Check "state\config.json present"       { Test-Path -LiteralPath $statePath }
if (Test-Path -LiteralPath $statePath) {
    $state = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
    Check "bundled clangd present"      { $state.clangd -and (Test-Path -LiteralPath $state.clangd) }
    Check "AStyle present"              { $state.astyle -and (Test-Path -LiteralPath $state.astyle) }
}

Write-Host "== clangd ==" -ForegroundColor Cyan
if ($state -and $state.clangd -and (Test-Path -LiteralPath $state.clangd)) {
    Check "clangd --version runs" {
        $v = & $state.clangd --version 2>&1
        ($v -join "`n") -match 'clangd version'
    }
}
Check "clangd-wrap starts clangd (non-Keil dir)" {
    $tmp = Join-Path $env:TEMP ('zed-keil-verify-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    try {
        Push-Location $tmp
        $out = & $ps -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $clangdWrap --version 2>&1
        Pop-Location
        ($out -join "`n") -match 'clangd version'
    }
    finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

Write-Host "== AStyle bridge ==" -ForegroundColor Cyan
Check "astyle-wrap formats stdin -> stdout" {
    $sample = "int main(void){`n`tif(x!=0){`nreturn x+1;`n}`n}"
    $out = $sample | & $ps -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $astyleWrap
    $text = (($out -join "`n") -replace "`r", "")
    $allman = $text -match '(?m)^\{\s*$'
    $spaced = $text -match 'if \(x != 0\)'
    $indented = $text -match '(?m)^ {8}return x \+ 1;'
    $allman -and $spaced -and $indented
}

Write-Host "== Zed settings ==" -ForegroundColor Cyan
Check "settings.json exists" { Test-Path -LiteralPath $settingsPath }
if (Test-Path -LiteralPath $settingsPath) {
    Check "settings.json parses as JSONC" {
        $s = Get-Jsonc $settingsPath
        $null -ne $s
    }
    $s = Get-Jsonc $settingsPath
    Check "lsp.clangd.binary.path points to the wrapper" {
        $s.lsp.clangd.binary.arguments -contains $clangdWrap
    }
    Check "languages.C.formatter uses the AStyle wrapper" {
        $s.languages.C.formatter.external.arguments -contains $astyleWrap
    }
    Check "ligatures disabled (buffer_font_features)" {
        $f = $s.buffer_font_features
        ($f.calt -eq $false) -and ($f.liga -eq $false)
    }
    Check "file_scan_exclusions covers Keil artifacts" {
        (@($s.file_scan_exclusions) -contains '**/Objects') -and (@($s.file_scan_exclusions) -contains '**/*.hex')
    }
}

Write-Host "== Zed keymap ==" -ForegroundColor Cyan
Check "keymap.json exists" { Test-Path -LiteralPath $keymapPath }
if (Test-Path -LiteralPath $keymapPath) {
    Check "Ctrl+Alt+F bound to editor::Format" {
        $k = @(Get-Jsonc $keymapPath)
        $hit = $false
        foreach ($b in $k) {
            $p = $b.bindings.PSObject.Properties['ctrl-alt-f']
            if ($p -and $p.Value -eq 'editor::Format') { $hit = $true }
        }
        $hit
    }
    Check "Ctrl+Alt+P bound to project info" {
        $k = @(Get-Jsonc $keymapPath)
        $hit = $false
        foreach ($b in $k) { if ($b.bindings.PSObject.Properties['ctrl-alt-p']) { $hit = $true } }
        $hit
    }
    Check "F7 bound to the Keil build task" {
        $k = @(Get-Jsonc $keymapPath)
        $hit = $false
        foreach ($b in $k) {
            $p = $b.bindings.PSObject.Properties['f7']
            if ($p) { $hit = $true }
        }
        $hit
    }
    Check "Alt+C bound to inline comment assist" {
        $k = @(Get-Jsonc $keymapPath)
        $hit = $false
        foreach ($b in $k) {
            $p = $b.bindings.PSObject.Properties['alt-c']
            if ($p) {
                $raw = ConvertTo-Json -InputObject $p.Value -Depth 20 -Compress
                if ($raw -match 'assistant::InlineAssist' -and $raw -match 'almost-embedded-c-style') { $hit = $true }
            }
        }
        $hit
    }
    Check "old Alt+A comment binding removed" {
        $k = @(Get-Jsonc $keymapPath)
        $old = $false
        foreach ($b in $k) {
            $p = $b.bindings.PSObject.Properties['alt-a']
            if ($p) {
                $raw = ConvertTo-Json -InputObject $p.Value -Depth 20 -Compress
                if ($raw -match 'assistant::InlineAssist' -and $raw -match 'almost-embedded-c-style') { $old = $true }
            }
        }
        -not $old
    }

    Check "old Alt+M comment binding removed" {
        $k = @(Get-Jsonc $keymapPath)
        $old = $false
        foreach ($b in $k) {
            $p = $b.bindings.PSObject.Properties['alt-m']
            if ($p) {
                $raw = ConvertTo-Json -InputObject $p.Value -Depth 20 -Compress
                if ($raw -match 'assistant::InlineAssist' -and $raw -match 'almost-embedded-c-style') { $old = $true }
            }
        }
        -not $old
    }

    Check "Alt+Q selects all then runs inline comment assist" {
        $k = @(Get-Jsonc $keymapPath)
        $hit = $false
        foreach ($b in $k) {
            $p = $b.bindings.PSObject.Properties['alt-q']
            if ($p) {
                $raw = ConvertTo-Json -InputObject $p.Value -Depth 20 -Compress
                if ($raw -match 'action::Sequence' -and $raw -match 'editor::SelectAll' -and $raw -match 'assistant::InlineAssist' -and $raw -match 'almost-embedded-c-style') { $hit = $true }
            }
        }
        $hit
    }
}
Check "almost-embedded-c-style skill installed" { Test-Path -LiteralPath (Join-Path $env:USERPROFILE '.agents\skills\almost-embedded-c-style\SKILL.md') }

Write-Host "== Zed tasks ==" -ForegroundColor Cyan
$tasksPath = Join-Path $ZedConfigDir 'tasks.json'
Check "tasks.json exists" { Test-Path -LiteralPath $tasksPath }
if (Test-Path -LiteralPath $tasksPath) {
    Check "Keil project-info task present" {
        $t = @(Get-Jsonc $tasksPath)
        @($t | Where-Object { [string]$_.label -eq 'Keil: 工程文件清单' }).Count -gt 0
    }
    Check "Keil build task present" {
        $t = @(Get-Jsonc $tasksPath)
        @($t | Where-Object { [string]$_.label -like 'Keil:*' }).Count -gt 0
    }
}

if ($ProjectDir) {
    Write-Host "== Keil project ($ProjectDir) ==" -ForegroundColor Cyan
    Check "project directory exists" { Test-Path -LiteralPath $ProjectDir }
    $cdb = Join-Path $ProjectDir 'compile_commands.json'
    if (Test-Path -LiteralPath $cdb) { Remove-Item -LiteralPath $cdb -Force }
    Check "compile_commands.json generated" {
        Push-Location $ProjectDir
        & $ps -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $clangdWrap --version 2>&1 | Out-Null
        Pop-Location
        Test-Path -LiteralPath $cdb
    }
    Check "compile_commands.json has entries" {
        (Get-Content -LiteralPath $cdb -Raw | ConvertFrom-Json).Count -gt 0
    }
    Check "cleanup script generated in project root" {
        Test-Path -LiteralPath (Join-Path $ProjectDir 'clean-zed-artifacts.cmd')
    }
}

Write-Host ""
if ($script:Failures -gt 0) {
    Write-Host "$($script:Failures) check(s) FAILED" -ForegroundColor Red
    exit 1
}
Write-Host "All checks passed." -ForegroundColor Green
exit 0