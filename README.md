# zed-keil-kit

把 [Zed](https://zed.dev) 变成**能读 Keil MDK 工程**的编辑器：跨文件跳转、代码补全、AStyle 格式化、按 `F7` 编译看错误；v1.3 增加按 `Alt+C` / `Alt+Q` 用 DeepSeek 按 `almost-embedded-c-style` 补全函数注释。

面向嵌入式开发者——尤其是国内网络环境下 GitHub 直连不畅、Zed 自带 clangd 下载失败的场景。

## v1.3.2 更新（2026-12-29）

- 纠正 v1.3.1 的键位调整：**选区注释恢复为 `Alt+C`**。
- **整文件注释从 `Alt+A` 改为 `Alt+Q`**：`Alt+A` 与微信默认截图快捷键冲突。
- 从 v1.3 或 v1.3.1 升级：重跑 `install.ps1` 即可（会先备份 keymap，自动移除旧的 `Alt+A` / `Alt+M` 注释绑定，补齐 `Alt+C` / `Alt+Q`）。

## v1.3.1 更新（2026-12-29，已被 v1.3.2 取代）

- 该版本曾误将选区注释改为 `Alt+M`；请直接升级到 v1.3.2。

## v1.3 更新（2026-12-29）

- **AI 函数注释**：`Alt+C` 补选区（单/多个函数），`Alt+Q` 自动全选并注释整个文件；内置 `almost-embedded-c-style` skill 与 DeepSeek V4.1 Flash 提示词。
- 安装器新增 `-WithAI`：复用 DSH 的 Qwen Token Plan 凭据，配置 `deepseek-v4.1-flash` 为默认模型和 Inline Assistant 模型。
- 包含 v1.2 之后的 `Ctrl+Alt+P` 工程文件清单、clangd 下载加固与文档更新。
- 修复安装器漏拷贝 `bin\keil-build.ps1` / `bin\keil-project-info.ps1`（全新安装时 F7 / Ctrl+Alt+P 找不到脚本）。

<p align="center">
  <em>Zed 1.30+ · Windows 10/11 x64 · Keil MDK 5 · PowerShell 5.1</em>
</p>

---

## 解决什么问题

| 痛点 | 原因 | 本项目的做法 |
|---|---|---|
| F12 跳不动 | Zed 依赖 clangd，自动下载走 GitHub，国内基本失败 | 内置多镜像下载逻辑，自动装 clangd |
| 只在单文件内跳转 | Keil 工程没有 `compile_commands.json` | 包装器在 clangd 启动前自动生成 |
| 不知道代码有没有编译错误 | Zed 不认 `.uvprojx` | `F7` 调 `UV4.exe` 编译，错误按 `文件:行: 错误` 输出，可点击跳转 |
| 侧栏全是 `.hex/.map/Objects` | 默认全目录扫描 | 排除编译产物，只留源码 |
| `!=` 显示成 `≠` | 字体连字 | 关闭 `calt/liga/clig` |
| 缩进风格和 Keil 不一致 | 编辑器默认值不同 | 4 空格 + AStyle（参数照搬 Keil 的 ToolM） |
| 不知道工程实际用了哪些文件 | 只能去 µVision 里一个个展开 Group | `Ctrl+Alt+P` 读取 `.uvprojx`，列出工程文件 / 未使用文件 / 头文件引用 |
| 写函数注释反复抄格式 | 要求 `////` + `@brief/@param/@retval`，还要和签名一致 | `Alt+C` / `Alt+Q` 用 DeepSeek V4.1 Flash 按 `almost-embedded-c-style` 自动生成/修正注释条 |

---

## 快速开始

```powershell
# HTTPS 不通时用 SSH（github.com:22 一般可用），或直接下载 Release 里的 zip
git clone git@github.com:ZHANG12345767/zed-keil-kit.git
cd zed-keil-kit
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\verify.ps1
```

看到 `All checks passed.` 后**重启 Zed**，然后：

1. `Ctrl+K Ctrl+O` 打开 **Keil 工程根目录**（含 `Project\Project.uvprojx` 的那一层）
2. 打开任意 `.c` 文件，等 5–10 秒建立索引
3. 开始用：

| 快捷键 | 作用 |
|---|---|
| `F12` / `Alt+F12` / `Shift+Alt+F12` | 跳转定义 / 侧栏预览 / 查找引用 |
| `F2` | 重命名符号 |
| `Ctrl+T` | 全项目符号搜索 |
| `Ctrl+Shift+F` | 全项目文本搜索 |
| `Ctrl+Alt+F` / `Ctrl+Alt+Shift+F` | AStyle 格式化全文 / 选区 |
| **`F7`** / **`Shift+F7`** | Keil 增量编译 / 全量重编译 |
| **`Ctrl+Alt+P`** | 生成工程文件清单（工程文件、未使用源码、头文件包含分析） |
| **`Alt+C`** | AI 函数注释：补选中函数（也可手工多选/全选） |
| **`Alt+Q`** | AI 函数注释：自动全选当前文件并注释整个文件 |

编译输出示例：

```
==> 编译 Project.uvprojx
    UV4: C:\Keil_v5\UV4\UV4.exe
   日志: C:\Users\...\Temp\keil-build-Project.log

==> 诊断信息
C:\...\Source\User\main.c:2: error: #20: identifier "undefined_symbol_xyz" is undefined

==> 结果
   错误 1 个 / 警告 0 个    耗时 5.1s    UV4 退出码 2
```

`Ctrl + 点击` 那条 `路径:行号:` 即可跳到出错位置。

### AI 函数注释（v1.3）

先在 Zed 中打开 AI 并确认有可用模型（`agent: open settings`）。

| 快捷键 | 行为 |
|---|---|
| **`Alt+C`** | 选中函数后按，按 `almost-embedded-c-style` 的 R6 注释条补全或修正注释；只改注释，不改代码 |
| **`Alt+Q`** | 不用先选择：自动全选当前文件，再打开同一套 Inline Assistant 提示词，对整个文件执行 |

- 按快捷键后会弹出已填好的提示词，按回车发送；完成后不满意可 `Ctrl+Z` 撤销。
- 整文件在 836 行的 `adc.c` 上实测约 72 秒，去掉注释后代码与原文一致；文件越大越慢。
- 提示词在 `config/keymap.json`，可按自己的规范改。
- 推荐用 `install.ps1 -WithAI` 配置模型：它从 DSH 的 `%USERPROFILE%\.dsh\.credentials.yaml` 读取 `QWEN_TOKEN_PLAN_CN_API_KEY`（读不到再查同名环境变量）并写入用户环境变量；同时写入 `language_models.openai_compatible.qwen-token-plan-cn`，把 `agent.default_model` / `agent.inline_assistant_model` 设为 `deepseek-v4.1-flash`。**重启 Zed** 才读取新的环境变量。
- 不用 DSH 时，在 `agent: open settings` 里配置任意模型（如 OpenAI-compatible）即可；快捷键提示词不依赖具体 provider。

---

## 安装参数

| 参数 | 默认值 | 说明 |
|---|---|---|
| `-InstallDir` | `%LOCALAPPDATA%\Programs\zed-keil-kit` | 套件安装位置 |
| `-ZedConfigDir` | `%APPDATA%\Zed` | Zed 配置目录 |
| `-AstylePath` | 自动探测 | AStyle 不在 `C:\Keil_v5\AStyle.exe` 时指定 |
| `-ClangdZip` | 自动下载 | 用本地 zip 代替在线下载 |
| `-Mode fragment` | `merge` | 只解压，不改 Zed 配置（输出手动合并片段） |
| `-SkipClangd` | — | 已有 clangd，跳过安装 |
| `-WithAI` | — | 配置 DeepSeek V4.1 Flash 注释模型（复用 DSH 的 Qwen Token Plan key，见上） |

安装器会**先备份**再修改，备份在 `<InstallDir>\backup\*.bak-时间戳`。

---

## 它改了什么

**`%APPDATA%\Zed\settings.json`**

- `lsp.clangd.binary` → PowerShell + `bin\clangd-wrap.ps1`
- `file_scan_exclusions` → 追加 Keil 产物规则
- `buffer_font_features` → 关闭连字
- `languages.C` / `C++` → `tab_size: 4` + AStyle 外部格式化器
- 加 `-WithAI` 时：`agent.default_model` / `agent.inline_assistant_model` → `qwen-token-plan-cn/deepseek-v4.1-flash`，并新增 `language_models.openai_compatible.qwen-token-plan-cn`

**`%APPDATA%\Zed\keymap.json`**

- Editor 块：Notepad++ 风格键位 + `Ctrl+Alt+F` 格式化
- Workspace 块：`F7` / `Shift+F7` 编译
- `Editor && mode == full` 块：`Alt+C` 选区注释、`Alt+Q` 全文件注释（AI，v1.3）

**`%APPDATA%\Zed\tasks.json`**

- `Keil: 编译 (Build)`、`Keil: 全量重编译 (Rebuild)`

**`%USERPROFILE%\.agents\skills\almost-embedded-c-style\`**

- `SKILL.md` + `references/`：`almost-embedded-c-style` 规范；Zed Agent 可用 `/almost-embedded-c-style`，DSH 也会扫描这个目录

---

## 原理

```
Zed ──启动 clangd──► bin\clangd-wrap.ps1
                        ├─ 扫描当前目录（及一层子目录）的 .uvprojx
                        ├─ compile_commands.json 缺失/过期 → 重新生成
                        ├─ 生成 clean-zed-artifacts.cmd（上传前一键清理）
                        └─ 启动真正的 clangd（透传参数与 stdio）

Zed ──Ctrl+Alt+F──► bin\astyle-wrap.ps1
                        └─ stdin → 临时 .c → AStyle → stdout（CRLF/编码原样保留）

Zed ──F7──────────► bin\keil-build.ps1
                        └─ UV4 -b/-r -j0 -o 日志 → 解析为 路径:行: 级别: 消息

Zed ──Ctrl+Alt+P──► bin\keil-project-info.ps1
                        └─ 解析 .uvprojx → 文件清单 / 未使用文件 / #include 传递分析
```

---

## 对 Keil 工程的影响

安装器**不修改** `.uvprojx` / `.uvoptx` / 源码。打开工程后会在工程根目录产生：

| 文件 | 来源 | 说明 |
|---|---|---|
| `compile_commands.json` | 本项目 | 给 clangd 的编译参数，µVision 不读 |
| `.cache\clangd\` | clangd | 索引缓存，约 1 MB |
| `clean-zed-artifacts.cmd` | 本项目 | 双击即可清掉上面两项并自删 |

建议把 `compile_commands.json`、`.cache/` 加入 `.gitignore`。

---

## 卸载 / 回滚

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\uninstall.ps1
#   -KeepConfig  只删套件，保留 Zed 配置
#   -KeepFiles   只还原 Zed 配置，保留套件文件
```

---

## 常见问题

| 现象 | 处理 |
|---|---|
| 安装时 clangd 下载失败 | 手动下载 [clangd 23.1.0](https://github.com/clangd/clangd/releases/download/23.1.0/clangd-windows-23.1.0.zip)（或镜像 `https://ghfast.top/<同地址>`），`-ClangdZip <路径>` 重跑 |
| 打开工程不跳转 | 确认打开的是工程**根目录**；命令面板 `Restart Language Server`；看 `%LOCALAPPDATA%\Zed\keil-kit.log` |
| F7 没反应 | 确认 `%APPDATA%\Zed\tasks.json` 存在、工程目录有 `.uvprojx`；命令面板搜 `task` |
| 中文注释乱码 | Keil 源码多为 GBK，Zed 右下角切换到 `GB2312/GBK` |
| 改 ps1 后语法报错 | 含中文的 `.ps1` 必须存 **UTF-8 with BOM** |

更多细节见 [`docs/MIGRATION.md`](docs/MIGRATION.md)。

---

## 许可证与致谢

本项目代码：[MIT](LICENSE)。

第三方组件（不随仓库分发，由脚本按需下载）：

- [clangd](https://github.com/clangd/clangd) — Apache License 2.0 with LLVM Exceptions
- [Artistic Style](https://astyle.sourceforge.net/) — MIT，随 Keil 安装，不在本仓库内
- [Keil MDK](https://www.keil.com/) — 商业软件，本项目仅调用其命令行

本项目与 ARM/Keil、Zed Industries 均无隶属关系。