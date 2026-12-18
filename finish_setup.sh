#!/bin/bash
set -e
cd ~/SprdNvtTouch
TMP="$HOME/tmp_patch.py"

echo "[1/3] spb.h SPB_CONTEXT alanlari ekleniyor..."
cat > "$TMP" << 'PYEOF'
with open('src/spb.h') as f:
    c = f.read()

# SPB_CONTEXT struct'ina SPI alanlari ekle
old = "WDFWAITLOCK SpbLock;"
new = "WDFWAITLOCK SpbLock;\n    PVOID SpiBase;\n    PVOID ApbEbSet;\n    PVOID GpioBase;"

if 'SpiBase' not in c and old in c:
    c = c.replace(old, new, 1)
    with open('src/spb.h', 'w') as f:
        f.write(c)
    print("  OK: SPB_CONTEXT guncellendi")
else:
    print("  ATLANDI: zaten var veya bulunamadi")
PYEOF
python3 "$TMP"

echo "[2/3] ntinternal.c guncelleniyor..."
cat > "$TMP" << 'PYEOF'
with open('src/nt36xxx/ntinternal.c') as f:
    c = f.read()

# 1. hw.h include
if '#include <hw.h>' not in c:
    c = c.replace(
        '#include <ntinternal.tmh>',
        '#include <ntinternal.tmh>\n#include <hw.h>',
        1
    )

# 2. Ft5xConfigureFunctions body - satir satir esnek
import re
pattern = r'NTSTATUS\s+Ft5xConfigureFunctions\s*\([^)]*\)\s*\{.*?\n\}'
replacement = '''NTSTATUS
Ft5xConfigureFunctions(
      IN FT5X_CONTROLLER_CONTEXT* ControllerContext,
      IN SPB_CONTEXT* SpbContext
)
{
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
}'''

new_c, n = re.subn(pattern, replacement, c, count=1, flags=re.DOTALL)
if n == 1:
    c = new_c
    print("  OK: Ft5xConfigureFunctions")
else:
    print("  UYARI: Ft5xConfigureFunctions replace olmadi")

# 3. event buffer read
old_read = 'SpbReadDataSynchronously(SpbContext, 0, point, sizeof(point), TRUE);'
new_read = 'NvtSpiRead(SpbContext, 0x2FE00, point, sizeof(point));'
if old_read in c:
    c = c.replace(old_read, new_read)
    print("  OK: event buf read 0x2FE00")
else:
    print("  UYARI: read satiri bulunamadi")

with open('src/nt36xxx/ntinternal.c', 'w') as f:
    f.write(c)
PYEOF
python3 "$TMP"

echo "[3/3] nt36xxx.inf root enumerate'e cevriliyor..."
cat > "$TMP" << 'PYEOF'
import re
with open('src/nt36xxx.inf') as f:
    c = f.read()

# ACPI\\XXX → Root\\SprdNvtTouch
c2 = re.sub(r'ACPI\\[A-Za-z0-9]+', 'Root\\\\SprdNvtTouch', c)
with open('src/nt36xxx.inf', 'w') as f:
    f.write(c2)
print("  OK: inf guncellendi")
PYEOF
python3 "$TMP"

rm -f "$TMP"
echo ""
echo "=== TAMAM ==="
echo "Kontrol:"
grep -c "NvtSpiRead" src/nt36xxx/ntinternal.c
grep -c "SpiBase" src/spb.h
grep "Root\\\\SprdNvtTouch" src/nt36xxx.inf | head -1
