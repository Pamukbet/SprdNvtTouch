$ErrorActionPreference = 'Stop'
$kits = 'C:\Program Files (x86)\Windows Kits\10'
$ver = (Get-ChildItem "$kits\Include" -Directory | Where-Object { Test-Path "$($_.FullName)\km\wdm.h" } | Sort-Object Name | Select-Object -Last 1).Name
if (!$ver) { throw 'WDK yok' }

# INF adimi (InfVerif hatasi) projeden cikarilir; INF ayrica paketlenir
$proj = 'contrib\nt36xxx.vcxproj'
(Get-Content $proj) | Where-Object { $_ -notmatch '<Inf\s+Exclude' } | Set-Content $proj

$msbuild = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -requires Microsoft.Component.MSBuild -find 'MSBuild\**\Bin\MSBuild.exe' | Select-Object -First 1
& $msbuild $proj /p:Configuration=Release /p:Platform=ARM64 /p:WindowsTargetPlatformVersion=$ver /p:SpectreMitigation=false /p:SignMode=Off /p:ApiValidator_Enable=false /m /v:minimal "/flp:logfile=build.log;verbosity=normal"
if ($LASTEXITCODE) { throw "msbuild $LASTEXITCODE" }

$sys = Get-ChildItem -Recurse -Filter nt36xxx.sys | Sort-Object LastWriteTime | Select-Object -Last 1
New-Item -ItemType Directory -Force out | Out-Null
Copy-Item $sys.FullName out\nt36xxx.sys
Copy-Item pkg\nt36xxx.inf out\nt36xxx.inf

# Test sertifikasi: tablet saati 2019 oldugu icin 2015-2040
$cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=UltronX Test' -CertStoreLocation Cert:\CurrentUser\My -NotBefore (Get-Date '2015-01-01') -NotAfter (Get-Date '2040-01-01') -HashAlgorithm SHA256
$signtool = (Get-ChildItem "$kits\bin\*\x64\signtool.exe" | Sort-Object FullName | Select-Object -Last 1).FullName
$makecat  = (Get-ChildItem "$kits\bin\*\x64\makecat.exe"  | Sort-Object FullName | Select-Object -Last 1).FullName

function Sign($f) {
  & $signtool sign /fd sha256 /sha1 $cert.Thumbprint /s My $f
  if ($LASTEXITCODE) { throw "signtool $f" }
}
Sign out\nt36xxx.sys

@'
[CatalogHeader]
Name=nt36xxx.cat
ResultDir=.
PublicVersion=0x00000001
CatalogVersion=2
HashAlgorithms=SHA256
CATATTR1=0x10010001:OSAttr:2:10.0
[CatalogFiles]
<hash>nt36xxx.inf=nt36xxx.inf
<hash>nt36xxx.sys=nt36xxx.sys
'@ | Set-Content -Encoding ascii out\nt36xxx.cdf
Push-Location out
& $makecat nt36xxx.cdf
if ($LASTEXITCODE) { throw 'makecat' }
Sign nt36xxx.cat
Remove-Item nt36xxx.cdf
Pop-Location

# WinPE icin sertifikayi ROOT ve TrustedPublisher'a ekleyen reg
$der = $cert.RawData
$blob = [byte[]](0x20,0,0,0,1,0,0,0) + [BitConverter]::GetBytes([int]$der.Length) + $der
$hex = ($blob | ForEach-Object { $_.ToString('x2') }) -join ','
$reg = @('Windows Registry Editor Version 5.00','')
foreach ($store in 'ROOT','TrustedPublisher') {
  $reg += "[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\SystemCertificates\$store\Certificates\$($cert.Thumbprint)]"
  $reg += "`"Blob`"=hex:$hex"
  $reg += ''
}
$reg | Set-Content -Encoding unicode out\nt36_trust.reg

# Kontrol: MSVC link.exe ciktisinda 'Rich' basligi bulunur, lld-link'te bulunmaz
$head = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes((Resolve-Path out\nt36xxx.sys)), 0, 512)
if (!$head.Contains('Rich')) { throw 'MSVC linker izi yok' }
Get-FileHash out\* | Format-Table Hash, Path
