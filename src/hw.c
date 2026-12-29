#include <ntddk.h>
#include <spb.h>
#include "hw.h"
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

static VOID DbgSet(LPCWSTR name, ULONG val){ /*T2REG*/ RtlWriteRegistryValue(RTL_REGISTRY_SERVICES, L"nt36xxx", name, REG_DWORD, &val, sizeof(val)); }

VOID NvtDiag(PCWSTR Name, ULONG Val) { DbgSet(Name, Val); } /*T3D*/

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
    {
        ULONG v5=b[5], v6=b[6], ok=(b[5]==0x65 && b[6]==0x03);
        DbgSet(L"DbgChip5", v5); DbgSet(L"DbgChip6", v6); DbgSet(L"DbgChipOk", ok);
    }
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
    if ((UINT64)mBinMap[0].BIN_addr + mBinMap[0].Size + 1 > FwSize || (UINT64)mBinMap[1].BIN_addr + mBinMap[1].Size + 1 > FwSize) {
        DbgPrintEx(0, 0, "[Nvt] fw: ILM/DLM firmware disinda\n");
        return FALSE;
    }
    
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
        RtlCopyMemory(Tx + 1, FwData + BinAddr + Off, Len);  /* bolum Size+1 gercek bayt icerir */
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
        DbgPrintEx(0, 0, "[Nvt] fw: write %s sram=%05x size=%05x\n",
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
    DbgSet(L"DbgFwOk", 1);
    DbgPrintEx(0, 0, "[Nvt] fw: OK\n");
    return TRUE;
}

BOOLEAN HwCheckResetState(SPB_CONTEXT* C, UINT8 CheckState) {
    return CheckResetState(C, CheckState);
}
