#!/bin/bash
set -e
cd ~/SprdNvtTouch

echo "[1/9] Firmware header kopyalaniyor..."
cp ~/edk2-sprd/Silicon/Spreadtrum/ums512/Drivers/SprdNvtSpiProbeDxe/nt36523b_fw.h src/hw/ 2>/dev/null || { mkdir -p src/hw; cp ~/edk2-sprd/Silicon/Spreadtrum/ums512/Drivers/SprdNvtSpiProbeDxe/nt36523b_fw.h src/hw/; }

echo "[2/9] nt36xxx_fw_update_uefi.h olusturuluyor..."
cat > src/hw/nt36xxx_fw_update_uefi.h << 'EOF'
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
EOF

echo "[3/9] hw.h olusturuluyor..."
cat > src/hw.h << 'EOF'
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
EOF

echo "[4/9] hw.c olusturuluyor (firmware download dahil)..."
cat > src/hw.c << 'EOF'
#include <ntddk.h>
#include <spb.h>
#include <hw.h>
#include "hw/nt36523b_fw.h"
#include "hw/nt36xxx_fw_update_uefi.h"

#define GPIO_DATA  0x00
#define GPIO_DMSK  0x04
#define GPIO_DIR   0x08
#define GPIO_INEN  0x28

static NVT_BIN_MAP mBinMap[NVT_FW_MAX_PARTITIONS];
static UINT32 mPartition = 0;

static VOID GpioBit(SPB_CONTEXT* C, UINT32 Line, UINT32 Reg, BOOLEAN Set) {
    UINT32 addr = ((Line / GPIO_PER_BANK) * GPIO_BANK_SIZE) + Reg;
    UINT32 v = READ_REGISTER_ULONG((PULONG)((PUCHAR)C->GpioBase + addr));
    UINT32 bit = 1U << (Line % GPIO_PER_BANK);
    v = Set ? (v | bit) : (v & ~bit);
    WRITE_REGISTER_ULONG((PULONG)((PUCHAR)C->GpioBase + addr), v);
}

VOID HwGpioOut(SPB_CONTEXT* C, UINT32 Line, BOOLEAN Value) {
    GpioBit(C, Line, GPIO_DMSK, TRUE);
    GpioBit(C, Line, GPIO_DIR, TRUE);
    GpioBit(C, Line, GPIO_INEN, FALSE);
    GpioBit(C, Line, GPIO_DATA, Value);
}

VOID HwTouchReset(SPB_CONTEXT* C) {
    HwGpioOut(C, NVT_RST_GPIO_LINE, TRUE);   KeStallExecutionProcessor(10000);
    HwGpioOut(C, NVT_RST_GPIO_LINE, FALSE);  KeStallExecutionProcessor(10000);
    HwGpioOut(C, NVT_RST_GPIO_LINE, TRUE);   KeStallExecutionProcessor(150000);
}

BOOLEAN HwChipIdOk(SPB_CONTEXT* C) {
    UINT8 b[8] = {0xEE,0xEE,0xEE,0xEE,0xEE,0xEE,0xEE,0xEE};
    if (!NT_SUCCESS(NvtSpiRead(C, 0x3F004, b, 8))) return FALSE;
    DbgPrintEx(0, 0, "[Nvt] chip id: %02x %02x %02x %02x %02x %02x %02x %02x\n",
               b[0],b[1],b[2],b[3],b[4],b[5],b[6],b[7]);
    return (b[5] == 0x65 && b[6] == 0x03);
}

static UINT32 ByteToWord(const UINT8* d) {
    return (UINT32)d[0] | ((UINT32)d[1] << 8) | ((UINT32)d[2] << 16) | ((UINT32)d[3] << 24);
}

