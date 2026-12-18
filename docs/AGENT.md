# AGENT.md — 给下一个 DSH 的可执行手册

本文件面向**自动化代理**，目标是在一台新的 Windows 机器上，把 Zed 配置成能读 Keil 工程、能跨文件跳转、能用 AStyle 格式化。所有命令都可直接复制执行。

---

## 0. 背景（为什么要这套东西）

- Zed 的 C/C++ 跳转依赖 **clangd** 语言服务器；Zed 会尝试从 `github.com` 自动下载，**在中国网络下通常失败**（`github.com:443` 超时，`api.github.com` 反而可达）。
- 因此本套件**自带** `vendor\clangd-windows-23.1.0.zip`，离线安装。
- 仅有 clangd 还不够：Keil 工程没有 `compile_commands.json`，clangd 不知道 include 路径和宏，跨文件跳转会失败。所以用一个包装器在 clangd 启动前自动生成它。

---

## 1. 前置检查

```powershell
# Zed 是否安装
Test-Path "$env:LOCALAPPDATA\Programs\Zed\Zed.exe"

# Keil / AStyle 是否就位（AStyle 不是本套件的一部分）
Test-Path 'C:\Keil_v5\UV4\UV4.exe'
Test-Path 'C:\Keil_v5\AStyle.exe'

# PowerShell 版本（本套件按 5.1 编写，pwsh 7 也可运行）
$PSVersionTable.PSVersion
```

若 Zed 未安装：`winget install --id Zed.Zed -e`（注意 winget 下载同样可能受网络影响）。

---

## 2. 安装

```powershell
cd <解压目录>\zed-keil-kit
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
```

默认行为：

- 安装到 `%LOCALAPPDATA%\Programs\zed-keil-kit`
- 解压自带 clangd
- 合并 `%APPDATA%\Zed\settings.json` 与 `keymap.json`，**改前自动备份**到 `<InstallDir>\backup\`

常用变体：

```powershell
# 明确指定 AStyle / 安装位置
powershell ... -File .\install.ps1 -AstylePath 'D:\tools\AStyle.exe' -InstallDir 'D:\tools\zed-keil-kit'

# 已有 clangd，不想用自带包
powershell ... -File .\install.ps1 -SkipClangd -ClangdZip '' 

# 完全不动 Zed 配置，只落文件（人工合并）
powershell ... -File .\install.ps1 -Mode fragment
```

退出码：`0` 成功；`2` 成功但有告警（通常是没找到 AStyle 或 clangd）；`1` 失败。

---

## 3. 校验（必做）

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\verify.ps1
```

若手边有一个真实的 Keil 工程，追加 `-ProjectDir` 做端到端验证（会在该工程目录生成 `compile_commands.json`）：

```powershell
powershell ... -File .\verify.ps1 -ProjectDir "D:\zq\Firmware\...\AC88_Modbus_..."
```

**验收标准：**

1. 输出 `All checks passed.`，退出码 `0`
2. 检查项覆盖：自带 clangd 可执行、`clangd-wrap` 能拉起 clangd、`astyle-wrap` 能把 `if(x!=0)` 格式化成 Allman + `if (x != 0)`、`settings.json` 含 `lsp.clangd.binary` 与格式化器、`keymap.json` 含 `ctrl-alt-f`、指定了 `-ProjectDir` 时 `compile_commands.json` 已生成且条目数 > 0，并在工程根目录生成了 `clean-zed-artifacts.cmd`

人工复核（可选）：

```powershell
# Zed 日志里应出现包装器路径与工程工作目录
Get-Content "$env:LOCALAPPDATA\Zed\logs\Zed.log" -Tail 20 |
  Select-String 'starting language server'

# 包装器自己的日志：应看到 [ok] 或 [skip] up to date
Get-Content "$env:LOCALAPPDATA\Zed\keil-kit.log" -Tail 20
```

---

## 4. 失败处置

