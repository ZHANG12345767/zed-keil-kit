# astyle-wrap.ps1 -- External formatter bridge: Zed <-> Artistic Style
#
# Zed's "external" formatter sends the buffer text on stdin and reads the
# formatted text from stdout. AStyle only works on files, so this wrapper:
#   1. spools stdin to a temp .c file (raw bytes, no transcoding)
#   2. runs AStyle in place with the options used in Keil (ToolM)
#   3. writes the result back to stdout (raw bytes)
# CRLF line endings and UTF-8/GBK bytes are preserved untouched.
#
# Overrides:
#   $env:ZED_KEIL_ASTYLE   absolute path to AStyle.exe
#   state\config.json      {"clangd": "...", "astyle": "..."} written by install.ps1

$ErrorActionPreference = 'Continue'

$kitRoot    = Split-Path -Parent $PSScriptRoot
$configPath = Join-Path $kitRoot 'state\config.json'

function Resolve-Astyle {
    if ($env:ZED_KEIL_ASTYLE -and (Test-Path -LiteralPath $env:ZED_KEIL_ASTYLE)) { return $env:ZED_KEIL_ASTYLE }
    if (Test-Path -LiteralPath $configPath) {
        try {
            $cfg = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($cfg.astyle -and (Test-Path -LiteralPath $cfg.astyle)) { return $cfg.astyle }
        } catch { }
    }
    $candidates = @(
        'C:\Keil_v5\AStyle.exe',
        'C:\Keil\AStyle.exe',
        (Join-Path $env:ProgramFiles 'AStyle\bin\AStyle.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'AStyle\bin\AStyle.exe')
    )
    foreach ($c in $candidates) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    $cmd = Get-Command 'AStyle.exe' -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

$astyle = Resolve-Astyle

# Same options as the Keil "ToolM" entry:
#   -n !E -p -s4 -S -w -U --style=allman -H --pad-oper --pad-header --pad-comma
# (-n and !E are not needed here: Zed supplies content, temp file is deleted.)
$opts = @('-p', '-s4', '-S', '-w', '-U', '--style=allman', '-H',
          '--pad-oper', '--pad-header', '--pad-comma', '-n')

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('zed-astyle-' + [guid]::NewGuid().ToString('N') + '.c')

function Write-RawStdinTo([string]$path) {
    $stdin = [Console]::OpenStandardInput()
    $fs = [IO.File]::Create($path)
    try { $stdin.CopyTo($fs) } finally { $fs.Dispose() }
}

function Write-RawFileToStdout([string]$path) {
    $bytes = [IO.File]::ReadAllBytes($path)
    $stdout = [Console]::OpenStandardOutput()
    $stdout.Write($bytes, 0, $bytes.Length)
    $stdout.Flush()
}

try {
    Write-RawStdinTo $tmp

    if ($astyle -and (Test-Path -LiteralPath $astyle)) {
        & $astyle @opts $tmp 2>$null | Out-Null
    }

    # Fail safe: if AStyle is missing or failed, the original text is returned unchanged.
    Write-RawFileToStdout $tmp
}
catch {
    if (Test-Path -LiteralPath $tmp) { Write-RawFileToStdout $tmp }
}
finally {
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
}