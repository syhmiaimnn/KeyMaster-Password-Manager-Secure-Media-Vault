# KeyMaster Tier 2 - install the Rust engine libraries
#
# What it does: takes the zip that you downloaded from GitHub (the artifact
# "keymaster-engine-android"), checks the three libraries inside it, and copies
# them to android\app\src\main\jniLibs\<cpu>\libkeymaster_engine.so, where
# Android picks them up. It changes nothing else.
#
# How to run (Terminal in VS Code, inside the client folder):
#   powershell -ExecutionPolicy Bypass -File .\install_engine_libs.ps1
# If the zip is not in your Downloads folder, give its path:
#   powershell -ExecutionPolicy Bypass -File .\install_engine_libs.ps1 -Zip "D:\files\keymaster-engine-android.zip"

param(
    [string]$Zip = ''
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path 'pubspec.yaml')) {
    Write-Host 'Run this inside the client folder (the one that contains pubspec.yaml).' -ForegroundColor Red
    exit 1
}

$abis = @('arm64-v8a', 'armeabi-v7a', 'x86_64')

# 1. Find the zip
if ($Zip -eq '') {
    $folders = @((Join-Path $env:USERPROFILE 'Downloads'), (Get-Location).Path)
    $found = @()
    foreach ($f in $folders) {
        if (Test-Path $f) {
            $found += Get-ChildItem -Path $f -Filter 'keymaster-engine-android*.zip' -File -ErrorAction SilentlyContinue
        }
    }
    if ($found.Count -eq 0) {
        Write-Host 'I could not find keymaster-engine-android.zip in your Downloads folder or here.' -ForegroundColor Red
        Write-Host 'Download it from GitHub (Actions -> the latest "Crypto engine" run -> Artifacts)' -ForegroundColor Yellow
        Write-Host 'and run this again, or give the path:  -Zip "C:\path\keymaster-engine-android.zip"' -ForegroundColor Yellow
        exit 1
    }
    $Zip = ($found | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
}
if (-not (Test-Path $Zip)) {
    Write-Host ("The file does not exist: " + $Zip) -ForegroundColor Red
    exit 1
}
Write-Host ("Using " + $Zip) -ForegroundColor Cyan

# 2. Unpack to a temporary folder
$temp = Join-Path $env:TEMP ('km_engine_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temp | Out-Null
Expand-Archive -Path $Zip -DestinationPath $temp -Force

function Test-Elf {
    param([string]$Path)
    $fs = [System.IO.File]::OpenRead($Path)
    try {
        $buf = New-Object byte[] 4
        $null = $fs.Read($buf, 0, 4)
    }
    finally { $fs.Close() }
    return ($buf[0] -eq 0x7F -and $buf[1] -eq 0x45 -and $buf[2] -eq 0x4C -and $buf[3] -eq 0x46)
}

# 3. Check and copy each library
$problems = 0
foreach ($abi in $abis) {
    $hit = Get-ChildItem -Path $temp -Recurse -Filter 'libkeymaster_engine.so' -File |
        Where-Object { $_.Directory.Name -eq $abi } |
        Select-Object -First 1
    if (-not $hit) {
        $problems++
        Write-Host ("MISSING   " + $abi + " is not in the zip") -ForegroundColor Red
        continue
    }
    if ($hit.Length -lt 50000) {
        $problems++
        Write-Host ("TOO SMALL " + $abi + " (" + $hit.Length + " bytes)") -ForegroundColor Red
        continue
    }
    if (-not (Test-Elf $hit.FullName)) {
        $problems++
        Write-Host ("NOT A LIBRARY " + $abi + " (it does not start with ELF)") -ForegroundColor Red
        continue
    }
    $dest = Join-Path (Join-Path 'android\app\src\main\jniLibs' $abi) 'libkeymaster_engine.so'
    New-Item -ItemType Directory -Path (Split-Path $dest -Parent) -Force | Out-Null
    Copy-Item -Path $hit.FullName -Destination $dest -Force
    $hash = (Get-FileHash -Path $dest -Algorithm SHA256).Hash.ToLower()
    Write-Host ("ok        " + $dest + "  " + $hit.Length + " bytes") -ForegroundColor Green
    Write-Host ("          sha256 " + $hash)
}

Remove-Item -Path $temp -Recurse -Force -ErrorAction SilentlyContinue

Write-Host ''
if ($problems -gt 0) {
    Write-Host ("$problems problem(s). Nothing was installed for the red ones. Download the zip again from the latest green GitHub run.") -ForegroundColor Red
    exit 1
}

Write-Host 'All three libraries are installed.' -ForegroundColor Green
Write-Host 'Next:' -ForegroundColor Cyan
Write-Host '  git add android/app/src/main/jniLibs'
Write-Host '  flutter run --release'
Write-Host 'Then open Settings -> Diagnostics -> Crypto engine. It should say "Rust engine".'
