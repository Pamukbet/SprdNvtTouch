/*++
      Copyright (c) Microsoft Corporation. All Rights Reserved.
      Sample code. Dealpoint ID #843729.

      Module Name:

            rmiinternal.c

      Abstract:

            Contains Synaptics initialization code

      Environment:

            Kernel mode

      Revision History:

--*/

#include <Cross Platform Shim/compat.h>
#include <spb.h>
#include <report.h>
#include <nt36xxx/ntinternal.h>
#include <nt36xxx/ntfwupdate.h>
#include <ntinternal.tmh>
#include "../hw.h"

NTSTATUS
Ft5xBuildFunctionsTable(
      IN FT5X_CONTROLLER_CONTEXT* ControllerContext,
      IN SPB_CONTEXT* SpbContext
)
{
      UNREFERENCED_PARAMETER(SpbContext);
      UNREFERENCED_PARAMETER(ControllerContext);

      return STATUS_SUCCESS;
}

NTSTATUS
Ft5xChangePage(
      IN FT5X_CONTROLLER_CONTEXT* ControllerContext,
      IN SPB_CONTEXT* SpbContext,
      IN int DesiredPage
)
{
      UNREFERENCED_PARAMETER(SpbContext);
      UNREFERENCED_PARAMETER(ControllerContext);
      UNREFERENCED_PARAMETER(DesiredPage);

      return STATUS_SUCCESS;
}

static VOID DbgSet2(LPCWSTR name, ULONG val){ /*T3S*/ extern VOID NvtDiag(PCWSTR, ULONG); NvtDiag(name, val); }

NTSTATUS
Ft5xConfigureFunctions(IN FT5X_CONTROLLER_CONTEXT* C, IN SPB_CONTEXT* S) {
    UNREFERENCED_PARAMETER(C);
    NvtDiag(L"DbgBuild", 3); /*T3*/
    HwTouchReset(S); /*T2FW*/
    {
        UINT8 id[8] = {0};
        NTSTATUS st = NvtSpiRead(S, 0x3F004, id, 8);
        NvtDiag(L"DbgSpiSt", (ULONG)st);
        NvtDiag(L"DbgId", ((ULONG)id[4] << 16) | ((ULONG)id[5] << 8) | id[6]);
        NvtDiag(L"DbgCtl0", READ_REGISTER_ULONG((PULONG)((PUCHAR)S->SpiBase + 0x08)));
        NvtDiag(L"DbgRaw", READ_REGISTER_ULONG((PULONG)((PUCHAR)S->SpiBase + 0x28)));
    }
    BOOLEAN ok = HwChipIdOk(S);
    if (ok) { NvtDiag(L"DbgFwRet", HwDownloadFirmware(S) ? 1 : 0); }
    {
        UINT8 sb[2] = {0};
        (VOID)NvtSpiRead(S, 0x2FE60, sb, 2);
        NvtDiag(L"DbgState", ((ULONG)sb[0] << 8) | sb[1]);
    }
    DbgSet2(L"DbgConfigure", ok ? 200 : 111);
    return STATUS_SUCCESS;
}

struct nt36xxx_abs_object {
    unsigned short x;
    unsigned short y;
    unsigned short z;
    unsigned char tm;
};

#define TOUCH_MAX_FINGER_NUM 10

