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


static VOID HwStorageInit(SPB_CONTEXT* C) {
    PVOID adi  = MmMapIoSpace((PHYSICAL_ADDRESS){.QuadPart=0x32100000},0x1000,MmNonCached);
    PVOID adis = MmMapIoSpace((PHYSICAL_ADDRESS){.QuadPart=0x32120000},0x1000,MmNonCached);
    PVOID aon  = MmMapIoSpace((PHYSICAL_ADDRESS){.QuadPart=0x327D0000},0x1000,MmNonCached);
    if (adi && adis) {
        WRITE_REGISTER_USHORT((PUSHORT)((PUCHAR)adis+0x1BD0),0x6E7F);
        WRITE_REGISTER_USHORT((PUSHORT)((PUCHAR)adis+0x19B0),0x00B4);
        WRITE_REGISTER_USHORT((PUSHORT)((PUCHAR)adis+0x19BC),0x00B4);
        WRITE_REGISTER_USHORT((PUSHORT)((PUCHAR)adis+0x19AC), READ_REGISTER_USHORT((PUSHORT)((PUCHAR)adis+0x19AC)) & ~1);
        WRITE_REGISTER_USHORT((PUSHORT)((PUCHAR)adis+0x19B8), READ_REGISTER_USHORT((PUSHORT)((PUCHAR)adis+0x19B8)) & ~1);
    }
    if (C->ApbEbSet) {
        WRITE_REGISTER_ULONG((PULONG)C->ApbEbSet, 0x06400000U);
    }
    if (aon) {
        UINT32 v = READ_REGISTER_ULONG((PULONG)((PUCHAR)aon+0x13C));
        WRITE_REGISTER_ULONG((PULONG)((PUCHAR)aon+0x13C), v | 0x300);
    }
    KeStallExecutionProcessor(20000);
    if (adi) MmUnmapIoSpace(adi,0x1000);
    if (adis) MmUnmapIoSpace(adis,0x1000);
    if (aon) MmUnmapIoSpace(aon,0x1000);
}

NTSTATUS NvtSpiInit(SPB_CONTEXT* C) {

     UINT32 v, div;
    WRITE_REGISTER_ULONG((PULONG)C->ApbEbSet, BIT7);  /* SET alias: sadece BIT7 yaz */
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
    C->SpiBase=MmMapIoSpace((PHYSICAL_ADDRESS){.QuadPart=0x70A00000},0x1000,MmNonCached);C->ApbEbSet=MmMapIoSpace((PHYSICAL_ADDRESS){.QuadPart=0x71001000},0x1000,MmNonCached);C->GpioBase=MmMapIoSpace((PHYSICAL_ADDRESS){.QuadPart=0x32070000},0x1000,MmNonCached);if(!C->SpiBase||!C->ApbEbSet||!C->GpioBase)return STATUS_INSUFFICIENT_RESOURCES;
    WDF_OBJECT_ATTRIBUTES_INIT(&oa);
    oa.ParentObject = FxDevice;
    NTSTATUS st = WdfWaitLockCreate(&oa, &C->SpbLock);
    if (!NT_SUCCESS(st)) return st;
    /* HwStorageInit(C); touch icin kaldirildi */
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
