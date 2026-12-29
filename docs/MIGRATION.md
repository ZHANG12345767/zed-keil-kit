# Zed + Keil 集成套件 · 迁移手册（v1.3.2）

> 把一台 Windows 机器上的 Zed 配置成"能读 Keil 工程、能跳转、能格式化、能按 F7 编译看错误"的编辑器。
> 本手册对应 `zed-keil-kit-repo-v1.3.2.zip`，所有步骤可直接复制执行。

- 版本：v1.3.2（2026-12-29）
- 适配：Zed 1.30+（Windows 10/11 x64）、Keil MDK 5、Artistic Style；AI 注释需 Zed 1.33+ 与已配置的模型
- 源机器验证：Zed 1.33.0（AI 注释）/ v1.2 基线 Zed 1.31.0、Keil V5.23、ARMCC 5.06u4、clangd 23.1.0

---

## 0. 它解决什么问题

| 问题 | 原因 | 套件的解法 |
|---|---|---|
| Zed 里 F12 不能跳转 | Zed 依赖 clangd，但自动下载走 GitHub（被墙） | 自动下载 clangd（内置多个镜像地址，断点续传） |
| 跳转只在单文件内有效 | Keil 工程没有 `compile_commands.json` | 包装器在 clangd 启动前自动生成 |
| 不知道有没有编译错误 | Zed 不认 Keil 工程文件 | 任务调用 `UV4.exe` 编译，输出可点击的 `文件:行: 错误` |
| 侧栏全是 `.hex/.map/Objects` | 默认扫描整个目录 | `file_scan_exclusions` 只留源码 |
| `!=` 显示成 `≠` | 字体连字 | 关闭 `calt/liga/clig` |
| 缩进/格式化风格和 Keil 不一致 | 编辑器默认值不同 | 4 空格 + AStyle（参数照搬 Keil 的 ToolM） |

---

## 1. 环境要求

| 项 | 要求 | 说明 |
|---|---|---|
| 系统 | Windows 10 / 11 x64 | PowerShell 5.1（系统自带）即可 |
| Zed | 已安装 | 默认路径 `%LOCALAPPDATA%\Programs\Zed\Zed.exe` |
| Keil | MDK 5（`C:\Keil_v5\UV4\UV4.exe`） | 用于 F7 编译 |
| AStyle | `C:\Keil_v5\AStyle.exe` | Keil 安装时自带；没有则不能格式化 |
| 网络 | GitHub 可达性差也能装 | clangd 已内置，无需联网 |

---

## 2. 包内容

```
zed-keil-kit\
├─ install.ps1              一键安装（合并 Zed 配置 + 备份）
├─ verify.ps1               自检 30 项
├─ uninstall.ps1            还原 Zed 配置、删除套件
├─ bin\
│  ├─ clangd-wrap.ps1       clangd 启动包装器：自动生成 compile_commands.json
│  ├─ astyle-wrap.ps1       AStyle 外部格式化器桥接（stdin → 临时文件 → stdout）
│  ├─ keil-build.ps1        UV4 编译 + 日志解析（F7 调用它）
│  └─ keil-project-info.ps1 读取 .uvprojx，列出工程实际使用的文件
├─ config\
│  ├─ keymap.json           键位（Notepad++ 风格 + Ctrl+Alt+F + F7 + Alt+C/Alt+Q AI 注释）
│  └─ settings.fragment.jsonc  手动合并用片段
├─ skills\
│  └─ almost-embedded-c-style\  AI 注释规范（SKILL.md + references/）
├─ tools\
│  └─ keil2clangd.py        批量 .uvprojx → compile_commands.json（需 python）
└─ backup\                  安装时自动生成的配置备份
```

---

## 3. 安装

```powershell
# 解压后进入目录
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
```

常用参数：

| 参数 | 默认值 | 用途 |
|---|---|---|
| `-InstallDir` | `%LOCALAPPDATA%\Programs\zed-keil-kit` | 套件安装位置 |
| `-ZedConfigDir` | `%APPDATA%\Zed` | Zed 配置目录 |
| `-AstylePath` | 自动探测 | AStyle 非标准位置时指定 |
| `-ClangdZip` | 自动下载 | 用本地 zip 代替在线下载 |
| `-Mode fragment` | `merge` | 只解压，不动 Zed 配置 |
| `-SkipClangd` | — | 已有 clangd，跳过解压 |
| `-WithAI` | — | 配置 AI 注释模型：复用 DSH 的 Qwen Token Plan key，默认 deepseek-v4.1-flash |
| `-Force` | — | 覆盖已存在文件 |

