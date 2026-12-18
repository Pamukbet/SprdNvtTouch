#ifndef __NT36XXX_FW_UPDATE_UEFI_H__
#define __NT36XXX_FW_UPDATE_UEFI_H__

#include <ntddk.h>

#define NT36523_EVENT_BUF_ADDR         0x2FE00U
#define NT36523_BOOT_RDY_ADDR          0x3F10DU
#define NT36523_BLD_CRC_EN_ADDR        0x3F30EU
#define NT36523_DMA_CRC_EN_ADDR        0x3F136U
#define NT36523_BLD_ILM_DLM_CRC_ADDR   0x3F133U
#define NT36523_DMA_CRC_FLAG_ADDR      0x3F134U
#define NT36523_ILM_LENGTH_ADDR        0x3F118U
#define NT36523_DLM_LENGTH_ADDR        0x3F130U
#define NT36523_ILM_DES_ADDR           0x3F128U
#define NT36523_DLM_DES_ADDR           0x3F12CU
#define NT36523_G_ILM_CHECKSUM_ADDR    0x3F100U
#define NT36523_G_DLM_CHECKSUM_ADDR    0x3F104U
#define NT36523_R_ILM_CHECKSUM_ADDR    0x3F120U
#define NT36523_R_DLM_CHECKSUM_ADDR    0x3F124U
#define NT36523_BLD_DES_ADDR           0x3F114U
#define NT36523_BLD_LENGTH_ADDR        0x3F138U

#define EVENT_MAP_HOST_CMD             0x50U
#define EVENT_MAP_HANDSHAKING          0x51U
#define EVENT_MAP_RESET_COMPLETE       0x60U
#define EVENT_MAP_FWINFO               0x78U
#define EVENT_MAP_PANEL                0x8FU
#define EVENT_MAP_PROJECTID            0x9AU

#define RESET_STATE_INIT               0xA0U
#define RESET_STATE_MAX                0xAFU

#define NVT_FW_TRANSFER_LEN            128U
#define NVT_FW_MAX_PARTITIONS          32U

typedef struct {
  CHAR8     Name[12];
  UINT32    BIN_addr;
  UINT32    SRAM_addr;
  UINT32    Size;
  UINT32    Crc;
} NVT_BIN_MAP;

#endif
