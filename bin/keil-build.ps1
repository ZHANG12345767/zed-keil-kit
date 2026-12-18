# keil-build.ps1 -- 在 Zed 里一键调用 Keil(UV4) 编译，并把错误整理成可点击的行
#
# 用法（通常由 Zed 任务调用，也可以直接在工程目录运行）：
#   powershell -NoProfile -ExecutionPolicy Bypass -File keil-build.ps1
#   ... -File keil-build.ps1 -Rebuild          # 全量重编译（UV4 -r）
#   ... -File keil-build.ps1 -Root "D:\proj"   # 指定工程根目录
#   ... -File keil-build.ps1 -Target "Modbus_SLK"
#
# 输出约定：每条错误/警告一行，格式为
#   <绝对路径>:<行号>: error: <消息>
# 便于终端识别并在编辑器里打开对应位置。
#
# 退出码：0 无错误；1 有警告；2 有错误；3 工程/工具链问题

[CmdletBinding()]
param(
    [string]$Root = (Get-Location).Path,
    [switch]$Rebuild,
    [string]$Target = '',
    [string]$Uv4 = ''
)

$ErrorActionPreference = 'Continue'

function Write-Info($msg) { Write-Host $msg -ForegroundColor DarkGray }
function Write-Head($msg) { Write-Host $msg -ForegroundColor Cyan }

# ---- 1. 定位 UV4.exe ----
if (-not $Uv4) {
    $candidates = @(
        'C:\Keil_v5\UV4\UV4.exe',
        'C:\Keil\UV4\UV4.exe',
        'D:\Keil_v5\UV4\UV4.exe',
        (Join-Path $env:ProgramFiles 'Keil_v5\UV4\UV4.exe')
    )
    foreach ($c in $candidates) { if (Test-Path -LiteralPath $c) { $Uv4 = $c; break } }
}
if (-not $Uv4 -or -not (Test-Path -LiteralPath $Uv4)) {
    Write-Host "找不到 UV4.exe，请用 -Uv4 指定路径" -ForegroundColor Red
    exit 3
}

# ---- 2. 定位 .uvprojx（当前目录或其一级子目录）----
$uvprojx = @(Get-ChildItem -LiteralPath $Root -Filter '*.uvprojx' -File -ErrorAction SilentlyContinue)
if ($uvprojx.Count -eq 0) {
    foreach ($d in @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue)) {
        $uvprojx += @(Get-ChildItem -LiteralPath $d.FullName -Filter '*.uvprojx' -File -ErrorAction SilentlyContinue)
    }
}
if ($uvprojx.Count -eq 0) {
    Write-Host "在 $Root 下没有找到 .uvprojx" -ForegroundColor Red
    exit 3
}
$proj = $uvprojx[0].FullName
$projDir = Split-Path -Parent $proj
if ($uvprojx.Count -gt 1) {
    Write-Info ("发现 {0} 个工程，使用第一个: {1}" -f $uvprojx.Count, $proj)
}

