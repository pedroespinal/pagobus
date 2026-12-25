<#
.SYNOPSIS
  PagoBus: audita, incrementa la version y compila el release FIRMADO.
  Creado por: Pedro Espinal - (c) Todos los derechos reservados 2026

.PARAMETER Major / Minor / Patch
  Sube la version mayor / menor / parche. Sin ninguno, solo avanza el numero de build.
.PARAMETER NoCopy
  No copiar el resultado a C:\Programas-Compilados\PagoBus.

  Firma: android\key.properties + android\pagobus-release.jks (gratuita, autogenerada).
  IMPORTANTE: respalde ese .jks y key.properties; sin ellos no podra publicar
  actualizaciones que se instalen sobre la version anterior.
#>
param([switch]$Major, [switch]$Minor, [switch]$Patch, [switch]$NoCopy)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$env:PATH = "$env:USERPROFILE\flutter\3.41.7\bin;$env:PATH"

function Write-Step($m) { Write-Host ""; Write-Host "== $m ==" -ForegroundColor Cyan }

if (-not (Test-Path "android\key.properties") -or -not (Test-Path "android\pagobus-release.jks")) {
    Write-Host "Falta android\key.properties o android\pagobus-release.jks: el APK no saldria firmado." -ForegroundColor Red
    exit 1
}

Write-Step "1/5 Auditoria: flutter analyze"
flutter analyze --no-fatal-infos
if ($LASTEXITCODE -ne 0) { Write-Host "Auditoria fallida. No se compila nada." -ForegroundColor Red; exit 1 }

Write-Step "2/5 Auditoria: flutter test"
if (Test-Path "test") {
    flutter test
    if ($LASTEXITCODE -ne 0) { Write-Host "Tests fallidos. No se compila nada." -ForegroundColor Red; exit 1 }
}

Write-Step "3/5 Incrementando version"
$pub = Join-Path $root "pubspec.yaml"
$c = Get-Content $pub -Raw
if ($c -notmatch 'version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)') { Write-Host "No se pudo leer version en pubspec.yaml" -ForegroundColor Red; exit 1 }
$maj=[int]$Matches[1]; $min=[int]$Matches[2]; $pat=[int]$Matches[3]; $bld=[int]$Matches[4]
if ($Major) { $maj++; $min=0; $pat=0 } elseif ($Minor) { $min++; $pat=0 } elseif ($Patch) { $pat++ }
$bld++
$ver = "$maj.$min.$pat+$bld"
Set-Content $pub ($c -replace 'version:\s*\d+\.\d+\.\d+\+\d+', "version: $ver") -NoNewline
Write-Host "Nueva version: $ver"

Write-Step "4/5 Compilando APK release firmado"
flutter build apk --release
if ($LASTEXITCODE -ne 0) { Write-Host "Fallo al compilar el APK." -ForegroundColor Red; exit 1 }
flutter build appbundle --release
if ($LASTEXITCODE -ne 0) { Write-Host "Fallo al compilar el App Bundle." -ForegroundColor Red; exit 1 }

Write-Step "5/5 Archivando"
$rel = Join-Path $root "releases\v$ver"
New-Item -ItemType Directory -Force $rel | Out-Null
$apk = Join-Path $rel "pagobus-v$ver.apk"
Copy-Item "build\app\outputs\flutter-apk\app-release.apk" $apk -Force
Copy-Item "build\app\outputs\bundle\release\app-release.aab" (Join-Path $rel "pagobus-v$ver.aab") -Force

if (-not $NoCopy) {
    $dest = "C:\Programas-Compilados\PagoBus"
    New-Item -ItemType Directory -Force $dest | Out-Null
    Get-ChildItem $dest -File | Remove-Item -Force      # solo se conserva la version mas reciente
    Copy-Item $apk $dest -Force
    Copy-Item (Join-Path $rel "pagobus-v$ver.aab") $dest -Force
}
Write-Host ""
Write-Host "Listo. PagoBus $ver compilado y firmado: $rel" -ForegroundColor Green
