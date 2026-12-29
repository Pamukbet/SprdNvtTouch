#pragma once
#include <ntddk.h>
#include <spb.h>

#define NVT_RST_GPIO_LINE  145U
#define GPIO_BANK_SIZE     0x80U
#define GPIO_PER_BANK      16U

VOID HwGpioOut(SPB_CONTEXT* C, UINT32 Line, BOOLEAN Value);
VOID HwTouchReset(SPB_CONTEXT* C);
BOOLEAN HwChipIdOk(SPB_CONTEXT* C);
BOOLEAN HwDownloadFirmware(SPB_CONTEXT* C);
BOOLEAN HwCheckResetState(SPB_CONTEXT* C, UINT8 CheckState);

VOID NvtDiag(PCWSTR Name, ULONG Val); /*T3H*/
