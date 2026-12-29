# install.ps1 -- Zed + Keil integration kit installer
#
# What it installs:
#   <InstallDir>\bin\clangd-wrap.ps1    clangd launcher that auto-generates compile_commands.json
#   <InstallDir>\bin\astyle-wrap.ps1    external formatter bridge for AStyle
#   <InstallDir>\tools\keil2clangd.py   batch converter (optional, needs python)
#   <InstallDir>\clangd\clangd_23.1.0\  bundled clangd (extracted from vendor zip)
#   <InstallDir>\state\config.json      resolved paths
#
# What it changes in Zed (%APPDATA%\Zed):
#   settings.json  -> lsp.clangd.binary, file_scan_exclusions, buffer_font_features,
#                     languages.C / languages."C++" formatter
#   keymap.json    -> Notepad++ style bindings + Ctrl+Alt+F format + AI comment shortcuts
#   ~/.agents/skills/almost-embedded-c-style/ -> shared style skill for Zed and DSH
#   with -WithAI: settings.json gains the Qwen Token Plan (OpenAI-compatible) DeepSeek
#                 model, and QWEN_TOKEN_PLAN_CN_API_KEY is set in the user environment
#   Both files are backed up to <InstallDir>\backup\ before being rewritten.
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File install.ps1
#   powershell ... -File install.ps1 -Mode fragment      # do not touch Zed config
#   powershell ... -File install.ps1 -AstylePath D:\tools\AStyle.exe -Force
#
# Exit codes: 0 ok, 1 fatal, 2 completed with warnings.

[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'Programs\zed-keil-kit'),
    [string]$ZedConfigDir = (Join-Path $env:APPDATA 'Zed'),
    [string]$ClangdZip = '',
    [string]$AstylePath = '',
    [ValidateSet('merge', 'fragment')]
    [string]$Mode = 'merge',
    [switch]$SkipClangd,
    [switch]$WithAI,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$script:Warnings = 0
$scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'

function Write-Step([string]$msg) { Write-Host "==> $msg" -ForegroundColor Cyan }
function Write-Ok([string]$msg)   { Write-Host "    OK  $msg" -ForegroundColor Green }
function Write-Warn([string]$msg) { Write-Host "    !!  $msg" -ForegroundColor Yellow; $script:Warnings++ }
function Write-Info([string]$msg) { Write-Host "        $msg" -ForegroundColor DarkGray }

