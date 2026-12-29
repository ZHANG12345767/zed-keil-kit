# 模板与正反例

## 1. `.c` 骨架

```c
////////////////////////////////////////////////////////////////////////////////
/// @file    comm.c
/// @brief   Host protocol over UART: frame RX/TX and command dispatch.
////////////////////////////////////////////////////////////////////////////////

#define _COMM_C_

/* Files includes */
#include "main.h"
#include "comm.h"
#include "usart.h"
#include "adc.h"
#include <string.h>

/* Private macro ------------------------------------------------------------*/
/* Private variables --------------------------------------------------------*/
static uint8_t u8_chn_mod;
static uint16_t u16_off_time_cnt;

/* Private function prototypes ----------------------------------------------*/
static void Com_Frame_Build(uint8_t *pu8_buf, uint8_t u8_len);

////////////////////////////////////////////////////////////////////////////////
/// @brief   Send one acknowledge frame
/// @param   data      [in] payload, max ACK_DATA_MAX_LEN bytes
/// @param   cmd_type  [in] command id (low nibble of the command byte)
/// @param   data_len  [in] payload length
/// @retval  None.
////////////////////////////////////////////////////////////////////////////////
static void Send_Com_Ack_Response(const uint8_t *const data, uint8_t cmd_type, uint8_t data_len)
{
    uint8_t  u8_ack_buff[ACK_FRAME_MAX_LEN] = {0};
    uint8_t  u8_len = 0;
    uint8_t  u8_crc = 0;
    uint8_t  u8_data_len = (data_len > ACK_DATA_MAX_LEN) ? ACK_DATA_MAX_LEN : data_len;

    u8_ack_buff[u8_len++] = COM_SYNC_BYTE;
    u8_ack_buff[u8_len++] = COM_CTRL_ACK | (u8_data_len << COM_CTRL_LEN_POS);
    u8_ack_buff[u8_len++] = COM_CMD_ACK | cmd_type;

    for (uint8_t i = 0; i < u8_data_len; i++)
    {
        u8_ack_buff[u8_len++] = data[i];
    }

    for (uint8_t i = 1; i < u8_len; i++)   // not include sync byte
    {
        u8_crc += u8_ack_buff[i];
    }
    u8_ack_buff[u8_len++] = u8_crc;

    Usart_Send_Len(u8_ack_buff, u8_len);
}

/* Public functions ---------------------------------------------------------*/
////////////////////////////////////////////////////////////////////////////////
/// @brief   Main task of comm module, call it every main loop
/// @param   None.
/// @retval  None.
////////////////////////////////////////////////////////////////////////////////
void Com_Main_Task(void)
{
    Com_Int_Rx_Task();
    Com_Int_Tx_Task();
}
/* End of File --------------------------------------------------------------*/
```

要点：

- 段落用小节注释分隔，顺序固定，阅读时能直接跳段。
- 私有函数先声明原型再定义，避免定义顺序影响调用位置。
- 入口任务只做「按顺序调用子任务」，不塞业务逻辑。

## 2. `.h` 骨架

```c
////////////////////////////////////////////////////////////////////////////////
/// @file    comm.h
/// @brief   Host protocol over UART: public interface.
////////////////////////////////////////////////////////////////////////////////

#ifndef COMM_H
#define COMM_H

#include "n32g031.h"

/* command id */
#define STD_QUERY       0x00
#define INFO_SEND       0x01
#define DATA_TRANS      0x02
#define IOT_CTL         0x03
#define VOT_CTL         0x04

/* frame layout */
#define COM_SYNC_BYTE      0x55
#define COM_LEN_POS        4       /* payload length sits in high nibble */
#define COM_LEN_MASK       0x0F
#define COM_FRAME_OVERHEAD 3       /* sync + ctrl + cmd */
#define ACK_DATA_MAX_LEN   15
#define ACK_FRAME_MAX_LEN  32

void Com_Init(void);
void Com_Main_Task(void);
uint8_t Chn_Is_Open_Load(void);

#endif /* COMM_H */
```

要点：

- 保护宏用 `COMM_H`，不以双下划线开头。
- `.h` 只放：配置宏、类型、对外函数原型、`extern` 变量。不放 `static`、不放函数体。
- 每个对外函数都要在 `.h` 里有原型；`.c` 里定义但 `.h` 没原型的函数，要么加 `static`，要么补原型。