static BOOLEAN BinHeaderParser(SPB_CONTEXT* C, const UINT8* FwData, UINTN FwSize) {
    UINT32 End, Pos;
    UNREFERENCED_PARAMETER(C);
    
    RtlZeroMemory(mBinMap, sizeof(mBinMap));
    End = ByteToWord(FwData);
    mPartition = 0;
    
    mBinMap[0].BIN_addr  = ByteToWord(&FwData[0]);
    mBinMap[0].SRAM_addr = ByteToWord(&FwData[4]);
    mBinMap[0].Size      = ByteToWord(&FwData[8]);
    mBinMap[0].Crc       = ByteToWord(&FwData[0x18]);
    RtlCopyMemory(mBinMap[0].Name, "ILM\0\0\0\0\0\0\0\0", 12);
    
    mBinMap[1].BIN_addr  = ByteToWord(&FwData[12]);
    mBinMap[1].SRAM_addr = ByteToWord(&FwData[16]);
    mBinMap[1].Size      = ByteToWord(&FwData[20]);
    mBinMap[1].Crc       = ByteToWord(&FwData[0x1C]);
    RtlCopyMemory(mBinMap[1].Name, "DLM\0\0\0\0\0\0\0\0", 12);
    mPartition = 2;
    
    Pos = 0x30;
    while (Pos + 0x10 <= End && mPartition < NVT_FW_MAX_PARTITIONS) {
        UINT32 B = ByteToWord(&FwData[Pos + 8]);
        UINT32 S = ByteToWord(&FwData[Pos + 4]);
        if (S != 0 && (B + S + 1) <= FwSize) {
            mBinMap[mPartition].SRAM_addr = ByteToWord(&FwData[Pos]);
            mBinMap[mPartition].Size      = S;
            mBinMap[mPartition].BIN_addr  = B;
            mBinMap[mPartition].Crc       = ByteToWord(&FwData[Pos + 12]);
            RtlCopyMemory(mBinMap[mPartition].Name, "Info\0\0\0\0\0\0\0\0", 12);
            mPartition++;
        }
        Pos += 0x10;
    }
    DbgPrintEx(0, 0, "[Nvt] fw: bin_map count=%u end=%05x\n", mPartition, End);
    return TRUE;
}

static BOOLEAN WriteSram(SPB_CONTEXT* C, const UINT8* FwData, UINT32 SramAddr, UINT32 Size, UINT32 BinAddr) {
    UINT32 Off, Total;
    UINT16 Len;
    UINT8 Tx[96], Rx[96];
    if (Size == 0) return TRUE;
    Total = Size + 1;
    Off = 0;
    while (Off < Total) {
        Len = (UINT16)((Total - Off) < 64U ? (Total - Off) : 64U);
        if (!NT_SUCCESS(NvtSpiSetPage(C, SramAddr + Off))) return FALSE;
        Tx[0] = (UINT8)(((SramAddr + Off) & 0x7F) | 0x80);
        if ((Off + Len) <= Size) {
            RtlCopyMemory(Tx + 1, FwData + BinAddr + Off, Len);
        } else {
            UINT32 DataLen = Size - Off;
            if (DataLen > 0) RtlCopyMemory(Tx + 1, FwData + BinAddr + Off, DataLen);
            Tx[1 + DataLen] = 0;
        }
        if (Len + 1 > 96) return FALSE;
        if (!NT_SUCCESS(NvtSpiWriteRaw(C, Tx, Rx, Len + 1))) return FALSE;
        Off += Len;
    }
    return TRUE;
}

static BOOLEAN WriteFirmware(SPB_CONTEXT* C, const UINT8* FwData, UINTN FwSize) {
    UINT32 List;
    for (List = 0; List < mPartition; List++) {
        if (mBinMap[List].Size == 0) continue;
        DbgPrintEx(0, 0, "[Nvt] fw: write %a sram=%05x size=%05x\n",
                   mBinMap[List].Name, mBinMap[List].SRAM_addr, mBinMap[List].Size);
        if (!WriteSram(C, FwData, mBinMap[List].SRAM_addr, mBinMap[List].Size, mBinMap[List].BIN_addr)) {
            return FALSE;
        }
    }
    return TRUE;
}