# --------------------------------------------------------------------------
# JSONC helpers (Zed config files allow // comments and trailing commas)
# --------------------------------------------------------------------------
function ConvertFrom-Jsonc {
    param([string]$Text)
    # 去掉可能存在的 UTF-8 BOM
    $Text = $Text.TrimStart([char]0xFEFF)
    $sb = New-Object System.Text.StringBuilder
    $i = 0; $inStr = $false; $esc = $false
    while ($i -lt $Text.Length) {
        $c = $Text[$i]
        if ($inStr) {
            [void]$sb.Append($c)
            if ($esc) { $esc = $false }
            elseif ($c -eq '\') { $esc = $true }
            elseif ($c -eq '"') { $inStr = $false }
            $i++
        }
        elseif ($c -eq '"') { $inStr = $true; [void]$sb.Append($c); $i++ }
        elseif ($c -eq '/' -and ($i + 1) -lt $Text.Length -and $Text[$i + 1] -eq '/') {
            while ($i -lt $Text.Length -and $Text[$i] -ne "`n") { $i++ }
        }
        else { [void]$sb.Append($c); $i++ }
    }
    $clean = [regex]::Replace($sb.ToString(), ',(\s*[}\]])', '$1')
    return ($clean | ConvertFrom-Json)
}

# 读取 JSON 数组文件，始终返回数组（ConvertFrom-Json 对单元素数组会解包）
function Get-JsonArray {
    param([string]$Path)
    $parsed = ConvertFrom-Jsonc (Get-Content -LiteralPath $Path -Raw -Encoding UTF8)
    $result = @()
    foreach ($item in $parsed) { $result += $item }
    return , $result
}

function Get-OrAdd-Object {
    param($Parent, [string]$Name)
    $prop = $Parent.PSObject.Properties[$Name]
    if ($prop -and $null -ne $prop.Value) { return $prop.Value }
    $child = New-Object PSObject
    if ($prop) { $prop.Value = $child } else { $Parent | Add-Member -NotePropertyName $Name -NotePropertyValue $child }
    return $child
}

function Set-Property {
    param($Parent, [string]$Name, $Value)
    $prop = $Parent.PSObject.Properties[$Name]
    if ($prop) { $prop.Value = $Value } else { $Parent | Add-Member -NotePropertyName $Name -NotePropertyValue $Value }
}

function Save-Json {
    param($Object, [string]$Path)
    $json = ConvertTo-Json -InputObject $Object -Depth 30
    [IO.File]::WriteAllText($Path, $json, (New-Object Text.UTF8Encoding($false)))
}

# --------------------------------------------------------------------------
# Detection
# --------------------------------------------------------------------------
function Find-Astyle {
    param([string]$Explicit)
    if ($Explicit -and (Test-Path -LiteralPath $Explicit)) { return (Resolve-Path -LiteralPath $Explicit).Path }
    $candidates = @(
        'C:\Keil_v5\AStyle.exe',
        'C:\Keil\AStyle.exe',
        'C:\Keil_v5\UV4\AStyle.exe',
        (Join-Path $env:ProgramFiles 'AStyle\bin\AStyle.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'AStyle\bin\AStyle.exe')
    )
    foreach ($c in $candidates) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    $cmd = Get-Command 'AStyle.exe' -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Find-Zed {
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Zed\Zed.exe'),
        (Join-Path $env:ProgramFiles 'Zed\Zed.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Zed\Zed.exe')
    )
    foreach ($c in $candidates) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    return $null
}

# --------------------------------------------------------------------------
# 1. files
# --------------------------------------------------------------------------
Write-Step "Installing kit to $InstallDir"
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
$binDir    = Join-Path $InstallDir 'bin'
$toolsDir  = Join-Path $InstallDir 'tools'
$stateDir  = Join-Path $InstallDir 'state'
$backupDir = Join-Path $InstallDir 'backup'
foreach ($d in @($binDir, $toolsDir, $stateDir, $backupDir)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }

Copy-Item (Join-Path $scriptRoot 'bin\*') $binDir -Force
if (Test-Path (Join-Path $scriptRoot 'tools\keil2clangd.py')) {
    Copy-Item (Join-Path $scriptRoot 'tools\keil2clangd.py') $toolsDir -Force
}
$configDir = Join-Path $InstallDir 'config'
New-Item -ItemType Directory -Force -Path $configDir | Out-Null
Copy-Item (Join-Path $scriptRoot 'config\*') $configDir -Force
New-Item -ItemType Directory -Force -Path (Join-Path $InstallDir 'skills') | Out-Null
Copy-Item (Join-Path $scriptRoot 'skills\*') (Join-Path $InstallDir 'skills') -Recurse -Force
Write-Ok "scripts copied to $binDir"

# clangd
$clangdExe = $null
if (-not $SkipClangd) {
    $clangdRoot = Join-Path $InstallDir 'clangd'
    $existing = Get-ChildItem -Path $clangdRoot -Filter 'clangd.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($existing) {
        $clangdExe = $existing.FullName
        Write-Ok "clangd already present: $clangdExe"
    }
    else {
        if (-not $ClangdZip) {
            $vendor = Join-Path $scriptRoot 'vendor\clangd-windows-23.1.0.zip'
            if (Test-Path -LiteralPath $vendor) { $ClangdZip = $vendor }
        }
        if ($ClangdZip -and (Test-Path -LiteralPath $ClangdZip)) {
            Write-Info "extracting $ClangdZip"
            New-Item -ItemType Directory -Force -Path $clangdRoot | Out-Null
            Expand-Archive -LiteralPath $ClangdZip -DestinationPath $clangdRoot -Force
            $found = Get-ChildItem -Path $clangdRoot -Filter 'clangd.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($found) { $clangdExe = $found.FullName; Write-Ok "clangd: $clangdExe" }
            else { Write-Warn "clangd.exe not found inside the zip" }
        }
        else {
            # 仓库里不带 28 MB 的 clangd 包，按需下载（优先国内镜像）
            Write-Info "clangd package not found locally, downloading..."
            $clangdUrls = @(
                'https://gh-proxy.com/https://github.com/clangd/clangd/releases/download/23.1.0/clangd-windows-23.1.0.zip',
                'https://ghfast.top/https://github.com/clangd/clangd/releases/download/23.1.0/clangd-windows-23.1.0.zip',
                'https://github.com/clangd/clangd/releases/download/23.1.0/clangd-windows-23.1.0.zip'
            )
            $tmpZip = Join-Path $env:TEMP 'clangd-windows-23.1.0.zip'
            $expected = 29690805   # clangd-windows-23.1.0.zip 的字节数
            $downloaded = $false

            Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
            function Test-ZipOk([string]$path) {
                try {
                    $z = [IO.Compression.ZipFile]::OpenRead($path)
                    $ok = $z.Entries.Count -gt 0
                    $z.Dispose()
                    return $ok
                }
                catch { return $false }
            }

            foreach ($u in $clangdUrls) {
                if ($downloaded) { break }
                Write-Info "  try $u"
                # 镜像对大文件容易断流：前两轮 -C - 续传，第三轮重新下载（防止续传出错位）
                for ($attempt = 1; $attempt -le 3; $attempt++) {
                    if ((Test-Path -LiteralPath $tmpZip) -and ((Get-Item $tmpZip).Length -ge $expected) -and (Test-ZipOk $tmpZip)) {
                        $downloaded = $true; break
                    }
                    if ($attempt -eq 3 -and (Test-Path -LiteralPath $tmpZip)) {
                        Remove-Item $tmpZip -Force -ErrorAction SilentlyContinue
                    }
                    $errFile = Join-Path $env:TEMP 'clangd-dl.err'
                    if ($attempt -le 2) {
                        $curlArgs = @('-L', '-C', '-', '--retry', '2', '-m', '900', '--fail', '-o', $tmpZip, $u)
                    }
                    else {
                        $curlArgs = @('-L', '--retry', '2', '-m', '900', '--fail', '-o', $tmpZip, $u)
                    }
                    $exit = -1
                    try {
                        $cp = Start-Process -FilePath 'curl.exe' -ArgumentList $curlArgs -NoNewWindow -Wait -PassThru -RedirectStandardError $errFile -ErrorAction Stop
                        $exit = $cp.ExitCode
                    }
                    catch { $exit = -1 }
                    if ((Test-Path -LiteralPath $tmpZip) -and ((Get-Item $tmpZip).Length -ge $expected) -and (Test-ZipOk $tmpZip)) {
                        $downloaded = $true
                        break
                    }
                    $size = if (Test-Path -LiteralPath $tmpZip) { (Get-Item $tmpZip).Length } else { 0 }
                    Write-Info ("    attempt {0}: {1}/{2} bytes (curl exit {3})" -f $attempt, $size, $expected, $exit)
                    Start-Sleep -Seconds 2
                }
            }
            if ($downloaded) {
                $ClangdZip = $tmpZip
                Write-Info "extracting $ClangdZip"
                New-Item -ItemType Directory -Force -Path $clangdRoot | Out-Null
                Expand-Archive -LiteralPath $ClangdZip -DestinationPath $clangdRoot -Force
                $found = Get-ChildItem -Path $clangdRoot -Filter 'clangd.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($found) { $clangdExe = $found.FullName; Write-Ok "clangd: $clangdExe" }
                else { Write-Warn "clangd.exe not found inside the downloaded zip" }
            }
            else {
                Write-Warn "clangd download failed (network). Re-run with -ClangdZip <path> after downloading manually:"
                Write-Info "  https://github.com/clangd/clangd/releases/download/23.1.0/clangd-windows-23.1.0.zip"
                Write-Info "  mirror: https://ghfast.top/<same url>"
            }
        }
    }
}
else {
    Write-Info "clangd skipped (-SkipClangd)"
}

# toolchain
$astyle = Find-Astyle -Explicit $AstylePath
if ($astyle) { Write-Ok "AStyle: $astyle" } else { Write-Warn "AStyle.exe not found; formatting will be a no-op until -AstylePath is given" }

$zedExe = Find-Zed
if ($zedExe) { Write-Ok "Zed: $zedExe" } else { Write-Warn "Zed.exe not found; install Zed first (winget install Zed.Zed)" }

# state file
$state = [pscustomobject]@{
    installedAt = (Get-Date).ToString('s')
    clangd      = $clangdExe
    astyle      = $astyle
    zed         = $zedExe
}
Save-Json -Object $state -Path (Join-Path $stateDir 'config.json')
Write-Ok "state written"

# --------------------------------------------------------------------------
# 2. Zed config
# --------------------------------------------------------------------------
if ($Mode -eq 'fragment') {
    Write-Step "Mode=fragment: Zed config untouched"
    Write-Info "snippets: $InstallDir\config\settings.fragment.jsonc and $InstallDir\config\keymap.json"
    Write-Info "merge them into $ZedConfigDir manually (replace <KIT> with $InstallDir)"
    Write-Info "skill: copy $InstallDir\skills\almost-embedded-c-style to $env:USERPROFILE\.agents\skills\"
    exit 0
}

$settingsPath = Join-Path $ZedConfigDir 'settings.json'
$keymapPath   = Join-Path $ZedConfigDir 'keymap.json'
$powershell   = Join-Path $PSHOME 'powershell.exe'
if (-not (Test-Path -LiteralPath $powershell)) { $powershell = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' }
$clangdWrap   = Join-Path $binDir 'clangd-wrap.ps1'
$astyleWrap   = Join-Path $binDir 'astyle-wrap.ps1'

function New-Backup([string]$path) {
    if (Test-Path -LiteralPath $path) {
        $dest = Join-Path $backupDir ((Split-Path -Leaf $path) + '.' + $stamp + '.bak')
        Copy-Item -LiteralPath $path -Destination $dest -Force
        Write-Info "backup: $dest"
    }
}

Write-Step "Merging Zed settings ($settingsPath)"
if (Test-Path -LiteralPath $settingsPath) {
    New-Backup $settingsPath
    $settings = ConvertFrom-Jsonc (Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8)
}
else {
    New-Item -ItemType Directory -Force -Path $ZedConfigDir | Out-Null
    $settings = New-Object PSObject
    Write-Info "creating a fresh settings.json"
}

# lsp.clangd.binary
$lsp = Get-OrAdd-Object $settings 'lsp'
$clangdNode = Get-OrAdd-Object $lsp 'clangd'
$binary = Get-OrAdd-Object $clangdNode 'binary'
Set-Property $binary 'path' $powershell
Set-Property $binary 'arguments' @(
    '-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass',
    '-File', $clangdWrap,
    '--background-index', '--header-insertion=never', '--pch-storage=memory'
)

# file_scan_exclusions
$exclusions = @(
    '**/.git', '**/.svn', '**/.hg', '**/__pycache__', '**/.cache',
    '**/Objects', '**/Listings', '**/Output', '**/DebugConfig', '**/build',
    '**/*.map', '**/*.hex', '**/*.bin', '**/*.axf', '**/*.elf', '**/*.o', '**/*.obj',
    '**/*.lst', '**/*.crf', '**/*.dep', '**/*.lnp', '**/*.d', '**/*.__i', '**/*.iex',
    '**/*.scvd', '**/*.build_log.htm', '**/*.uvguix.*', '**/*.uvoptx'
)
$current = @()
$prop = $settings.PSObject.Properties['file_scan_exclusions']
if ($prop -and $prop.Value) { $current = @($prop.Value) }
$merged = @($current + $exclusions | Select-Object -Unique)
Set-Property $settings 'file_scan_exclusions' $merged

# font ligatures (fixes != rendering as a single "not equal" glyph)
Set-Property $settings 'buffer_font_features' ([pscustomobject]@{ calt = $false; liga = $false; clig = $false })

# language formatter
$languages = Get-OrAdd-Object $settings 'languages'
foreach ($lang in @('C', 'C++')) {
    $node = Get-OrAdd-Object $languages $lang
    Set-Property $node 'tab_size' 4
    if (-not $node.PSObject.Properties['hard_tabs']) { Set-Property $node 'hard_tabs' $false }
    $fmt = Get-OrAdd-Object $node 'formatter'
    $ext = Get-OrAdd-Object $fmt 'external'
    Set-Property $ext 'command' $powershell
    Set-Property $ext 'arguments' @(
        '-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass',
        '-File', $astyleWrap
    )
}


# ---- optional AI comment assistant (-WithAI) ----
if ($WithAI) {
    $aiKeyName = 'QWEN_TOKEN_PLAN_CN_API_KEY'
    $aiKey = [Environment]::GetEnvironmentVariable($aiKeyName, 'User')
    if (-not $aiKey) { $aiKey = [Environment]::GetEnvironmentVariable($aiKeyName, 'Process') }
    if (-not $aiKey) {
        $credPath = Join-Path $env:USERPROFILE '.dsh\.credentials.yaml'
        if (Test-Path -LiteralPath $credPath) {
            $credText = Get-Content -LiteralPath $credPath -Raw -Encoding UTF8
            $m = [regex]::Match($credText, '(?m)^\s*QWEN_TOKEN_PLAN_CN_API_KEY:\s*(.+?)\s*$')
            if ($m.Success) { $aiKey = $m.Groups[1].Value.Trim().Trim('"').Trim("'") }
        }
    }
    if ($aiKey) {
        [Environment]::SetEnvironmentVariable($aiKeyName, $aiKey, 'User')
        Write-Ok "user env $aiKeyName set from DSH credentials"
    }
    else {
        Write-Warn "no $aiKeyName found; set it (or configure a provider in Zed) before using AI comments"
    }

    $agent = Get-OrAdd-Object $settings 'agent'
    Set-Property $agent 'default_model' ([pscustomobject]@{ provider = 'qwen-token-plan-cn'; model = 'deepseek-v4.1-flash' })
    Set-Property $agent 'inline_assistant_model' ([pscustomobject]@{ provider = 'qwen-token-plan-cn'; model = 'deepseek-v4.1-flash' })

    $languageModels = Get-OrAdd-Object $settings 'language_models'
    $openaiCompat = Get-OrAdd-Object $languageModels 'openai_compatible'
    $qwen = Get-OrAdd-Object $openaiCompat 'qwen-token-plan-cn'
    Set-Property $qwen 'api_url' 'https://token-plan.maas.qianwenaiapi.com/compatible-mode/v1'
    Set-Property $qwen 'available_models' @(
        [pscustomobject]@{
            name = 'deepseek-v4.1-flash'
            display_name = 'DeepSeek V4.1 Flash'
            max_tokens = 1000000
            max_completion_tokens = 65536
            max_output_tokens = 65536
            reasoning_effort = 'low'
        }
    )
    Write-Ok 'Zed AI comment model: qwen-token-plan-cn / deepseek-v4.1-flash'
}

Save-Json -Object $settings -Path $settingsPath
Write-Ok "settings.json merged"


# ---- install the shared style skill into Zed global skills ----
$skillName = 'almost-embedded-c-style'
$skillSrc = Join-Path $scriptRoot "skills\$skillName"
$skillDst = Join-Path (Join-Path $env:USERPROFILE '.agents\skills') $skillName
if (Test-Path -LiteralPath $skillSrc) {
    New-Item -ItemType Directory -Force -Path $skillDst | Out-Null
    Copy-Item (Join-Path $skillSrc '*') $skillDst -Recurse -Force
    Write-Ok "skill installed: $skillDst"
}
else {
    Write-Warn "skill source missing: $skillSrc"
}

Write-Step "Merging Zed keymap ($keymapPath)"
$oursKeymap = @(ConvertFrom-Jsonc (Get-Content (Join-Path $scriptRoot 'config\keymap.json') -Raw -Encoding UTF8))
if (-not (Test-Path -LiteralPath $keymapPath)) {
    Copy-Item (Join-Path $scriptRoot 'config\keymap.json') $keymapPath -Force
    Write-Ok "keymap.json created"
}
else {
    New-Backup $keymapPath
    $existingList = New-Object System.Collections.ArrayList
    foreach ($blk in (Get-JsonArray -Path $keymapPath)) { [void]$existingList.Add($blk) }

    # v1.3.2：清理旧版整文件 Alt+A 和 v1.3.1 误改的 Alt+M 注释绑定
    # （只删我们自己的 assistant 绑定，其他用户绑定不动）；Alt+C 选区绑定保留/补齐
    foreach ($blk in $existingList) {
        if ([string]$blk.context -eq 'Editor && mode == full' -and $blk.bindings) {
            foreach ($oldKey in @('alt-a', 'alt-m')) {
                $old = $blk.bindings.PSObject.Properties[$oldKey]
                if ($old) {
                    $oldRaw = ConvertTo-Json -InputObject $old.Value -Depth 20 -Compress
                    if ($oldRaw -match 'assistant::InlineAssist' -and $oldRaw -match 'almost-embedded-c-style') {
                        $blk.bindings.PSObject.Properties.Remove($oldKey)
                        Write-Info "removed old $oldKey comment binding"
                    }
                }
            }
        }
    }

    # 按 context 合并：已有同 context 的块就补缺失的键，没有就追加整块
    $added = 0
    foreach ($ours in $oursKeymap) {
        $ctx = [string]$ours.context
        $target = $null
        foreach ($blk in $existingList) {
            if ([string]$blk.context -eq $ctx) { $target = $blk; break }
        }
        if (-not $target) {
            [void]$existingList.Add($ours)
            $added++
            continue
        }
        if (-not $target.PSObject.Properties['bindings']) {
            $target | Add-Member -NotePropertyName 'bindings' -NotePropertyValue (New-Object PSObject)
        }
        foreach ($prop in $ours.bindings.PSObject.Properties) {
            if (-not $target.bindings.PSObject.Properties[$prop.Name]) {
                $target.bindings | Add-Member -NotePropertyName $prop.Name -NotePropertyValue $prop.Value -Force
                $added++
            }
        }
    }

    if ($added -eq 0) {
        Write-Info "bindings already present, keymap left as is"
    }
    else {
        Save-Json -Object ($existingList.ToArray()) -Path $keymapPath
        Write-Ok "keymap.json merged (+$added binding)"
    }
}

# ---- tasks.json（F7 编译任务，路径按本机安装位置生成）----
$tasksPath = Join-Path $ZedConfigDir 'tasks.json'
$keilBuild = Join-Path $binDir 'keil-build.ps1'
$keilInfo = Join-Path $binDir 'keil-project-info.ps1'
$ourTasks = @(
    [pscustomobject]@{
        label                = 'Keil: 编译 (Build)'
        command              = $powershell
        args                 = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $keilBuild)
        cwd                  = '$ZED_WORKTREE_ROOT'
        reveal               = 'always'
        use_new_terminal     = $false
        allow_concurrent_runs = $false
    },
    [pscustomobject]@{
        label                = 'Keil: 全量重编译 (Rebuild)'
        command              = $powershell
        args                 = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $keilBuild, '-Rebuild')
        cwd                  = '$ZED_WORKTREE_ROOT'
        reveal               = 'always'
        use_new_terminal     = $false
        allow_concurrent_runs = $false
    },
    [pscustomobject]@{
        label                = 'Keil: 工程文件清单'
        command              = $powershell
        args                 = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $keilInfo, '-Includes')
        cwd                  = '$ZED_WORKTREE_ROOT'
        reveal               = 'always'
        use_new_terminal     = $false
        allow_concurrent_runs = $false
    }
)