| 症状 | 处置 |
|---|---|
| `clangd.exe not found inside the zip` | zip 损坏；重新获取 `clangd-windows-23.1.0.zip`（官方或镜像 `https://ghfast.top/https://github.com/clangd/clangd/releases/download/23.1.0/clangd-windows-23.1.0.zip`），再 `-ClangdZip <path>` 重跑 |
| `settings.json parses as JSONC` 失败 | 用 `<InstallDir>\backup\settings.json.<时间戳>.bak` 还原，再用 `-Mode fragment` 手动合并 |
| `astyle-wrap` 检查失败 | 确认 AStyle 路径；手动测：`"int f(void){return 1;}" \| powershell -File bin\astyle-wrap.ps1` |
| 脚本出现中文乱码/语法错 | 脚本必须是 **UTF-8 with BOM**（PS 5.1 对无 BOM 的 UTF-8 按 GBK 解析）。本包内脚本注释全为 ASCII，正常不会触发 |
| 跳转仍失败 | 确认打开的是工程**根目录**；执行命令面板 `Restart Language Server`；看 `keil-kit.log` 是否 `[ok]` |

---

## 5. 工程目录里的产物与清理

每次 clangd 启动（Zed 打开工程）都会在**工程根目录**写入三个文件/目录：

| 产物 | 来源 | 用途 |
|---|---|---|
| `compile_commands.json` | 本套件 | clangd 的编译参数 |
| `.cache\` | clangd | 索引缓存 |
| `clean-zed-artifacts.cmd` | 本套件 | 双击清理上述两项并自删 |

用户上传源码前会双击 `clean-zed-artifacts.cmd`，它执行完会连自己一起删除。**不要**替用户删源码、`.uvprojx`、`.uvoptx`、`.uvguix.*`。

---

## 6. 硬性约束（不要做）

- **不要修改** `.uvprojx`、`.uvoptx`、`.uvguix.*` 和任何源码——本套件对工程只读。
- **不要**在工程里创建 `.zed\`、`.vscode\` 目录。
- `compile_commands.json` 与 `.cache\` 会写进工程根目录，这是设计行为；**不要**把它们放进 `Objects\`、`Listings\` 或加入 `.uvprojx` 的文件列表。
- 不要用 `/S` 之类的静默安装参数去装 Zed（那是 NSIS 语法，Zed 用 Inno Setup，正确写法是 `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART`）。
- 工程若纳入版本控制，提醒用户把 `compile_commands.json`、`.cache/` 加入 `.gitignore`。

---

## 7. 可选：批量预生成

当工程目录层级较深（`.uvprojx` 超过一层子目录），包装器扫不到，可手动批量：

```powershell
python <InstallDir>\tools\keil2clangd.py "D:\zq\Firmware" --cpu cortex-m0
```

（需要系统有 python；规则与包装器一致：8 个 include、`Define` 宏、`FileType=1` 的 C 源文件。）

---

## 8. 回滚

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\uninstall.ps1
# -KeepConfig  只删套件，保留 Zed 配置
# -KeepFiles   只还原 Zed 配置，保留套件
```

`uninstall.ps1` 会自动把 `backup\` 里最新的 `settings.json` / `keymap.json` 备份还原回去。

---

## 9. 本机验证过的环境（参考）

| 项 | 值 |
|---|---|
| OS | Windows 10 19045 x64 |
| Zed | 1.30.2（Inno Setup 安装包，`%LOCALAPPDATA%\Programs\Zed`） |
| clangd | 23.1.0（`clangd-windows-23.1.0.zip`，解压后 `clangd_23.1.0\bin\clangd.exe`） |
| Keil | `C:\Keil_v5`（UV4 + `ARM\ARMCLANG\include`），AStyle 3.1 位于 `C:\Keil_v5\AStyle.exe` |
| 已验证 clangd | `clangd --check main.c` 0 errors；后台索引 97 个文件 |
| 已验证 AStyle | CRLF 保留、UTF-8 中文注释保留、Allman + 4 空格 + 运算符加空格 |