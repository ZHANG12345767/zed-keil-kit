# keil-project-info.ps1 -- 读取 Keil 工程配置，列出"工程实际使用了哪些文件"
#
# 用法：
#   powershell -NoProfile -ExecutionPolicy Bypass -File keil-project-info.ps1
#   ... -File keil-project-info.ps1 -Root "D:\proj"          # 指定工程根
#   ... -File keil-project-info.ps1 -Includes                 # 额外做头文件包含分析
#   ... -File keil-project-info.ps1 -Markdown -OutFile report.md
#
# 输出内容：
#   1. 工程/目标/器件信息
#   2. 按 Group 列出工程包含的文件（类型、是否存在）
#   3. 统计：工程文件数 vs 磁盘源码数；磁盘上存在但未加入工程的文件
#   4. Include 路径与宏定义
#   5. (-Includes) 头文件实际被哪些文件包含、哪些从未被包含
#
# 退出码：0 正常；1 找不到 .uvprojx

[CmdletBinding()]
param(
    [string]$Root = (Get-Location).Path,
    [string]$Project = '',
    [switch]$Includes,
    [switch]$Markdown,
    [string]$OutFile = ''
)

$ErrorActionPreference = 'Continue'

# Keil FileType 编码 -> 可读类型
$FileTypeMap = @{
    '1' = 'C'
    '2' = 'ASM'
    '3' = 'OBJ'
    '4' = 'LIB'
    '5' = 'TXT'
    '6' = 'TXT'
    '7' = 'LIB'
    '8' = 'C++'
}