退出码：`0` 成功 / `2` 成功但有告警（如找不到 AStyle）/ `1` 失败。

### 安装做了什么

1. 解压 clangd 到 `<InstallDir>\clangd\clangd_23.1.0\`
2. 复制脚本到 `<InstallDir>\bin\`
3. 写 `<InstallDir>\state\config.json`（记录 clangd / AStyle / Zed 路径）
4. **合并** `%APPDATA%\Zed\settings.json`：
   - `lsp.clangd.binary` → PowerShell + `clangd-wrap.ps1`
   - `file_scan_exclusions` → 追加 Keil 产物排除规则
   - `buffer_font_features` → 关闭连字
   - `languages.C` / `C++` → `tab_size 4`、AStyle 外部格式化器
5. **合并** `keymap.json`：Notepad++ 键位 + `Ctrl+Alt+F` + `F7` + `Alt+C` / `Alt+Q` AI 注释快捷键
6. **合并** `tasks.json`：`Keil: 编译 (Build)`、`Keil: 全量重编译 (Rebuild)`
7. 安装 `skills\almost-embedded-c-style\` 到 `%USERPROFILE%\.agents\skills\`（Zed / DSH 共用）
8. 加 `-WithAI` 时：把 `agent.default_model` / `agent.inline_assistant_model` 设为 `qwen-token-plan-cn/deepseek-v4.1-flash`，并写入 `language_models.openai_compatible.qwen-token-plan-cn`；存在 DSH 凭据时复用 `QWEN_TOKEN_PLAN_CN_API_KEY` 到用户环境变量（重启 Zed 生效）

所有被改的文件都会先备份到 `<InstallDir>\backup\*.bak-时间戳`。

---

## 4. 使用

### 4.1 打开工程

Zed 里 **Ctrl+K Ctrl+O**，选择**工程根目录**（含 `Project\Project.uvprojx` 的那一层）。

> 不要只打开 `Project\` 子目录——clangd 的 `compile_commands.json` 在上一层，打开子目录会导致跳转失效。

第一次打开任意 `.c` 文件后等 5–10 秒（clangd 建索引），之后就有补全和跳转。

### 4.2 代码导航

| 快捷键 | 作用 |
|---|---|
| **F12** | 跳转定义（跨文件） |
| **Alt+F12** | 侧栏预览定义 |
| **Shift+Alt+F12** | 查找所有引用 |
| **F2** | 重命名符号 |
| **Ctrl+T** | 全项目符号搜索 |
| **Ctrl+Shift+F** | 全项目文本搜索 |
| **Ctrl+Shift+E** | 文件树 |

### 4.3 格式化（AStyle）

| 快捷键 | 作用 |
|---|---|
| **Ctrl+Alt+F** | 格式化整个文件 |
| **Ctrl+Alt+Shift+F** | 只格式化选中部分 |

参数与 Keil 的 `ToolM` 完全一致：

```
-p -s4 -S -w -U --style=allman -H --pad-oper --pad-header --pad-comma
```

即：Allman 大括号、4 空格缩进、运算符两侧加空格、逗号后加空格、去括号内侧空格。

> 想"保存即格式化"：在 `settings.json` 的 `languages.C` 里加 `"format_on_save": "on"`。

### 4.4 编译（F7）

| 快捷键 | 作用 |
|---|---|
| **F7** | 增量编译（`UV4 -b`） |
| **Shift+F7** | 全量重编译（`UV4 -r`） |
| Shift+Alt+T | 任务列表（可选任一任务） |

输出示例：

```
==> 编译 Project.uvprojx
    UV4: C:\Keil_v5\UV4\UV4.exe
    日志: C:\Users\...\Temp\keil-build-Project.log

==> 诊断信息
C:\...\Source\User\main.c:2: error: #20: identifier "undefined_symbol_xyz" is undefined

==> 结果
    错误 1 个 / 警告 0 个    耗时 5.1s    UV4 退出码 2
