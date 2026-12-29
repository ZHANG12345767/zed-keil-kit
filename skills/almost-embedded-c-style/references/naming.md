# 命名规则

## 1. 位宽前缀（变量、数组、结构体成员）

前缀直接说明位宽和符号性，读代码时不必回查声明。

| 前缀 | 类型 | 说明 |
|---|---|---|
| `u8_` / `u16_` / `u32_` | `uint8_t` / `uint16_t` / `uint32_t` | 无符号，默认选择 |
| `s8_` / `s16_` / `s32_` | `int8_t` / `int16_t` / `int32_t` | 有符号，只有真需要负数时用 |
| `pu8_` / `pu16_` | 指针 | 指针指向无符号数据 |
| `b_` | `bool` / 逻辑标志 | 单比特或真假判断 |

规则：

- 局部变量、静态变量、文件作用域变量、结构体成员、数组都带前缀。
- 结构体成员在协议/寄存器映射里可以省前缀，因为类型已经在定义处写明；一旦省略，同一结构体内统一省略。
- 循环索引 `i`、`j`、`k` 和函数参数名允许不带前缀和位宽前缀。
- 只在被其他模块使用（`.h` 里 `extern`）的变量加 `g_`；模块内 `static` 变量不加 `g_`。

```c
/* good */
static uint16_t u16_off_time_cnt;
uint8_t u8_chn_mod;
uint8_t      u8_data_len;
uint16_t     u16_crc_calc;

/* bad */
uint16_t offTime;        /* 缺位宽前缀 + 大小写混用 */
static uint8_t g_ini_cnt; /* 模块内 static 却加了 g_ */
```

## 2. 函数命名

结构：模块或动作前缀在最前，后接若干语义段；每个单词首字母大写，单词之间（包括前缀与后续段之间）都用下划线分隔，例如 `Com_Int_Tx_Task`、`Send_Com_Ack_Response`、`Chn_Is_Open_Load`。缩写沿用模块既有写法（如 `OVP`、`IC`）。

| 动词 | 用途 | 例 |
|---|---|---|
| `Init` | 上电初始化一次 | `Com_Init`、`Led_Init` |
| `Task` | 周期调用的任务体 | `Com_Int_Tx_Task`、`FSM_Ctrl_Task` |
| `Handle` | 处理一帧/一个事件 | `Com_Data_Handle` |
| `Send` / `Recv` | 收发 | `Send_Com_Frame` |
| `Get` / `Set` | 读写参数 | `Chn_Get_Load` |
| `Is_` / `Has_` | 返回布尔 | `Chn_Is_Open_Load` |
| `Ctrl` | 控制动作 | `Dim_Cmd_To_IC` |
| `Calc` | 纯计算 | `Calc_Crc8` |

规则：

- 模块内部函数也遵守同样命名，只是额外 `static`；不要用 `foo_` 小写前缀混排。
- 文件名与模块前缀一致：`comm.c` → `Com_*`。
- 返回布尔的判定函数以 `Is_`/`Has_`/`Can_` 开头。
- 回调/中断处理函数跟仓库既有命名走（如 `USART1_IRQHandler` 由启动文件决定，不受本节约束）。

## 3. 宏与常量

- 全部 UPPER_SNAKE，带模块前缀：`COM_DELAY_TIME`、`UART_IN_RX_BUF_LEN`、`ACK_DATA_MAX_LEN`。
- 数值常量优先 `#define` 或 `enum`；一组相关常量用 `enum` 归类，便于调试器显示名字。
- 长度类以 `_LEN` 结尾、超时以 `_TIME`/`_TIMEOUT` 结尾、上限以 `_MAX` 结尾。
- 十六进制一律 `0x01`；禁止 `01`、`010`（八进制陷阱）。
- 协议常量按语义拆开，不要 `#define CMD_1 0x01` 这种无意义编号；用 `STD_QUERY`、`INFO_SEND`。

## 4. 类型

- 自定义类型统一 `_t` 后缀：`state_t`、`flg_t`、`val_t`、`cfg_1_t`。
- 枚举类型名 `_t` 结尾，枚举值 UPPER_SNAKE 带模块前缀：`COM_STATE_IDLE`。
- 位域 union：`union` 名字用 `_u` 结尾，位域成员用 snake_case（`bits.in_uv_flag`）。
- 不加 `_t` 的例外：已有厂商 SDK 的 `typedef`（`GPIO_Module` 之类）保持原样。

## 5. 一致性与例外

- 同一模块内，同一类对象只能有一种写法。出现 `u8_data_buff` 和 `data_buff` 并存时，以带前缀的为规范。
- 参数名可省前缀，但**同一文件内**不能一半带一半不带。
- 历史拼写错误不要照抄进新代码，也不要顺手改老代码；新增代码用正确拼写。

## 6. 拼写纠正表

| 错误 | 正确 |
|---|---|
| `SAMPLEING_MODE` | `SAMPLING_MODE` |
| `DIIMMING` | `DIMMING` |
| `IAP_TRAN_FRAME_DATA_SISE` | `IAP_TRAN_FRAME_DATA_SIZE` |
| `Buaderate` / `buaderate` | `Baudrate` / `baudrate` |
| `lenths` / `lenth` | `length` |
| `recived` / `reviced` | `received` |
| `covnert` / `convet` | `convert` |
| `ture` / `flase` | `true` / `false` |
| `enabel` / `disabel` | `enable` / `disable` |
| `interupt` | `interrupt` |
| `triger` | `trigger` |
| `singal` | `signal` |

新代码出现上表左列即为「必须修」；老代码不动，除非用户要求统一。