static VOID SetBldCrcBank(SPB_CONTEXT* C, UINT32 DesAddr, UINT32 SramAddr, UINT32 LengthAddr, UINT32 Size, UINT32 GCsumAddr, UINT32 Crc) {
    UINT8 Tx[8] = {0}, Rx[8];
    UINT8 Data[4];
    
    NvtSpiSetPage(C, DesAddr);
    Tx[0] = (UINT8)((DesAddr & 0x7F) | 0x80);
    Tx[1] = (UINT8)(SramAddr & 0xFF);
    Tx[2] = (UINT8)((SramAddr >> 8) & 0xFF);
    Tx[3] = (UINT8)((SramAddr >> 16) & 0xFF);
    NvtSpiWriteRaw(C, Tx, Rx, 4);
    
    NvtSpiSetPage(C, LengthAddr);
    Tx[0] = (UINT8)((LengthAddr & 0x7F) | 0x80);
    Tx[1] = (UINT8)(Size & 0xFF);
    Tx[2] = (UINT8)((Size >> 8) & 0xFF);
    Tx[3] = (UINT8)((Size >> 16) & 0x01);
    NvtSpiWriteRaw(C, Tx, Rx, 4);
    
    NvtSpiSetPage(C, GCsumAddr);
    Tx[0] = (UINT8)((GCsumAddr & 0x7F) | 0x80);
    Tx[1] = (UINT8)(Crc & 0xFF);
    Tx[2] = (UINT8)((Crc >> 8) & 0xFF);
    Tx[3] = (UINT8)((Crc >> 16) & 0xFF);
    Tx[4] = (UINT8)((Crc >> 24) & 0xFF);
    NvtSpiWriteRaw(C, Tx, Rx, 5);
    UNREFERENCED_PARAMETER(Data);
}

static BOOLEAN CheckResetState(SPB_CONTEXT* C, UINT8 CheckState) {
    UINT8 Buf[6];
    UINTN Retry, RetryMax = 50;
    NvtSpiSetPage(C, NT36523_EVENT_BUF_ADDR + EVENT_MAP_RESET_COMPLETE);
    for (Retry = 0; Retry < RetryMax; Retry++) {
        if (!NT_SUCCESS(NvtSpiRead(C, NT36523_EVENT_BUF_ADDR + EVENT_MAP_RESET_COMPLETE, Buf, 6))) return FALSE;
        if ((Buf[1] >= CheckState) && (Buf[1] <= RESET_STATE_MAX)) return TRUE;
        KeStallExecutionProcessor(10000);
    }
    return FALSE;
}