```

- **Ctrl + 点击** `路径:行号:` 可跳转到出错位置
- 退出码：`0` 无错误 / `1` 仅警告 / `2` 有错误 / `3` 工程或工具链问题
- 日志写在 `%TEMP%`，**不污染工程目录**
- 编译本身会正常写 `Objects\`、`Listings\`（与在 Keil 里按 F7 相同）

可选参数（直接调脚本时）：

```powershell
powershell -File "%LOCALAPPDATA%\Programs\zed-keil-kit\bin\keil-build.ps1" `
  -Root "D:\proj" -Rebuild -Target "Modbus_SLK" -Uv4 "D:\Keil_v5\UV4\UV4.exe"
```

### 4.5 工程文件清单（Ctrl+Alt+P）

按 `Ctrl+Alt+P` 运行任务 `Keil: 工程文件清单`，读取当前工程的 `.uvprojx` 并输出：

1. **Target / 器件 / CPU**
2. **按 Group 列出工程包含的文件**（相对路径 + 类型 + 是否存在）
3. **统计**：工程文件数 vs 磁盘源码数，以及**磁盘上存在但未加入工程的源码**
4. **Include 路径**（标注哪些已不存在）与**宏定义**
5. **头文件分析**（`-Includes`）：哪些 `.h` 真正被 `#include` 到、哪些从未被包含

命令行直接运行：

```powershell
powershell -File "%LOCALAPPDATA%\Programs\zed-keil-kit\bin\keil-project-info.ps1" -Includes
# 输出 Markdown 报告
powershell -File "...\keil-project-info.ps1" -Includes -Markdown -OutFile report.md
```

示例输出（某 N32G031 工程）：

```
==> 工程包含的文件（42）
  [User] 7 个
      Source\User\main.c                                  C
      ...
==> 磁盘上存在但未加入工程的源码（16）
      Source\Libraries\DALIStack\src\dali.c
      ...
==> Include 路径（8）
    Source\Libraries\CMSIS\CM0\Core  <- 不存在
==> 头文件: 磁盘 64 个，实际被包含 57 个，从未被包含 7 个
```

### 4.6 只看代码

侧栏/搜索已自动排除：

```
Objects/ Listings/ Output/ DebugConfig/ build/ .cache/
*.map *.hex *.bin *.axf *.elf *.o *.obj *.lst *.crf *.dep *.lnp *.d
*.uvguix.* *.uvoptx
```

想临时搜被排除的内容，只能改 `file_scan_exclusions`。

### 4.7 AI 函数注释（Alt+C / Alt+Q）

先打开 Zed 的 AI 并确认已有可用模型（`agent: open settings`）。

| 快捷键 | 作用 |
|---|---|
| **Alt+C** | 选中一个或多个函数后按，按 `almost-embedded-c-style` R6 模板补全/修正英文注释条（不改代码） |
| **Alt+Q** | 不用先选：自动全选当前文件，打开同一提示词，对全文件所有函数执行 |

弹出已预填的 Inline Assistant 提示词后按回车发送；不满意可 `Ctrl+Z` 撤销。整文件在 836 行的 `adc.c` 上实测约 72 秒，去掉注释后代码与原文一致。

配置模型：推荐重跑 `install.ps1 -WithAI`，它会从 `%USERPROFILE%\.dsh\.credentials.yaml` 读取 `QWEN_TOKEN_PLAN_CN_API_KEY`（否则看同名环境变量）并写入用户环境变量，同时写好 `qwen-token-plan-cn` 的 OpenAI-compatible 配置；重启 Zed 后生效。不用 DSH 时可在 `agent: open settings` 里配其它模型。提示词在 `config/keymap.json`，可自行修改。

---

