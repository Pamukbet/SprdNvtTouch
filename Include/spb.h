/*++
    Copyright (c) Microsoft Corporation. All Rights Reserved. 
    Sample code. Dealpoint ID #843729.

    Module Name: 

        spb.h

    Abstract:

        This module contains the touch driver I2C helper definitions.

    Environment:
 
        Kernel Mode

    Revision History:

--*/

#pragma once

#include <wdm.h>
#include <wdf.h>

#ifndef NVT_PORT_TYPES_DEFINED
#define NVT_PORT_TYPES_DEFINED
typedef ULONG_PTR UINTN;
#ifndef BIT0
#define BIT0  0x00000001U
#define BIT1  0x00000002U
#define BIT2  0x00000004U
#define BIT3  0x00000008U
#define BIT4  0x00000010U
#define BIT5  0x00000020U
#define BIT6  0x00000040U
#define BIT7  0x00000080U
#define BIT8  0x00000100U
#define BIT9  0x00000200U
#define BIT10 0x00000400U
#define BIT11 0x00000800U
#define BIT12 0x00001000U
#define BIT13 0x00002000U
#define BIT14 0x00004000U
#define BIT15 0x00008000U
#endif
#endif

#define DEFAULT_SPB_BUFFER_SIZE 64

//
// SPB (I2C) context
//

typedef struct _SPB_CONTEXT
{
    WDFIOTARGET SpbIoTarget;
    LARGE_INTEGER I2cResHubId;
    WDFMEMORY WriteMemory;
    WDFMEMORY ReadMemory;
    WDFWAITLOCK SpbLock;
    // === SPI MMIO (UMS512) ===
    PVOID SpiBase;
    PVOID ApbEbSet;
    PVOID GpioBase;
} SPB_CONTEXT;

NTSTATUS 
SpbReadDataSynchronously(
    _In_ SPB_CONTEXT *SpbContext,
    _In_ UCHAR Address,
    _In_reads_bytes_(Length) PVOID Data,
    _In_ ULONG Length,
    IN BOOLEAN hack
    );

VOID
SpbTargetDeinitialize(
    IN WDFDEVICE FxDevice,
    IN SPB_CONTEXT *SpbContext
    );

NTSTATUS
SpbTargetInitialize(
    IN WDFDEVICE FxDevice,
    IN SPB_CONTEXT *SpbContext
    );

NTSTATUS
SpbWriteDataSynchronously(
    IN SPB_CONTEXT *SpbContext,
    IN UCHAR Address,
    IN PVOID Data,
    IN ULONG Length
    );

// === SPI MMIO + NVT protokolu (UMS512) ===
NTSTATUS NvtSpiInit(SPB_CONTEXT* Ctx);
NTSTATUS NvtSpiSetPage(SPB_CONTEXT* Ctx, UINT32 Addr23);
NTSTATUS NvtSpiRead(SPB_CONTEXT* Ctx, UINT32 Addr23, UINT8* Buf, UINTN Len);
NTSTATUS NvtSpiWrite(SPB_CONTEXT* Ctx, UINT32 Addr23, const UINT8* Data, UINTN Len);
NTSTATUS NvtSpiWriteRaw(SPB_CONTEXT* Ctx, const UINT8* Tx, UINT8* Rx, UINTN Len);