BOOLEAN HwDownloadFirmware(SPB_CONTEXT* C) {
    UINT8 Data[2];
    UINT8 CrcBuf[8];
    UINT32 Cascade;
    
    DbgPrintEx(0, 0, "[Nvt] fw: start, size=%u\n", (UINT32)nt36523b_fw_len);
    
    // Bootloader reset: write 0x69 to 0x3F0FE
    Data[0] = 0x69;
    NvtSpiWrite(C, 0x3F0FE, Data, 1);
    DbgPrintEx(0, 0, "[Nvt] fw: swrst 3f0fe\n");
    KeStallExecutionProcessor(20000);
    
    if (!BinHeaderParser(C, nt36523b_fw, nt36523b_fw_len)) return FALSE;
    
    SetBldCrcBank(C, NT36523_ILM_DES_ADDR, mBinMap[0].SRAM_addr, NT36523_ILM_LENGTH_ADDR, mBinMap[0].Size, NT36523_G_ILM_CHECKSUM_ADDR, mBinMap[0].Crc);
    SetBldCrcBank(C, NT36523_DLM_DES_ADDR, mBinMap[1].SRAM_addr, NT36523_DLM_LENGTH_ADDR, mBinMap[1].Size, NT36523_G_DLM_CHECKSUM_ADDR, mBinMap[1].Crc);
    
    Cascade = (nt36523b_fw[0x20] & 0x02) >> 1;
    if (Cascade) {
        Data[0] = 0x69;
        NvtSpiWrite(C, 0x3F7E8, Data, 1);
    }
    
    if (!WriteFirmware(C, nt36523b_fw, nt36523b_fw_len)) return FALSE;
    
    // BLD CRC enable
    if (NT_SUCCESS(NvtSpiRead(C, NT36523_BLD_CRC_EN_ADDR, CrcBuf, 2))) {
        UINT8 Val = CrcBuf[1] | 0x80;
        NvtSpiWrite(C, NT36523_BLD_CRC_EN_ADDR, &Val, 1);
    }
    
    // FW CRC enable
    NvtSpiSetPage(C, NT36523_EVENT_BUF_ADDR + EVENT_MAP_RESET_COMPLETE);
    Data[0] = 0x00;
    NvtSpiWrite(C, NT36523_EVENT_BUF_ADDR + EVENT_MAP_RESET_COMPLETE, Data, 1);
    
    NvtSpiSetPage(C, NT36523_EVENT_BUF_ADDR + EVENT_MAP_HOST_CMD);
    Data[0] = 0xAE;
    NvtSpiWrite(C, NT36523_EVENT_BUF_ADDR + EVENT_MAP_HOST_CMD, Data, 1);
    
    // Boot ready
    Data[0] = 1;
    NvtSpiWrite(C, NT36523_BOOT_RDY_ADDR, Data, 1);
    KeStallExecutionProcessor(5000);
    
    if (!CheckResetState(C, RESET_STATE_INIT)) {
        DbgPrintEx(0, 0, "[Nvt] fw: reset state FAIL\n");
        return FALSE;
    }
    DbgPrintEx(0, 0, "[Nvt] fw: OK\n");
    return TRUE;
}
EOF

echo "[5/9] spb.h guncelleniyor..."
cat >> src/spb.h << 'EOF'

// === YENI: SPI MMIO + NVT protokolu ===
NTSTATUS NvtSpiInit(SPB_CONTEXT* Ctx);
NTSTATUS NvtSpiSetPage(SPB_CONTEXT* Ctx, UINT32 Addr23);
NTSTATUS NvtSpiRead(SPB_CONTEXT* Ctx, UINT32 Addr23, UINT8* Buf, UINTN Len);
NTSTATUS NvtSpiWrite(SPB_CONTEXT* Ctx, UINT32 Addr23, const UINT8* Data, UINTN Len);
NTSTATUS NvtSpiWriteRaw(SPB_CONTEXT* Ctx, const UINT8* Tx, UINT8* Rx, UINTN Len);
EOF

echo "[6/9] spb.c yeniden yaziliyor..."
cat > src/spb.c << 'EOF'
#include <internal.h>
#include <controller.h>
#include <spb.h>
#include <spb.tmh>

#define SPI_TXD         0x00
#define SPI_CLKD        0x04
#define SPI_CTL0        0x08
#define SPI_CTL1        0x0C
#define SPI_CTL5        0x1C
#define SPI_INT_CLR     0x24
#define SPI_INT_RAW     0x28
#define SPI_STS2        0x34
#define SPI_FIFO_RST    0x48
#define SPI_CTL7        0x4C
#define SPI_CTL8        0x54
#define SPI_CTL9        0x58

#define SPI_SRC_HZ      26000000U
#define SPI_SPEED_HZ    1000000U
#define SPI_XFER_MAX    96

static inline UINT32 SpiR(SPB_CONTEXT* C, UINT32 off) {
    return READ_REGISTER_ULONG((PULONG)((PUCHAR)C->SpiBase + off));
}
static inline void SpiW(SPB_CONTEXT* C, UINT32 off, UINT32 v) {
    WRITE_REGISTER_ULONG((PULONG)((PUCHAR)C->SpiBase + off), v);
}
static inline UINT8 SpiR8(SPB_CONTEXT* C, UINT32 off) {
    return READ_REGISTER_UCHAR((PUCHAR)((PUCHAR)C->SpiBase + off));
}
static inline void SpiW8(SPB_CONTEXT* C, UINT32 off, UINT8 v) {
    WRITE_REGISTER_UCHAR((PUCHAR)((PUCHAR)C->SpiBase + off), v);
}