## 5. 校验

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\verify.ps1
```

有真实工程时做端到端验证（会在该工程目录生成 `compile_commands.json` 和清理脚本）：

```powershell
powershell ... -File .\verify.ps1 -ProjectDir "D:\zq\Firmware\...\AC88_Modbus_N31..."
```

检查项包括：clangd 可执行、包装器能拉起 clangd、AStyle 桥能格式化 `if(x!=0)`、
`settings.json` 含 `lsp.clangd.binary`/格式化器/连字开关/排除规则、
`keymap.json` 含 `ctrl-alt-f`、`f7`、`alt-c`、`alt-q`，`tasks.json` 含 Keil 任务，
`~/.agents/skills/almost-embedded-c-style/SKILL.md` 存在；
指定工程时 `compile_commands.json` 已生成且有内容。

预期输出：`All checks passed.`，退出码 0。

---

## 6. 常见问题

| 现象 | 原因 / 处理 |
|---|---|
| 安装时 clangd 下载失败 | 网络问题；用 `-ClangdZip <本地zip>` 重跑 |
| Zed 日志出现 `downloading ...clangd` 后失败 | 说明 `lsp.clangd.binary` 没生效；检查 settings.json 是否被正确合并，重启 Zed |
| 打开工程不跳转 | ① 打开的是工程根目录？② 命令面板执行 `Restart Language Server`；③ 看 `%LOCALAPPDATA%\Zed\keil-kit.log` 是否 `[ok]` |
| F7 没反应 | ① `tasks.json` 是否存在；② 工程根目录下有没有 `.uvprojx`；③ 命令面板搜 `task` 看列表 |
| F7 报 `找不到 UV4.exe` | Keil 不在默认路径；用 `-Uv4` 指定，或改脚本里的 `$candidates` |
| 中文注释乱码 | Keil 源码多为 GBK；Zed 右下角编码按钮切 `GB2312/GBK`，编辑前确认编码 |
| 按 Alt+C / Alt+Q 没反应 | 先在 `agent: open settings` 配置模型并重启 Zed；确认 `config/keymap.json` 已合并；若 Alt+Q 的 `action::Sequence` 没生效，可手工 `Ctrl+A` 后按 Alt+C |
| AI 注释没改对 | `Ctrl+Z` 撤销；全文件比单函数慢很多，先拿一个函数试 |
| 缩进忽宽忽窄 | AStyle 输出 4 空格；确保 `languages.C.hard_tabs` 为 `false` |
| 手改 `.ps1` 后语法报错 | 含中文的 ps1 必须存 **UTF-8 with BOM**（PowerShell 5.1 否则按 GBK 解析） |

---

## 7. 卸载 / 回滚

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\uninstall.ps1
#   -KeepConfig  只删套件，保留 Zed 配置
#   -KeepFiles   只还原 Zed 配置，保留套件文件
```

还原来源是 `<InstallDir>\backup\` 里最新的 `settings.json.*.bak` / `keymap.json.*.bak` / `tasks.json.*.bak`。

工程目录里的 `compile_commands.json`、`.cache\`、`clean-zed-artifacts.cmd` 不会被卸载脚本删除——
这些是"打开工程时按需生成"的，上传源码前双击 `clean-zed-artifacts.cmd` 即可一并清理（它连自己一起删）。

---

## 8. 附录

### 8.1 手动合并模式

```powershell
powershell ... -File .\install.ps1 -Mode fragment
```

只解压、不动 Zed 配置，然后参考 `<InstallDir>\config\settings.fragment.jsonc`
把 `<KIT>` 替换成实际安装路径，手工合并进 `settings.json`。

### 8.2 批量生成 compile_commands.json

工程层级较深（`.uvprojx` 在两层以上）时包装器扫不到，可手动：

```powershell
python <InstallDir>\tools\keil2clangd.py "D:\zq\Firmware" --cpu cortex-m0
```

### 8.3 关键脚本说明

| 脚本 | 触发时机 | 行为 |
|---|---|---|
| `clangd-wrap.ps1` | Zed 启动 clangd 时 | 扫描当前目录及一层子目录的 `.uvprojx`；`compile_commands.json` 缺失或比工程旧则重建；生成 `clean-zed-artifacts.cmd`；透传参数启动真正的 clangd |
| `astyle-wrap.ps1` | 按 Ctrl+Alt+F 时 | 标准输入 → 临时 .c → AStyle → 标准输出；CRLF 与编码原样保留 |
| `keil-build.ps1` | 按 F7 时 | 调 `UV4 -b/-r -j0 -o`，解析日志为 `绝对路径:行: 级别: 消息`，统计错误/警告并返回退出码 |

### 8.4 对 Keil 工程的影响

| 新增文件 | 来源 | 说明 |
|---|---|---|
| `compile_commands.json` | 套件 | 给 clangd 的编译参数，µVision 不读 |
| `.cache\clangd\` | clangd | 索引缓存（约 1 MB） |
| `clean-zed-artifacts.cmd` | 套件 | 一键清理脚本，双击后自删 |

**`.uvprojx` / `.uvoptx` / 源码不会被修改。** 若工程纳入版本控制，把 `compile_commands.json` 和 `.cache/` 加入 `.gitignore`。