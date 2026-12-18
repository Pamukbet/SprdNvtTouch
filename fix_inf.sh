#!/bin/bash
cd ~/SprdNvtTouch

# Once dosya tipini goster
file src/nt36xxx.inf 2>/dev/null || xxd src/nt36xxx.inf | head -2
echo "---"

# UTF-16 LE olarak oku, ACPI\\XXX → Root\\SprdNvtTouch degistir, UTF-16 LE olarak yaz
python3 << 'PYEOF'
import re
with open('src/nt36xxx.inf', 'rb') as f:
    raw = f.read()

# BOM kontrol
if raw[:2] == b'\xff\xfe':
    enc = 'utf-16-le'
    bom = b'\xff\xfe'
    text = raw[2:].decode('utf-16-le')
elif raw[:2] == b'\xfe\xff':
    enc = 'utf-16-be'
    bom = b'\xfe\xff'
    text = raw[2:].decode('utf-16-be')
else:
    enc = 'utf-8'
    bom = b''
    text = raw.decode('utf-8')

print("Encoding:", enc)
print("Ilk 200 karakter:")
print(repr(text[:200]))

# Replace
new_text = re.sub(r'ACPI\\[A-Za-z0-9_]+', 'Root\\\\SprdNvtTouch', text)
print("Degisiklik sayisi:", len(re.findall(r'Root\\\\SprdNvtTouch', new_text)))

# Ayni encoding ile yaz
with open('src/nt36xxx.inf', 'wb') as f:
    f.write(bom + new_text.encode(enc))
print("OK: inf guncellendi")
PYEOF

echo ""
echo "Kontrol:"
python3 -c "
with open('src/nt36xxx.inf','rb') as f: raw=f.read()
if raw[:2]==b'\xff\xfe':
    t=raw[2:].decode('utf-16-le')
else:
    t=raw.decode('utf-8')
for line in t.splitlines():
    if 'Root' in line or 'ACPI' in line:
        print(line)
"