NTSTATUS
Ft5xGetObjectStatusFromControllerF12(
      IN VOID* ControllerContext,
      IN SPB_CONTEXT* SpbContext,
      IN DETECTED_OBJECTS* Data
)
/*++

Routine Description:

      This routine reads raw touch messages from hardware. If there is
      no touch data available (if a non-touch interrupt fired), the
      function will not return success and no touch data was transferred.

Arguments:

      ControllerContext - Touch controller context
      SpbContext - A pointer to the current i2c context
      Data - A pointer to any returned F11 touch data

Return Value:

      NTSTATUS, where only success indicates data was returned

--*/
{
    NTSTATUS status;
    FT5X_CONTROLLER_CONTEXT* controller;
    controller = (FT5X_CONTROLLER_CONTEXT*)ControllerContext;

    struct nt36xxx_abs_object objd = { 0, 0, 0, 0 };
    struct nt36xxx_abs_object* obj = &objd;

    //enable TchTranslateToDisplayCoordinates in report.c

    unsigned char input_id = 0;
    unsigned char point[79];
    unsigned int ppos = 0;
    int i = 0;
    
    unsigned char pen_format_id = 0;
    unsigned short pen_x = 0;
    unsigned short pen_y = 0;
    unsigned short pen_pressure = 0;
    //unsigned short pen_distance = 0;
    char pen_tilt_x = 0;
    char pen_tilt_y = 0;
    unsigned char pen_btn1 = 0;

    unsigned short max_x = 1600, max_y = 2560;

    status = NvtSpiRead(SpbContext, 0x2FE00, point, sizeof(point));
    { /*T3P*/
        static ULONG polls = 0;
        if ((polls++ % 32) == 0) {
            ULONG ev0 = 0, ev1 = 0;
            if (NT_SUCCESS(status)) {
                RtlCopyMemory(&ev0, point, 4);
                RtlCopyMemory(&ev1, point + 4, 4);
            }
            DbgSet2(L"DbgPolls", polls);
            DbgSet2(L"DbgPollSt", (ULONG)status);
            DbgSet2(L"DbgEv0", ev0);
            DbgSet2(L"DbgEv1", ev1);
        }
    }


    if (!NT_SUCCESS(status))
    {
        Trace(
            TRACE_LEVEL_ERROR,
            TRACE_INTERRUPT,
            "Error reading finger status data - 0x%08lX",
            status);

        goto exit;
    }

    if (point[1] != 0x77 && point[1] != 0xFF) { /*T4E*/ ULONG t0 = 0, t1 = 0; RtlCopyMemory(&t0, point, 4); RtlCopyMemory(&t1, point + 4, 4); DbgSet2(L"DbgT0", t0); DbgSet2(L"DbgT1", t1); }
    for (i = 0; i < TOUCH_MAX_FINGER_NUM; i++) {
        ppos = 6 * i + 1; /*T4D*/
        input_id = point[ppos + 0] >> 3;
        if ((input_id == 0) || (input_id > TOUCH_MAX_FINGER_NUM))
            continue;

        if (((point[ppos] & 0x07) == 0x01) ||
            ((point[ppos] & 0x07) == 0x02)) {
            obj->x = (point[ppos + 1] << 4) +
                (point[ppos + 3] >> 4);
            obj->y = (point[ppos + 2] << 4) +
                (point[ppos + 3] & 0xf);
            if ((obj->x > max_x) ||
                (obj->y > max_y))
                continue;

            obj->tm = point[ppos + 4];
            if (obj->tm == 0)
                obj->tm = 1;

            obj->z = point[ppos + 5];
            {
                ULONG ux=(ULONG)obj->x, uy=(ULONG)obj->y, uz=(ULONG)obj->z;
                DbgSet2(L"DbgLastX", ux); DbgSet2(L"DbgLastY", uy); DbgSet2(L"DbgLastZ", uz);
            }
            // if (i < 2) {
            // 	obj->z += point[i + 63] << 8;
            // 	if (obj->z > TOUCH_MAX_PRESSURE)
            // 		obj->z = TOUCH_MAX_PRESSURE;
            // }

            Data->States[input_id-1] = OBJECT_STATE_FINGER_PRESENT_WITH_ACCURATE_POS;

            Trace(
                TRACE_LEVEL_ERROR,
                TRACE_INTERRUPT,
                "TOUCH x: %d, y:%d",
                obj->x, obj->y);

            Data->Positions[input_id-1].X = obj->x;
            Data->Positions[input_id-1].Y = obj->y;
            //printf("x:%d y:%d point:%d\n", (int)obj->x, (int)obj->y, finger_cnt);
        }
    }
    
    pen_format_id = point[65];
    if (pen_format_id != 0xFF) {
        if (pen_format_id == 0x01) {
            pen_x = (point[66] << 8) + point[67];
            pen_y = (point[68] << 8) + point[69];
            if (pen_x >= max_x * 2 - 1) {
                pen_x -= 1;
            }
            if (pen_y >= max_y * 2 - 1) {
                pen_y -= 1;
            }
            pen_pressure = (point[70] << 8) + point[71];
            pen_tilt_x = point[72];
            pen_tilt_y = point[73];
            //pen_distance = (point[74] << 8) + point[75];
            pen_btn1 = point[76] & 0x01;
            //pen_btn2 = (unsigned int)((point[76] >> 1) & 0x01);
            
            //Data->States[10] = OBJECT_STATE_PEN_PRESENT_WITH_TIP;
            Data->States[10] = OBJECT_STATE_PEN_PRESENT_WITH_TIP;

            Trace(
                TRACE_LEVEL_ERROR,
                TRACE_INTERRUPT,
                "PEN x: %d, y:%d, pressure:%d, tilt_x:%d, tilt_y:%d, btn1:%d",
                pen_x, pen_y, pen_pressure, pen_tilt_x, pen_tilt_y, pen_btn1);

            Data->PenPressure = pen_pressure;
            Data->Positions[10].X = pen_x;
            Data->Positions[10].Y = pen_y;
            Data->PenTiltX = pen_tilt_x;
            Data->PenTiltY = pen_tilt_y;
            Data->PenBarrelSwitch = pen_btn1;
        }
    }

exit:
    return status;
}