NTSTATUS NvtSpiInit(SPB_CONTEXT* C) {
    UINT32 v, div;
    WRITE_REGISTER_ULONG((PULONG)C->ApbEbSet, READ_REGISTER_ULONG((PULONG)C->ApbEbSet) | BIT7);
    KeStallExecutionProcessor(100);
    
    SpiW(C, SPI_FIFO_RST, 1); SpiW(C, SPI_FIFO_RST, 0);
    v = SpiR(C, SPI_CTL0);
    v &= ~(BIT13 | BIT1 | BIT0);
    v |= BIT1;
    v &= ~(0x1FU << 2); v |= (8U << 2);
    v |= (0xFU << 8);
    SpiW(C, SPI_CTL0, v);
    SpiW(C, SPI_CTL5, 1);
    v = SpiR(C, SPI_CTL7);
    v &= ~((7U << 3) | BIT15);
    SpiW(C, SPI_CTL7, v);
    div = ((SPI_SRC_HZ + 2U * SPI_SPEED_HZ - 1U) / (2U * SPI_SPEED_HZ)) - 1U;
    SpiW(C, SPI_CLKD, div);
    return STATUS_SUCCESS;
}

static BOOLEAN SpiWait(SPB_CONTEXT* C, UINT32 Reg, UINT32 Mask, BOOLEAN WantSet) {
    for (UINTN t = 0; t < 20000; t++) {
        if (((SpiR(C, Reg) & Mask) != 0) == WantSet) return TRUE;
        KeStallExecutionProcessor(1);
    }
    return FALSE;
}

NTSTATUS NvtSpiWriteRaw(SPB_CONTEXT* C, const UINT8* Tx, UINT8* Rx, UINTN Len) {
    UINT32 v;
    UINTN done, n;
    if (Len == 0 || Len > SPI_XFER_MAX) return STATUS_INVALID_PARAMETER;
    
    SpiW(C, SPI_FIFO_RST, 1); SpiW(C, SPI_FIFO_RST, 0);
    v = SpiR(C, SPI_CTL1); v |= (BIT12 | BIT13); SpiW(C, SPI_CTL1, v);
    v = SpiR(C, SPI_CTL0); v &= ~BIT8; SpiW(C, SPI_CTL0, v);
    
    for (done = 0; done < Len; done += n) {
        n = Len - done;
        if (n > 32) n = 32;
        v = SpiR(C, SPI_CTL8); v &= ~0xFU; SpiW(C, SPI_CTL8, v);
        SpiW(C, SPI_CTL9, (UINT32)n);
        for (UINTN i = 0; i < n; i++) SpiW8(C, SPI_TXD, Tx[done + i]);
        if (!SpiWait(C, SPI_INT_RAW, BIT8, TRUE) || !SpiWait(C, SPI_STS2, BIT8, FALSE)) {
            v = SpiR(C, SPI_CTL0); v |= (0xFU << 8); SpiW(C, SPI_CTL0, v);
            return STATUS_IO_DEVICE_ERROR;
        }
        SpiW(C, SPI_INT_CLR, BIT8);
        for (UINTN i = 0; i < n; i++) Rx[done + i] = SpiR8(C, SPI_TXD);
    }
    v = SpiR(C, SPI_CTL0); v |= (0xFU << 8); SpiW(C, SPI_CTL0, v);
    v = SpiR(C, SPI_CTL1); v &= ~(BIT12 | BIT13); SpiW(C, SPI_CTL1, v);
    return STATUS_SUCCESS;
}

NTSTATUS NvtSpiSetPage(SPB_CONTEXT* C, UINT32 Addr23) {
    UINT8 tx[3] = { 0xFF, (UINT8)((Addr23 >> 15) & 0xFF), (UINT8)((Addr23 >> 7) & 0xFF) };
    UINT8 rx[3];
    return NvtSpiWriteRaw(C, tx, rx, 3);
}

