#!/bin/bash
set -e
cd ~/SprdNvtTouch

echo "[1/4] vcxproj include yoluna src ekleniyor..."
python3 << 'PYEOF'
with open('contrib/nt36xxx.vcxproj') as f:
    c = f.read()
old = 'AdditionalIncludeDirectories>%(AdditionalIncludeDirectories);.;$(DDK_INC_PATH)'
new = 'AdditionalIncludeDirectories>%(AdditionalIncludeDirectories);.;..\\src;..\\src\\hw;$(DDK_INC_PATH)'
if '..\\src' not in c:
    c = c.replace(old, new)
    with open('contrib/nt36xxx.vcxproj', 'w') as f:
        f.write(c)
    print("  OK: src include eklendi")
else:
    print("  ATLANDI: zaten var")
PYEOF

echo "[2/4] nt36xxx_fw_update_uefi.h tipleri Windows'a cevriliyor..."
sed -i 's/CHAR8/CHAR/g' src/hw/nt36xxx_fw_update_uefi.h
sed -i 's/UINTN/ULONG_PTR/g' src/hw/nt36xxx_fw_update_uefi.h

echo "[3/4] nt36523b_fw.h icindeki UINTN varsa duzeltiliyor..."
# Buyuk dosya, sadece UINTN -> ULONG_PTR
sed -i 's/UINTN/ULONG_PTR/g' src/hw/nt36523b_fw.h

echo "[4/4] Push..."
git add -A
git commit -m "fix: include yolu ve UEFI tipleri" || echo "degisiklik yok"
git push

echo "TAMAM"