NTSTATUS
TchServiceObjectInterrupts(
      IN FT5X_CONTROLLER_CONTEXT* ControllerContext,
      IN SPB_CONTEXT* SpbContext,
      IN PREPORT_CONTEXT ReportContext
)
{
      NTSTATUS status = STATUS_SUCCESS;
      DETECTED_OBJECTS data;

      RtlZeroMemory(&data, sizeof(data));

      //
      // See if new touch data is available
      //
      status = Ft5xGetObjectStatusFromControllerF12(
            ControllerContext,
            SpbContext,
            &data
      );

      if (!NT_SUCCESS(status))
      {
            Trace(
                  TRACE_LEVEL_VERBOSE,
                  TRACE_SAMPLES,
                  "No object data to report - 0x%08lX",
                  status);

            goto exit;
      }

      status = ReportObjects(
            ReportContext,
            data);

      if (!NT_SUCCESS(status))
      {
            Trace(
                  TRACE_LEVEL_VERBOSE,
                  TRACE_SAMPLES,
                  "Error while reporting objects - 0x%08lX",
                  status);

            goto exit;
      }

exit:
      return status;
}


NTSTATUS
Ft5xServiceInterrupts(
      IN FT5X_CONTROLLER_CONTEXT* ControllerContext,
      IN SPB_CONTEXT* SpbContext,
      IN PREPORT_CONTEXT ReportContext
)
{
      NTSTATUS status = STATUS_SUCCESS;

      TchServiceObjectInterrupts(ControllerContext, SpbContext, ReportContext);

      return status;
}

NTSTATUS
Ft5xSetReportingFlagsF12(
    IN FT5X_CONTROLLER_CONTEXT* ControllerContext,
    IN SPB_CONTEXT* SpbContext,
    IN UCHAR NewMode,
    OUT UCHAR* OldMode
)
{
      UNREFERENCED_PARAMETER(SpbContext);
      UNREFERENCED_PARAMETER(ControllerContext);
      UNREFERENCED_PARAMETER(NewMode);
      UNREFERENCED_PARAMETER(OldMode);

      return STATUS_SUCCESS;
}

NTSTATUS
Ft5xChangeChargerConnectedState(
    IN FT5X_CONTROLLER_CONTEXT* ControllerContext,
    IN SPB_CONTEXT* SpbContext,
    IN UCHAR ChargerConnectedState
)
{
      UNREFERENCED_PARAMETER(SpbContext);
      UNREFERENCED_PARAMETER(ControllerContext);
      UNREFERENCED_PARAMETER(ChargerConnectedState);

      return STATUS_SUCCESS;
}

NTSTATUS
Ft5xChangeSleepState(
    IN FT5X_CONTROLLER_CONTEXT* ControllerContext,
    IN SPB_CONTEXT* SpbContext,
    IN UCHAR SleepState
)
{
      UNREFERENCED_PARAMETER(SpbContext);
      UNREFERENCED_PARAMETER(ControllerContext);
      UNREFERENCED_PARAMETER(SleepState);

      return STATUS_SUCCESS;
}

NTSTATUS
Ft5xGetFirmwareVersion(
    IN FT5X_CONTROLLER_CONTEXT* ControllerContext,
    IN SPB_CONTEXT* SpbContext
)
{
      UNREFERENCED_PARAMETER(SpbContext);
      UNREFERENCED_PARAMETER(ControllerContext);

      return STATUS_SUCCESS;
}

NTSTATUS
Ft5xCheckInterrupts(
    IN FT5X_CONTROLLER_CONTEXT* ControllerContext,
    IN SPB_CONTEXT* SpbContext,
    IN ULONG* InterruptStatus
)
{
      UNREFERENCED_PARAMETER(SpbContext);
      UNREFERENCED_PARAMETER(ControllerContext);
      UNREFERENCED_PARAMETER(InterruptStatus);

      return STATUS_SUCCESS;
}

NTSTATUS
Ft5xConfigureInterruptEnable(
    IN FT5X_CONTROLLER_CONTEXT* ControllerContext,
    IN SPB_CONTEXT* SpbContext
)
{
      UNREFERENCED_PARAMETER(SpbContext);
      UNREFERENCED_PARAMETER(ControllerContext);

      return STATUS_SUCCESS;
}