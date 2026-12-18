import os, shutil

YML = r'''name: Build ARM64 Driver

on:
  push:
    branches: [ master ]
  workflow_dispatch:

jobs:
  build:
    runs-on: windows-2022
    steps:
      - uses: actions/checkout@v4

      - name: Toolchain tani
        shell: pwsh
        run: |
          $vs = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -property installationPath
          Write-Host "VS: $vs"
          $ts = Get-ChildItem "$vs\MSBuild\Microsoft\VC\v170\Platforms\ARM64\PlatformToolsets" -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name
          Write-Host "ARM64 toolsets: $ts"
          Get-ChildItem "C:\Program Files (x86)\Windows Kits\10\Include" -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name
          Write-Host "::notice title=Toolchain::VS=$vs | ARM64 toolsets=$ts"

      - name: WDK kur ve VSIX entegre et
        shell: pwsh
        run: |
          $vs = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -property installationPath
          $tsPath = "$vs\MSBuild\Microsoft\VC\v170\Platforms\ARM64\PlatformToolsets\WindowsKernelModeDriver10.0"
          $base = "C:\Program Files (x86)\Windows Kits\10\Include"
          $have = @(Get-ChildItem $base -Directory -ErrorAction SilentlyContinue | Where-Object { Test-Path (Join-Path $_.FullName "km\wdm.h") } | Select-Object -ExpandProperty Name)

          if ($have.Count -eq 0 -or !(Test-Path $tsPath)) {
            Write-Host "WDK yok, choco ile kuruluyor..."
            choco install windowsdriverkit11 -y --no-progress --ignore-checksums
            if ($LASTEXITCODE -ne 0) {
              Write-Host "windowsdriverkit11 basarisiz, windowsdriverkit10 deneniyor..."
              choco install windowsdriverkit10 -y --no-progress --ignore-checksums
            }
          }

          # VSIX'i VS 2022'ye kur (WDK MSBuild toolset icin sart)
          $vsix = Get-ChildItem "C:\Program Files (x86)\Windows Kits\10\Vsix" -Recurse -Filter "WDK.vsix" -ErrorAction SilentlyContinue | Select-Object -First 1
          if ($vsix -and (Test-Path "$vs\Common7\IDE\VSIXInstaller.exe")) {
            Write-Host "WDK VSIX kuruluyor: $($vsix.FullName)"
            Start-Process -FilePath "$vs\Common7\IDE\VSIXInstaller.exe" -ArgumentList "/q /a `"$($vsix.FullName)`"" -Wait
          } else {
            Write-Host "WDK.vsix bulunamadi veya VSIXInstaller yok"
          }

          $have2 = @(Get-ChildItem $base -Directory -ErrorAction SilentlyContinue | Where-Object { Test-Path (Join-Path $_.FullName "km\wdm.h") } | Select-Object -ExpandProperty Name)
          Write-Host "km\wdm.h olan surumler: $($have2 -join ', ')"
          $ts2 = Test-Path $tsPath
          Write-Host "ARM64 WDK toolset: $ts2"
          Write-Host "::notice title=WDK::km headers=$($have2 -join ', ') | toolset=$ts2"

          $pick = $null
          foreach ($v in @("10.0.22621.0", "10.0.26100.0", "10.0.19041.0")) { if ($have2 -contains $v) { $pick = $v; break } }
          if (-not $pick -and $have2.Count -gt 0) { $pick = ($have2 | Select-Object -Last 1) }
          if (-not $pick) { Write-Host "::error title=WDK::km\wdm.h hicbir surumde yok"; exit 1 }
          "WDK_VER=$pick" | Out-File -FilePath $env:GITHUB_ENV -Append -Encoding utf8
          Write-Host "Secilen WDK: $pick"

      - name: Build ARM64
        id: build
        continue-on-error: true
        shell: pwsh
        run: |
          $msbuild = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -requires Microsoft.Component.MSBuild -find "MSBuild\**\Bin\MSBuild.exe" | Select-Object -First 1
          if (!$msbuild) { $msbuild = "msbuild" }
          Write-Host "MSBuild: $msbuild | WDK_VER=$env:WDK_VER"
          & $msbuild contrib\nt36xxx.vcxproj /p:Configuration=Release /p:Platform=ARM64 /p:WindowsTargetPlatformVersion=$env:WDK_VER /p:SpectreMitigation=false /p:KMDF_VERSION_MINOR=31 /m /v:normal "/flp1:logfile=errors.log;errorsonly;verbosity=quiet" "/flp2:logfile=build.log;verbosity=normal" | Out-Null
          Write-Host "EXIT_CODE=$LASTEXITCODE"
          if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

      - name: Ozet (hata her zaman burada)
        if: always()
        shell: pwsh
        run: |
          $fence = '```'
          $lines = @("## Build sonucu: ${{ steps.build.outcome }}", "")
          if (Test-Path errors.log) {
            $e = Get-Content errors.log | Select-Object -Unique | Select-Object -First 80
            if ($e) { $lines += "### Hatalar"; $lines += ($fence + "text"); $lines += $e; $lines += $fence }
          }
          if (Test-Path build.log) {
            $lines += "### build.log son 40 satir"; $lines += ($fence + "text"); $lines += (Get-Content build.log -Tail 40); $lines += $fence
          }
          $o = Get-ChildItem build -Recurse -Include *.sys,*.inf,*.cat -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName
          $lines += "### Uretilen dosyalar"; $lines += ($fence + "text"); $lines += $(if ($o) { $o } else { "(yok)" }); $lines += $fence
          $lines | Out-File -FilePath $env:GITHUB_STEP_SUMMARY -Append -Encoding utf8
          if (Test-Path errors.log) {
            $e2 = (Get-Content errors.log | Select-Object -Unique | Select-Object -First 30) -join "`n"
            if ($e2) {
              $enc = $e2.Replace('%','%25').Replace("`r",'%0D').Replace("`n",'%0A')
              Write-Host "::error title=MSBuild errors::$enc"
            }
          }

      - name: Loglari ve ciktiyi yukle
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: build-output
          if-no-files-found: warn
          path: |
            build.log
            errors.log
            build/ARM64/Release/**

      - name: Derleme basarisizsa isi kirmizi yap
        if: steps.build.outcome == 'failure'
        shell: pwsh
        run: exit 1
'''

p = ".github/workflows/build.yml"
os.makedirs(".github/workflows", exist_ok=True)
open(p, "w", newline="\n").write(YML)
print("OK: workflow guncellendi (ci_fix3)")