NTSTATUS NvtSpiRead(SPB_CONTEXT* C, UINT32 Addr23, UINT8* Buf, UINTN Len) {
    UINT8 tx[SPI_XFER_MAX] = {0}, rx[SPI_XFER_MAX];
    if (Len == 0 || Len + 1 > SPI_XFER_MAX) return STATUS_INVALID_PARAMETER;
    NTSTATUS st = NvtSpiSetPage(C, Addr23);
    if (!NT_SUCCESS(st)) return st;
    tx[0] = (UINT8)(Addr23 & 0x7F);
    st = NvtSpiWriteRaw(C, tx, rx, Len + 1);
    if (!NT_SUCCESS(st)) return st;
    RtlCopyMemory(Buf, rx + 1, Len);
    return STATUS_SUCCESS;
}

NTSTATUS NvtSpiWrite(SPB_CONTEXT* C, UINT32 Addr23, const UINT8* Data, UINTN Len) {
    UINT8 tx[SPI_XFER_MAX], rx[SPI_XFER_MAX];
    if (Len == 0 || Len + 1 > SPI_XFER_MAX) return STATUS_INVALID_PARAMETER;
    NTSTATUS st = NvtSpiSetPage(C, Addr23);
    if (!NT_SUCCESS(st)) return st;
    tx[0] = (UINT8)((Addr23 & 0x7F) | 0x80);
    RtlCopyMemory(tx + 1, Data, Len);
    return NvtSpiWriteRaw(C, tx, rx, Len + 1);
}

// ==== Uyumluluk: map220v'nin cagirdigi fonksiyonlar ====
NTSTATUS SpbTargetInitialize(WDFDEVICE FxDevice, SPB_CONTEXT* C) {
    WDF_OBJECT_ATTRIBUTES oa;
    C->SpiBase  = MmMapIoSpace((PHYSICAL_ADDRESS){ .QuadPart = 0x70A00000 }, 0x1000, MmNonCached);
    C->ApbEbSet = MmMapIoSpace((PHYSICAL_ADDRESS){ .QuadPart = 0x71001000 }, 0x1000, MmNonCached);
    C->GpioBase = MmMapIoSpace((PHYSICAL_ADDRESS){ .QuadPart = 0x32070000 }, 0x1000, MmNonCached);
    if (!C->SpiBase || !C->ApbEbSet || !C->GpioBase) return STATUS_INSUFFICIENT_RESOURCES;
    WDF_OBJECT_ATTRIBUTES_INIT(&oa);
    oa.ParentObject = FxDevice;
    NTSTATUS st = WdfWaitLockCreate(&oa, &C->SpbLock);
    if (!NT_SUCCESS(st)) return st;
    return NvtSpiInit(C);
}

VOID SpbTargetDeinitialize(WDFDEVICE FxDevice, SPB_CONTEXT* C) {
    UNREFERENCED_PARAMETER(FxDevice);
    if (C->SpiBase)  MmUnmapIoSpace(C->SpiBase, 0x1000);
    if (C->ApbEbSet) MmUnmapIoSpace(C->ApbEbSet, 0x1000);
    if (C->GpioBase) MmUnmapIoSpace(C->GpioBase, 0x1000);
    if (C->SpbLock)  WdfObjectDelete(C->SpbLock);
}

NTSTATUS SpbWriteDataSynchronously(SPB_CONTEXT* C, UCHAR Address, PVOID Data, ULONG Length) {
    UINT8 tx[SPI_XFER_MAX], rx[SPI_XFER_MAX];
    if (Length + 1 > SPI_XFER_MAX) return STATUS_INVALID_PARAMETER;
    tx[0] = Address | 0x80;
    if (Length) RtlCopyMemory(tx + 1, Data, Length);
    return NvtSpiWriteRaw(C, tx, rx, Length + 1);
}

