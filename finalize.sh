#!/bin/bash
set -e
cd ~/SprdNvtTouch
TMP="$HOME/tmp_finalize.py"

echo "[1/6] Include/spb.h guncelleniyor..."
cat > "$TMP" << 'PYEOF'
with open('Include/spb.h') as f:
    c = f.read()

if 'SpiBase' not in c:
    old = "    WDFWAITLOCK SpbLock;\n} SPB_CONTEXT;"
    new = """    WDFWAITLOCK SpbLock;
    // === SPI MMIO (UMS512) ===
    PVOID SpiBase;
    PVOID ApbEbSet;
    PVOID GpioBase;
} SPB_CONTEXT;"""
    if old in c:
        c = c.replace(old, new, 1)
        print("  OK: SPB_CONTEXT alanlari eklendi")
    else:
        print("  UYARI: SPB_CONTEXT pattern bulunamadi")
else:
    print("  ATLANDI: SpiBase zaten var")

if 'NvtSpiInit' not in c:
    c += """
// === SPI MMIO + NVT protokolu (UMS512) ===
NTSTATUS NvtSpiInit(SPB_CONTEXT* Ctx);
NTSTATUS NvtSpiSetPage(SPB_CONTEXT* Ctx, UINT32 Addr23);
NTSTATUS NvtSpiRead(SPB_CONTEXT* Ctx, UINT32 Addr23, UINT8* Buf, UINTN Len);
NTSTATUS NvtSpiWrite(SPB_CONTEXT* Ctx, UINT32 Addr23, const UINT8* Data, UINTN Len);
NTSTATUS NvtSpiWriteRaw(SPB_CONTEXT* Ctx, const UINT8* Tx, UINT8* Rx, UINTN Len);
"""
    print("  OK: SPI API prototipleri eklendi")

with open('Include/spb.h', 'w') as f:
    f.write(c)
PYEOF
python3 "$TMP"

echo "[2/6] src/spb.h yonlendirme yapiliyor..."
cat > src/spb.h << 'EOF'
#pragma once
#include "../Include/spb.h"
EOF

echo "[3/6] vcxproj - hw.c ekleniyor..."
cat > "$TMP" << 'PYEOF'
with open('contrib/nt36xxx.vcxproj') as f:
    c = f.read()

if 'hw.c' not in c:
    old = '<ClCompile Include="..\\src\\spb.c" />'
    new = '<ClCompile Include="..\\src\\spb.c" />\n    <ClCompile Include="..\\src\\hw.c" />'
    if old in c:
        c = c.replace(old, new, 1)
        print("  OK: hw.c eklendi")
    else:
        print("  UYARI: spb.c satiri bulunamadi")
else:
    print("  ATLANDI: hw.c zaten var")

with open('contrib/nt36xxx.vcxproj', 'w') as f:
    f.write(c)
PYEOF
python3 "$TMP"

echo "[4/6] vcxproj - WDK 10.0.22621.0..."
sed -i 's/10.0.18362.0/10.0.22621.0/g' contrib/nt36xxx.vcxproj

echo "[5/6] GitHub Actions workflow olusturuluyor..."
mkdir -p .github/workflows
cat > .github/workflows/build.yml << 'EOF'
name: Build ARM64 Driver

on:
  push:
    branches: [ master ]
  workflow_dispatch:

jobs:
  build:
    runs-on: windows-2022
    steps:
      - uses: actions/checkout@v4

      - name: Setup MSBuild
        uses: microsoft/setup-msbuild@v2

      - name: Build ARM64
        run: |
          msbuild contrib\nt36xxx.vcxproj /p:Configuration=Release /p:Platform=ARM64 /p:WindowsTargetPlatformVersion=10.0.22621.0 /m /v:minimal

      - name: Find output
        run: |
          dir ARM64\Release\
          dir ARM64\Release\nt36xxx\

      - name: Upload artifact
        uses: actions/upload-artifact@v4
        with:
          name: nt36xxx-arm64-release
          path: ARM64/Release/
EOF

echo "[6/6] Git commit + push..."
git add -A
git commit -m "fix: SPI CONTEXT, hw.c, WDK version, GitHub Actions" || echo "  (degisiklik yok, commit atlandi)"
git push

echo ""
echo "=== TAMAM ==="
echo "Actions: https://github.com/Pamukbet/SprdNvtTouch/actions"