## 3. 注释条模板

```c
////////////////////////////////////////////////////////////////////////////////
/// @brief  Read one ADC channel with oversampling
/// @param  u8_ch    [in]  channel index, 0..CHN_NUM-1
/// @param  pu32_val [out] result, valid only when return 0
/// @retval 0    success
/// @retval -1   channel out of range
////////////////////////////////////////////////////////////////////////////////
```

- 分隔线宽度 80 列，同一文件统一。
- 参数写方向 `[in]`/`[out]`/`[in,out]`。
- 无参数写 `@param  None.`；无返回值写 `@retval None.`。有返回值时不要写 `None.`。

## 4. 位域 union 模板

```c
typedef union {
    uint8_t u8_val;
    struct {
        uint8_t in_uv_flag : 1;
        uint8_t in_ov_flag : 1;
        uint8_t reserved   : 6;
    } bits;
} err_ack_u;
```

用于状态字、寄存器映射。**不要**用它解析串口字节流：位序依赖编译器，跨平台会错。字节流用移位：

```c
uint16_t u16_val = (uint16_t)(((uint16_t)pu8_buf[0] << 8) | pu8_buf[1]);
```

## 5. Before → After

### 5.1 单条语句的 `if`

```c
/* before */
if (data_len > ACK_DATA_MAX_LEN)
    u8_data_len = ACK_DATA_MAX_LEN;

/* after（允许：单条语句免大括号） */
if (data_len > ACK_DATA_MAX_LEN)
    u8_data_len = ACK_DATA_MAX_LEN;

/* 两条语句就必须加大括号 */
if (data_len > ACK_DATA_MAX_LEN)
{
    u8_data_len = ACK_DATA_MAX_LEN;
    u8_truncated = 1;
}
```

### 5.2 只读参数加 `const`

```c
/* before */
static void Send_Com_Ack_Response(uint8_t * data, uint8_t cmd_type, uint8_t data_len)

/* after */
static void Send_Com_Ack_Response(const uint8_t *const data, uint8_t cmd_type, uint8_t data_len)
```

### 5.3 指针星号与强转空格

```c
/* before */
uint8_t * data;
uint8_t u8_x = (uint8_t) g.opt_para.val.iin;

/* after */
uint8_t *data;
uint8_t u8_x = (uint8_t)(g.opt_para.val.iin);
```

### 5.4 魔数换宏

```c
/* before */
u8_ack_buff[u8_len++] = 0x55;
u8_ack_buff[u8_len++] = 0x0F | (u8_data_len << 4);
if (u8_uvp_flg == 1)
    u8_ack_buff[u8_len - 1] |= 0x01;

/* after */
u8_ack_buff[u8_len++] = COM_SYNC_BYTE;
u8_ack_buff[u8_len++] = COM_CTRL_ACK | (u8_data_len << COM_LEN_POS);
if (u8_uvp_flg)
    u8_ack_buff[u8_len - 1] |= ACK_FLAG_UVP;
```

### 5.5 注释条写准

```c
/* before —— 函数做 A，注释说 B，参数写 None */
////////////////////////////////////////////////////////////////////////////////
/// @brief  initialize ADC GPIO pin
/// @param  None.
/// @retval None.
////////////////////////////////////////////////////////////////////////////////
static void Send_Com_Ack_Response(uint8_t * data, uint8_t cmd_type, uint8_t data_len)

/* after */
////////////////////////////////////////////////////////////////////////////////
/// @brief  Build and send one acknowledge frame
/// @param  data      [in] payload, max ACK_DATA_MAX_LEN bytes
/// @param  cmd_type  [in] command id
/// @param  data_len  [in] payload length
/// @retval None.
////////////////////////////////////////////////////////////////////////////////
```

### 5.6 ISR 共享变量加 `volatile`

```c
/* before —— ISR 里置位，主循环里读，没有 volatile */
typedef struct { uint8_t uart_int_rx_finish : 1; } flg_t;
g_type g;

/* after */
typedef struct { volatile uint8_t uart_int_rx_finish : 1; } flg_t;
extern volatile g_type g;
```