NTSTATUS SpbReadDataSynchronously(SPB_CONTEXT* C, UCHAR Address, PVOID Data, ULONG Length, BOOLEAN hack) {
    UINT8 tx[SPI_XFER_MAX], rx[SPI_XFER_MAX];
    if (Length + 1 > SPI_XFER_MAX) return STATUS_INVALID_PARAMETER;
    tx[0] = Address & 0x7F;
    RtlZeroMemory(tx + 1, Length);
    if (!NT_SUCCESS(NvtSpiWriteRaw(C, tx, rx, Length + 1))) return STATUS_IO_DEVICE_ERROR;
    RtlCopyMemory(Data, rx + 1, Length);
    UNREFERENCED_PARAMETER(hack);
    return STATUS_SUCCESS;
}
EOF

echo "[7/9] spb.h icindeki SPB_CONTEXT alanlari guncelleniyor..."
cat > /tmp/patch_spb_h.py << 'PYEOF'
import re
with open('/data/data/com.termux/files/home/SprdNvtTouch/src/spb.h', 'r') as f:
    content = f.read()

# SPB_CONTEXT struct'ini bul ve genislet
old = """typedef struct _SPB_CONTEXT {
    WDFIOTARGET SpbIoTarget;
    WDFMEMORY ReadMemory;
    WDFMEMORY WriteMemory;
    WDFWAITLOCK SpbLock;
    ULONG I2cResHubId;
} SPB_CONTEXT;"""

new = """typedef struct _SPB_CONTEXT {
    WDFIOTARGET SpbIoTarget;
    WDFMEMORY ReadMemory;
    WDFMEMORY WriteMemory;
    WDFWAITLOCK SpbLock;
    ULONG I2cResHubId;
    PVOID SpiBase;
    PVOID ApbEbSet;
    PVOID GpioBase;
} SPB_CONTEXT;"""

if old in content:
    content = content.replace(old, new)
    with open('/data/data/com.termux/files/home/SprdNvtTouch/src/spb.h', 'w') as f:
        f.write(content)
    print("  SPB_CONTEXT guncellendi")
else:
    print("  SPB_CONTEXT bulunamadi - manuel kontrol gerek")
PYEOF
python3 /tmp/patch_spb_h.py

echo "[8/9] ntinternal.c - Ft5xConfigureFunctions ve Ft5xGetObjectStatusFromControllerF12 guncelleniyor..."
python3 << 'PYEOF'
with open('/data/data/com.termux/files/home/SprdNvtTouch/src/nt36xxx/ntinternal.c', 'r') as f:
    content = f.read()

# 1. header includes
content = content.replace(
    '#include <ntinternal.tmh>',
    '#include <ntinternal.tmh>\n#include <hw.h>'
)

# 2. Ft5xConfigureFunctions - replace body
old_cfg = """NTSTATUS
Ft5xConfigureFunctions(
      IN FT5X_CONTROLLER_CONTEXT* ControllerContext,
      IN SPB_CONTEXT* SpbContext
)
{
    FT5X_CONTROLLER_CONTEXT* controller;
    controller = (FT5X_CONTROLLER_CONTEXT*)ControllerContext;

    LARGE_INTEGER delay = { 0 };

    unsigned char dataBuffer[7] = { 0, 0, 0, 0, 0, 0, 0 };

    delay.QuadPart = RELATIVE(MILLISECONDS(10));
    KeDelayExecutionThread(KernelMode, TRUE, &delay);

    nt36xxx_eng_reset(SpbContext);

    if (nt36xxx_bootloader_reset(SpbContext)) {
        Trace(
            TRACE_LEVEL_ERROR,
            TRACE_INTERRUPT,
            "Can't reset the nvt IC");
    }

    nt36xxx_set_page(SpbContext, NT36XXX_PAGE_CHIP_INFO);

    SpbReadDataSynchronously(SpbContext, SPI_READ_MASK(NT36XXX_PAGE_CHIP_INFO & NT36XXX_EVT_CHIPID), dataBuffer, sizeof(dataBuffer), FALSE);

    Trace(
        TRACE_LEVEL_INFORMATION,
        TRACE_INTERRUPT,
        "TEST READ: %X %X %X %X %X %X %X",
        dataBuffer[0], dataBuffer[1], dataBuffer[2], dataBuffer[3], dataBuffer[4], dataBuffer[5], dataBuffer[6]);

    //NVTLoadFirmwareFile(controller->FxDevice, SpbContext);

    return STATUS_SUCCESS;
}"""

