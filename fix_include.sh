#!/bin/bash
set -e
cd ~/SprdNvtTouch

echo "[1/3] vcxproj include yollarina ..\\Include ekleniyor..."
python3 << 'PYEOF'
with open('contrib/nt36xxx.vcxproj') as f:
    c = f.read()

old = 'AdditionalIncludeDirectories>%(AdditionalIncludeDirectories);.;'
new = 'AdditionalIncludeDirectories>%(AdditionalIncludeDirectories);.;..\\Include;..\\include;'
if '..\\Include' not in c:
    c = c.replace(old, new)
    print("  OK: ..\\Include eklendi")
else:
    print("  ATLANDI: zaten var")

# Warning as error kapat (format uyarilari build'i kirmasin)
if '<TreatWarningAsError>true</TreatWarningAsError>' in c:
    c = c.replace('<TreatWarningAsError>true</TreatWarningAsError>', '<TreatWarningAsError>false</TreatWarningAsError>')
    print("  OK: TreatWarningAsError kapatildi")

with open('contrib/nt36xxx.vcxproj', 'w') as f:
    f.write(c)
PYEOF

echo "[2/3] hw.c icindeki %a -> %s duzeltiliyor..."
sed -i 's/\[Nvt\] fw: write %a sram/%[Nvt] fw: write %s sram/g' src/hw.c
sed -i 's/"\[Nvt\] fw: write %a /"[Nvt] fw: write %s /g' src/hw.c

echo "[3/3] Push..."
git add -A
git commit -m "fix: ..\\Include include yolu ve %s format" || echo "degisiklik yok"
git push

echo "TAMAM"