$ExcludeDirs = @('\Objects\', '\Listings\', '\bin\', '\.cache\', '\.git\', '\DebugConfig\', '\Output\')

function Get-RelPath([string]$base, [string]$full) {
    try {
        $b = (Resolve-Path -LiteralPath $base).Path
        $f = [IO.Path]::GetFullPath($full)
        if ($f.StartsWith($b, [StringComparison]::OrdinalIgnoreCase)) {
            return $f.Substring($b.Length).TrimStart('\', '/')
        }
        return $f
    }
    catch { return $full }
}

function Test-Excluded([string]$path) {
    foreach ($d in $ExcludeDirs) {
        if ($path.IndexOf($d, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    }
    return $false
}

# ---------- 1. 定位工程 ----------
if ($Project -and (Test-Path -LiteralPath $Project)) {
    $uvprojx = (Resolve-Path -LiteralPath $Project).Path
}
else {
    $found = @(Get-ChildItem -LiteralPath $Root -Filter '*.uvprojx' -File -ErrorAction SilentlyContinue)
    if ($found.Count -eq 0) {
        foreach ($d in @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue)) {
            $found += @(Get-ChildItem -LiteralPath $d.FullName -Filter '*.uvprojx' -File -ErrorAction SilentlyContinue)
        }
    }
    if ($found.Count -eq 0) {
        Write-Host "在 $Root 下没有找到 .uvprojx" -ForegroundColor Red
        exit 1
    }
    $uvprojx = $found[0].FullName
}

$projDir = Split-Path -Parent $uvprojx          # 例: ...\AC88_...\Project
$projRoot = Split-Path -Parent $projDir         # 例: ...\AC88_...

$doc = New-Object System.Xml.XmlDocument
$doc.Load($uvprojx)

$targets = @($doc.SelectNodes('//Target/TargetName') | ForEach-Object { $_.InnerText })
$device = ''
$cpu = ''
$devNode = $doc.SelectSingleNode('//Device')
if ($devNode) { $device = $devNode.InnerText.Trim() }
$cpuNode = $doc.SelectSingleNode('//Cpu')
if ($cpuNode) { $cpu = $cpuNode.InnerText.Trim() }

# ---------- 2. 解析文件列表 ----------
$groups = @()
$projectFiles = New-Object System.Collections.Generic.List[object]

foreach ($g in @($doc.SelectNodes('//Group'))) {
    $gname = ''
    $gn = $g.SelectSingleNode('GroupName')
    if ($gn) { $gname = $gn.InnerText.Trim() }
    $items = @()
    foreach ($f in @($g.SelectNodes('Files/File'))) {
        $fpNode = $f.SelectSingleNode('FilePath')
        if (-not $fpNode) { continue }
        $rel = $fpNode.InnerText.Trim()
        $typeNode = $f.SelectSingleNode('FileType')
        $ftype = if ($typeNode) { $typeNode.InnerText.Trim() } else { '' }
        $abs = [IO.Path]::GetFullPath((Join-Path $projDir $rel))
        $exists = Test-Path -LiteralPath $abs
        $typeName = if ($FileTypeMap.ContainsKey($ftype)) { $FileTypeMap[$ftype] } else { "T$ftype" }
        $item = [pscustomobject]@{
            Group    = $gname
            RelPath  = (Get-RelPath $projRoot $abs)
            FullPath = $abs
            Type     = $typeName
            FileType = $ftype
            Exists   = $exists
        }
        $items += $item
        $projectFiles.Add($item)
    }
    $groups += [pscustomobject]@{ Name = $gname; Files = $items }
}

# ---------- 3. Include 路径 / 宏 ----------
$includePaths = @()
foreach ($n in @($doc.SelectNodes('//IncludePath'))) {
    $raw = $n.InnerText.Trim()
    if (-not $raw) { continue }
    foreach ($p in ($raw -split ';')) {
        $p = $p.Trim()
        if (-not $p) { continue }
        $abs = [IO.Path]::GetFullPath((Join-Path $projDir $p))
        if ($includePaths -notcontains $abs) { $includePaths += $abs }
    }
}

$defines = @()
foreach ($n in @($doc.SelectNodes('//Define'))) {
    $raw = $n.InnerText.Trim()
    if (-not $raw) { continue }
    foreach ($d in ($raw -replace ',', ';' -split ';')) {
        $d = $d.Trim()
        if ($d -and $defines -notcontains $d) { $defines += $d }
    }
}

# ---------- 4. 磁盘源码 vs 工程文件 ----------
$projectAbs = @($projectFiles | ForEach-Object { $_.FullPath })
$diskSources = @(Get-ChildItem -LiteralPath $projRoot -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -in @('.c', '.s', '.asm') -and -not (Test-Excluded $_.FullName) })
$diskHeaders = @(Get-ChildItem -LiteralPath $projRoot -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -in @('.h', '.hpp') -and -not (Test-Excluded $_.FullName) })

$unusedSources = @($diskSources | Where-Object { $projectAbs -notcontains $_.FullName })

# ---------- 5. 头文件包含分析 ----------
$headerUsers = @{}     # headerAbs -> list of includers
$usedHeaders = @{}
$includeRegex = [regex]'^\s*#\s*include\s+[<"]([^>"]+)[>"]'

function Resolve-Include([string]$name, [string]$fromDir, [string[]]$incDirs, [bool]$quoted) {
    if ($quoted) {
        $candidate = [IO.Path]::GetFullPath((Join-Path $fromDir $name))
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    foreach ($d in $incDirs) {
        $candidate = [IO.Path]::GetFullPath((Join-Path $d $name))
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    return $null
}

if ($Includes) {
    $visited = @{}
    $queue = New-Object System.Collections.Generic.Queue[object]
    foreach ($pf in $projectFiles) {
        if ($pf.Exists -and $pf.Type -in @('C', 'C++')) {
            $queue.Enqueue([pscustomobject]@{ File = $pf.FullPath; From = '(project)' })
        }
    }

    while ($queue.Count -gt 0) {
        $cur = $queue.Dequeue()
        $file = [string]$cur.File
        if ($visited.ContainsKey($file)) { continue }
        $visited[$file] = $true
        $dir = Split-Path -Parent $file
        $lines = @()
        try { $lines = Get-Content -LiteralPath $file -ErrorAction Stop } catch { continue }
        foreach ($line in $lines) {
            $m = $includeRegex.Match($line)
            if (-not $m.Success) { continue }
            $name = $m.Groups[1].Value
            $quoted = $line.Contains('"')
            $resolved = Resolve-Include $name $dir $includePaths $quoted
            if (-not $resolved) { continue }
            if (-not $usedHeaders.ContainsKey($resolved)) { $usedHeaders[$resolved] = $true }
            if (-not $headerUsers.ContainsKey($resolved)) { $headerUsers[$resolved] = New-Object System.Collections.Generic.HashSet[string] }
            [void]$headerUsers[$resolved].Add((Get-RelPath $projRoot $file))
            if (-not $visited.ContainsKey($resolved)) {
                $queue.Enqueue([pscustomobject]@{ File = $resolved; From = $file })
            }
        }
    }
}

$unusedHeaders = @($diskHeaders | Where-Object { -not $usedHeaders.ContainsKey($_.FullName) })

# ---------- 6. 输出 ----------
$sb = New-Object System.Text.StringBuilder
function Out-Line([string]$text = '') {
    if ($Markdown) { [void]$sb.AppendLine($text) } else { Write-Host $text }
}

if ($Markdown) {
    Out-Line "# Keil 工程文件清单"
    Out-Line ""
    Out-Line "> 由 ``keil-project-info.ps1`` 生成 · $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
    Out-Line ""
    Out-Line "| 项 | 值 |"
    Out-Line "|---|---|"
    Out-Line "| 工程 | ``$(Get-RelPath $projRoot $uvprojx)`` |"
    Out-Line "| Target | $(($targets -join ', ')) |"
    Out-Line "| 器件 | $device |"
    Out-Line "| CPU | $($cpu -replace '\|','/') |"
    Out-Line ""
}
else {
    Write-Host ""
    Write-Host "==> 工程: $uvprojx" -ForegroundColor Cyan
    Write-Host "    Target: $($targets -join ', ')"
    Write-Host "    器件  : $device"
    if ($cpu) { Write-Host "    CPU   : $cpu" }
    Write-Host ""
}

# 按 Group 列文件
if ($Markdown) {
    foreach ($g in $groups) {
        if ($g.Files.Count -eq 0) { continue }
        Out-Line "## $($g.Name)（$($g.Files.Count)）"
        Out-Line ""
        Out-Line "| 文件 | 类型 | 存在 |"
        Out-Line "|---|---|---|"
        foreach ($f in $g.Files) {
            Out-Line ("| ``{0}`` | {1} | {2} |" -f $f.RelPath, $f.Type, $(if ($f.Exists) { '✅' } else { '❌ 缺失' }))
        }
        Out-Line ""
    }
}
else {
    Write-Host "==> 工程包含的文件（$($projectFiles.Count)）" -ForegroundColor Cyan
    foreach ($g in $groups) {
        if ($g.Files.Count -eq 0) { continue }
        Write-Host ("  [{0}] {1} 个" -f $g.Name, $g.Files.Count) -ForegroundColor Yellow
        foreach ($f in $g.Files) {
            $flag = if ($f.Exists) { '   ' } else { ' ! ' }
            $color = if ($f.Exists) { 'Gray' } else { 'Red' }
            Write-Host ("   {0}{1,-62} {2}" -f $flag, $f.RelPath, $f.Type) -ForegroundColor $color
        }
    }
    Write-Host ""
}

# 统计
$byType = $projectFiles | Group-Object Type | ForEach-Object { "$($_.Name) $($_.Count)" }
$missing = @($projectFiles | Where-Object { -not $_.Exists })

if ($Markdown) {
    Out-Line "## 统计"
    Out-Line ""
    Out-Line "| 指标 | 数量 |"
    Out-Line "|---|---|"
    Out-Line "| 工程包含文件 | $($projectFiles.Count)（$(($byType -join '、'))） |"
    Out-Line "| 磁盘 .c/.s/.asm | $($diskSources.Count) |"
    Out-Line "| 磁盘 .h | $($diskHeaders.Count) |"
    Out-Line "| **未加入工程的源码** | **$($unusedSources.Count)** |"
    if ($missing.Count) { Out-Line "| 工程中缺失的文件 | $($missing.Count) |" }
    Out-Line ""
}
else {
    Write-Host "==> 统计" -ForegroundColor Cyan
    Write-Host ("    工程包含: {0}（{1}）" -f $projectFiles.Count, ($byType -join '、'))
    Write-Host ("    磁盘源码: .c/.s/.asm {0} 个，.h {1} 个" -f $diskSources.Count, $diskHeaders.Count)
    if ($missing.Count -gt 0) {
        Write-Host ("    工程中缺失: {0} 个" -f $missing.Count) -ForegroundColor Red
        foreach ($m in $missing) { Write-Host ("       {0}" -f $m.RelPath) -ForegroundColor Red }
    }
    Write-Host ""
    Write-Host ("==> 磁盘上存在但未加入工程的源码（{0}）" -f $unusedSources.Count) -ForegroundColor Cyan
    if ($unusedSources.Count -eq 0) {
        Write-Host "    无（工程覆盖了全部源码）" -ForegroundColor Green
    }
    else {
        foreach ($u in ($unusedSources | Sort-Object FullName)) {
            Write-Host ("       {0}" -f (Get-RelPath $projRoot $u.FullName)) -ForegroundColor DarkYellow
        }
    }
    Write-Host ""
}

# Include / Define
if ($includePaths.Count -gt 0) {
    if ($Markdown) {
        Out-Line "## Include 路径（$($includePaths.Count)）"
        Out-Line ""
        foreach ($p in $includePaths) {
            $ok = if (Test-Path -LiteralPath $p) { '✅' } else { '❌ 不存在' }
            Out-Line ("- ``{0}`` {1}" -f (Get-RelPath $projRoot $p), $ok)
        }
        Out-Line ""
    }
    else {
        Write-Host ("==> Include 路径（{0}）" -f $includePaths.Count) -ForegroundColor Cyan
        foreach ($p in $includePaths) {
            $ok = if (Test-Path -LiteralPath $p) { '' } else { '  <- 不存在' }
            Write-Host ("    {0}{1}" -f (Get-RelPath $projRoot $p), $ok) -ForegroundColor $(if ($ok) { 'Red' } else { 'Gray' })
        }
        Write-Host ""
    }
}
if ($defines.Count -gt 0) {
    if ($Markdown) {
        Out-Line "## 宏定义"
        Out-Line ""
        Out-Line ('`' + ($defines -join '`, `') + '`')
        Out-Line ""
    }
    else {
        Write-Host ("==> 宏定义: {0}" -f ($defines -join ', ')) -ForegroundColor Cyan
        Write-Host ""
    }
}

# 头文件分析
if ($Includes) {
    if ($Markdown) {
        Out-Line "## 头文件使用情况"
        Out-Line ""
        Out-Line "| 指标 | 数量 |"
        Out-Line "|---|---|"
        Out-Line "| 磁盘 .h | $($diskHeaders.Count) |"
        Out-Line "| 被实际包含 | $($usedHeaders.Count) |"
        Out-Line "| 从未被包含 | $($unusedHeaders.Count) |"
        Out-Line ""
        if ($unusedHeaders.Count -gt 0) {
            Out-Line "### 从未被包含的头文件"
            Out-Line ""
            foreach ($h in ($unusedHeaders | Sort-Object FullName)) {
                Out-Line ("- ``{0}``" -f (Get-RelPath $projRoot $h.FullName))
            }
            Out-Line ""
        }
        Out-Line "### 被包含的头文件及引用者"
        Out-Line ""
        Out-Line "| 头文件 | 引用者数 | 引用者 |"
        Out-Line "|---|---|---|"
        foreach ($k in ($headerUsers.Keys | Sort-Object)) {
            $users = @($headerUsers[$k] | Sort-Object)
            Out-Line ("| ``{0}`` | {1} | {2} |" -f (Get-RelPath $projRoot $k), $users.Count, (($users | Select-Object -First 3) -join '<br>'))
        }
        Out-Line ""
    }
    else {
        Write-Host ("==> 头文件: 磁盘 {0} 个，实际被包含 {1} 个，从未被包含 {2} 个" -f $diskHeaders.Count, $usedHeaders.Count, $unusedHeaders.Count) -ForegroundColor Cyan
        if ($unusedHeaders.Count -gt 0) {
            Write-Host "    从未被包含:" -ForegroundColor Yellow
            foreach ($h in ($unusedHeaders | Sort-Object FullName)) {
                Write-Host ("       {0}" -f (Get-RelPath $projRoot $h.FullName)) -ForegroundColor DarkYellow
            }
        }
        Write-Host ""
    }
}

if ($OutFile) {
    $text = if ($Markdown) { $sb.ToString() } else { ($sb.ToString()) }
    if (-not $Markdown) {
        # 非 Markdown 模式下 -OutFile 写纯文本摘要
        $text = @(
            "Keil project: $uvprojx",
            "Targets: $($targets -join ', ')",
            "Device: $device",
            "",
            "Project files ($($projectFiles.Count)):",
            ($projectFiles | ForEach-Object { "  [$($_.Group)] $($_.RelPath)  $($_.Type)" }) -join "`n",
            "",
            "Not in project ($($unusedSources.Count)):",
            ($unusedSources | ForEach-Object { "  " + (Get-RelPath $projRoot $_.FullName) }) -join "`n"
        ) -join "`n"
    }
    [IO.File]::WriteAllText($OutFile, $text, (New-Object Text.UTF8Encoding($false)))
    Write-Host "已写入: $OutFile" -ForegroundColor Green
}
elseif ($Markdown) {
    Write-Host $sb.ToString()
}

exit 0