new_cfg = """NTSTATUS
Ft5xConfigureFunctions(
      IN FT5X_CONTROLLER_CONTEXT* ControllerContext,
      IN SPB_CONTEXT* SpbContext
)
{
    FT5X_CONTROLLER_CONTEXT* controller;
    controller = (FT5X_CONTROLLER_CONTEXT*)ControllerContext;
    UNREFERENCED_PARAMETER(controller);

    LARGE_INTEGER delay = { 0 };
    delay.QuadPart = RELATIVE(MILLISECONDS(10));
    KeDelayExecutionThread(KernelMode, TRUE, &delay);

    DbgPrintEx(0, 0, "[Nvt] ConfigureFunctions basliyor\\n");
    HwTouchReset(SpbContext);

    if (!HwChipIdOk(SpbContext)) {
        DbgPrintEx(0, 0, "[Nvt] chip id YANLIS\\n");
        return STATUS_DEVICE_NOT_CONNECTED;
    }

    DbgPrintEx(0, 0, "[Nvt] firmware download basliyor\\n");
    if (!HwDownloadFirmware(SpbContext)) {
        DbgPrintEx(0, 0, "[Nvt] firmware download BASARISIZ\\n");
        return STATUS_IO_DEVICE_ERROR;
    }
    DbgPrintEx(0, 0, "[Nvt] ConfigureFunctions TAMAM\\n");
    return STATUS_SUCCESS;
}"""

if old_cfg in content:
    content = content.replace(old_cfg, new_cfg)
    print("  Ft5xConfigureFunctions guncellendi")
else:
    print("  UYARI: Ft5xConfigureFunctions bulunamadi")

# 3. Ft5xGetObjectStatusFromControllerF12 - event read
old_read = 'status = SpbReadDataSynchronously(SpbContext, 0, point, sizeof(point), TRUE);'
new_read = 'status = NvtSpiRead(SpbContext, 0x2FE00, point, sizeof(point));'
if old_read in content:
    content = content.replace(old_read, new_read)
    print("  Ft5xGetObjectStatusFromControllerF12 read guncellendi")
else:
    print("  UYARI: read satiri bulunamadi")

with open('/data/data/com.termux/files/home/SprdNvtTouch/src/nt36xxx/ntinternal.c', 'w') as f:
    f.write(content)
PYEOF

echo "[9/9] nt36xxx.inf root enumerate'e cevriliyor..."
python3 << 'PYEOF'
with open('/data/data/com.termux/files/home/SprdNvtTouch/src/nt36xxx.inf', 'r') as f:
    content = f.read()

# ACPI HID'i root enumerate'e cevir
import re
content = re.sub(r'ACPI\\[A-Z0-9]+', 'Root\\\\SprdNvtTouch', content)
with open('/data/data/com.termux/files/home/SprdNvtTouch/src/nt36xxx.inf', 'w') as f:
    f.write(content)
print("  inf guncellendi")
PYEOF

echo ""
echo "======================"
echo "TAMAM! Tum dosyalar hazir."
echo "======================"
echo ""
echo "Simdi kontrol et:"
ls -la src/hw.h src/hw.c src/hw/nt36523b_fw.h src/hw/nt36xxx_fw_update_uefi.h
echo ""
echo "Git'e push icin:"
echo "  cd ~/SprdNvtTouch"
echo "  git add ."
echo "  git commit -m 'port SPI HW layer for UMS512'"
echo "  git push"