# ---- 3. 跑编译 ----
$log = Join-Path $env:TEMP ("keil-build-{0}.log" -f $uvprojx[0].BaseName)
$mode = if ($Rebuild) { '-r' } else { '-b' }
$argList = @($mode, "`"$proj`"", '-j0', '-o', "`"$log`"")
if ($Target) { $argList += @('-t', "`"$Target`"") }

Write-Head ("==> {0} {1}" -f $(if ($Rebuild) { '全量重编译' } else { '编译' }), $uvprojx[0].Name)
Write-Info ("    UV4: {0}" -f $Uv4)
Write-Info ("    日志: {0}" -f $log)

$sw = [Diagnostics.Stopwatch]::StartNew()
$proc = Start-Process -FilePath $Uv4 -ArgumentList $argList -Wait -PassThru
$sw.Stop()

if (-not (Test-Path -LiteralPath $log)) {
    Write-Host ("UV4 没有产生日志（退出码 {0}），可能是工程被占用或需要图形界面" -f $proc.ExitCode) -ForegroundColor Red
    exit 3
}

# ---- 4. 解析日志 ----
$errors = 0
$warnings = 0
$lines = Get-Content -LiteralPath $log -Encoding Default -ErrorAction SilentlyContinue

$diagPattern = '^(?<file>[^(]+)\((?<line>\d+)\):\s*(?<sev>fatal error|error|warning)\s*:\s*(?<msg>.*)$'
$linkPattern = '^(?<file>[^:]+):\s*(?<sev>Error|Warning):\s*(?<msg>.*)$'
$toolPattern = '^\*\*\*\s*(?<sev>Error|Warning|Fatal error)\s*:\s*(?<msg>.*)$'
$summaryPattern = '^(?<file>.+?)-\s*(?<e>\d+)\s*Error\(s\),\s*(?<w>\d+)\s*Warning\(s\)\.\s*$'

$out = New-Object System.Collections.Generic.List[string]
$rawErrors = New-Object System.Collections.Generic.List[string]
foreach ($line in $lines) {
    $m = [regex]::Match($line, $diagPattern)
    if ($m.Success) {
        $file = $m.Groups['file'].Value.Trim()
        if (-not [IO.Path]::IsPathRooted($file)) { $file = [IO.Path]::GetFullPath((Join-Path $projDir $file)) }
        $sev = $m.Groups['sev'].Value.ToLower()
        if ($sev -like '*error*') { $errors++ } else { $warnings++ }
        $out.Add(("{0}:{1}: {2}: {3}" -f $file, $m.Groups['line'].Value, $sev, $m.Groups['msg'].Value.Trim()))
        continue
    }
    $m = [regex]::Match($line, $linkPattern)
    if ($m.Success) {
        $file = $m.Groups['file'].Value.Trim()
        if (-not [IO.Path]::IsPathRooted($file)) { $file = [IO.Path]::GetFullPath((Join-Path $projDir $file)) }
        $sev = $m.Groups['sev'].Value.ToLower()
        if ($sev -like '*error*') { $errors++ } else { $warnings++ }
        $out.Add(("{0}: {1}: {2}" -f $file, $sev, $m.Groups['msg'].Value.Trim()))
        continue
    }
    # 工具级错误，例如 "*** Error: CreateProcess failed, Command: 'fromelf ...'"
    $m = [regex]::Match($line, $toolPattern)
    if ($m.Success) {
        $sev = $m.Groups['sev'].Value.ToLower()
        if ($sev -like '*error*') { $errors++; $rawErrors.Add($line.Trim()) }
        else { $warnings++ }
        $out.Add(("error: {0}" -f $m.Groups['msg'].Value.Trim()))
        continue
    }
    $m = [regex]::Match($line, $summaryPattern)
    if ($m.Success) {
        $errors = [int]$m.Groups['e'].Value
        $warnings = [int]$m.Groups['w'].Value
        continue
    }
    if ($line -match '(?i)\berror\b') { $rawErrors.Add($line.Trim()) }
}

# 兜底：日志说有问题，但没解析出可定位的诊断时，把原始错误行打出来
if ($out.Count -eq 0 -and $errors -gt 0 -and $rawErrors.Count -gt 0) {
    foreach ($r in $rawErrors) { $out.Add(("error: {0}" -f $r)) }
}

# ---- 5. 输出 ----
Write-Host ""
if ($out.Count -gt 0) {
    Write-Head "==> 诊断信息"
    $out | ForEach-Object { Write-Host $_ }
    Write-Host ""
}

Write-Head "==> 结果"
Write-Host ("    错误 {0} 个 / 警告 {1} 个    耗时 {2:N1}s    UV4 退出码 {3}" -f $errors, $warnings, $sw.Elapsed.TotalSeconds, $proc.ExitCode)
Write-Info ("    完整日志: {0}" -f $log)

if ($errors -gt 0) { exit 2 }
if ($warnings -gt 0) { exit 1 }
if ($proc.ExitCode -ne 0 -and $proc.ExitCode -ne 1 -and $proc.ExitCode -ne 2 -and $proc.ExitCode -ne 3) { exit 3 }
exit 0