Write-Step "Merging Zed tasks ($tasksPath)"
if (-not (Test-Path -LiteralPath $tasksPath)) {
    Save-Json -Object $ourTasks -Path $tasksPath
    Write-Ok "tasks.json created"
}
else {
    New-Backup $tasksPath
    $existingTasks = Get-JsonArray -Path $tasksPath
    $labels = @($existingTasks | ForEach-Object { [string]$_.label })
    $add = @($ourTasks | Where-Object { $labels -notcontains [string]$_.label })
    if ($add.Count -eq 0) {
        Write-Info "tasks already present, tasks.json left as is"
    }
    else {
        $taskList = New-Object System.Collections.ArrayList
        foreach ($t in $existingTasks) { [void]$taskList.Add($t) }
        foreach ($t in $add) { [void]$taskList.Add($t) }
        Save-Json -Object ($taskList.ToArray()) -Path $tasksPath
        Write-Ok "tasks.json merged (+$($add.Count) task)"
    }
}

# --------------------------------------------------------------------------
# done
# --------------------------------------------------------------------------
Write-Step "Summary"
Write-Info "install dir : $InstallDir"
Write-Info "clangd      : $(if ($clangdExe) { $clangdExe } else { 'not installed' })"
Write-Info "AStyle      : $(if ($astyle) { $astyle } else { 'not found' })"
Write-Info "Zed config  : $ZedConfigDir"
Write-Info "skill       : $skillDst"
Write-Info "backups     : $backupDir"
Write-Host ""
Write-Host "Next steps:" -ForegroundColor Cyan
Write-Host "  1. Restart Zed (or run 'Restart Language Server' from the command palette)"
Write-Host "  2. Open a Keil project ROOT folder (the one containing Project\Project.uvprojx)"
Write-Host "  3. Wait a few seconds for indexing, then F12 jumps across files"
Write-Host "  4. Ctrl+Alt+F formats the file with AStyle, Ctrl+Alt+Shift+F formats the selection"
Write-Host "  5. F7 builds with Keil (UV4) and prints clickable file:line errors; Shift+F7 rebuilds all"
Write-Host "  6. Run verify.ps1 to check the whole chain"
if ($WithAI) { Write-Host "  7. AI comments: restart Zed once, then select a function and press Alt+C (Alt+Q = whole file)" -ForegroundColor Cyan }

if ($script:Warnings -gt 0) {
    Write-Host ""
    Write-Host "Completed with $script:Warnings warning(s)." -ForegroundColor Yellow
    exit 2
}
exit 0
