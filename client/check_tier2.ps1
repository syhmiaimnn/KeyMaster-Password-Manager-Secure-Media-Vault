# KeyMaster - Tier 2 check
#
# What it does: looks at your project, tells you which Tier 2 files are
# missing, saved under a wrong name, or still the old version, checks that the
# ffi package is in pubspec.yaml, looks for the Android libraries of the Rust
# engine, runs "flutter analyze" and all the tests, and lists every problem.
# It changes nothing.
#
# How to run (Terminal in VS Code, inside the client folder):
#   powershell -ExecutionPolicy Bypass -File .\check_tier2.ps1
# Before you have installed the libraries, the library part only warns.
# After installing them, run it with -RequireLibs to make missing libraries
# count as a problem:
#   powershell -ExecutionPolicy Bypass -File .\check_tier2.ps1 -RequireLibs
#
# It writes tier2_report.txt (short), tier2_analyze.txt (full analyzer output)
# and tier2_test.txt (test output) next to pubspec.yaml.

param(
    [switch]$RequireLibs
)

$report = New-Object System.Collections.Generic.List[string]

function Say {
    param([string]$Text, [string]$Color = 'White')
    Write-Host $Text -ForegroundColor $Color
    $report.Add($Text)
}

function Rel {
    param([string]$Full)
    $root = (Get-Location).Path
    if ($Full.StartsWith($root)) { return $Full.Substring($root.Length).TrimStart('\', '/') }
    return $Full
}

if (-not (Test-Path 'pubspec.yaml')) {
    Write-Host 'Run this inside the client folder (the one that contains pubspec.yaml).' -ForegroundColor Red
    exit 1
}

# Each Tier 2 file, and words that are only in the NEW version of it.
# Paths that start with ..\ are in the repository folder, one level above client.
$checks = @(
    @{ Path = 'lib/native_engine.dart';           Markers = @('class NativeEngine', 'km_aes256gcm_seal', 'tryOpen') },
    @{ Path = 'lib/engine_vectors.dart';          Markers = @('aesVectors', 'argonVectors') },
    @{ Path = 'lib/engine_status_screen.dart';    Markers = @('class EngineStatusScreen', 'Compare Rust and Dart') },
    @{ Path = 'lib/crypto_service.dart';          Markers = @('prepareEngine', 'enginesAgree', 'benchmarkEngine') },
    @{ Path = 'lib/main.dart';                    Markers = @('CryptoService.prepareEngine') },
    @{ Path = 'lib/settings_screen.dart';         Markers = @("title: 'Crypto engine'", 'EngineStatusScreen', 'Measured with the') },
    @{ Path = 'test/engine_vectors_test.dart';    Markers = @('answers made by OpenSSL', 'deriveUnlockKey') },
    @{ Path = 'test/native_engine_test.dart';     Markers = @('KEYMASTER_ENGINE_LIB', 'Rust seals, Dart opens') },
    @{ Path = '..\engine\Cargo.toml';             Markers = @('keymaster_engine', 'argon2', 'aes-gcm') },
    @{ Path = '..\engine\src\lib.rs';             Markers = @('ABI_VERSION', 'pub mod ffi') },
    @{ Path = '..\engine\src\error.rs';           Markers = @('AuthenticationFailed', 'InputTooShort') },
    @{ Path = '..\engine\src\random.rs';          Markers = @('OsRng') },
    @{ Path = '..\engine\src\cipher.rs';          Markers = @('Aes256Gcm', 'pub fn open') },
    @{ Path = '..\engine\src\kdf.rs';             Markers = @('MAX_MEMORY_KIB', 'hash_password_into_with_memory') },
    @{ Path = '..\engine\src\ffi.rs';             Markers = @('km_argon2id', 'catch_unwind') },
    @{ Path = '..\engine\tests\common\mod.rs';    Markers = @('ARGON_VECTORS', 'AES_VECTORS') },
    @{ Path = '..\engine\tests\vectors.rs';       Markers = @('argon2id_gives_the_reference_bytes') },
    @{ Path = '..\engine\tests\ffi.rs';           Markers = @('error_codes_never_change') },
    @{ Path = '..\.github\workflows\engine.yml';  Markers = @('cargo ndk', 'keymaster-engine-android') }
)

$problems = 0
Say '== 1. Are the Tier 2 files in place? ==' 'Cyan'

foreach ($c in $checks) {
    $path = $c.Path
    if (-not (Test-Path $path)) {
        $problems++
        Say ("MISSING     " + $path) 'Red'
        if ($path.StartsWith('lib') -or $path.StartsWith('test')) {
            $hit = Get-ChildItem -Path 'lib', 'test' -Recurse -Filter '*.dart' -ErrorAction SilentlyContinue |
                Select-String -SimpleMatch $c.Markers[0] -List |
                Select-Object -First 1
            if ($hit) {
                Say ("            the code is saved as " + (Rel $hit.Path) + " -> rename that file to " + (Split-Path $path -Leaf) + " (same folder: " + (Split-Path $path -Parent) + ")") 'Yellow'
            }
        }
        else {
            Say '            -> this one belongs in the repository folder (the one that holds the client folder), not inside client.' 'Yellow'
        }
        continue
    }
    $text = Get-Content -Raw -Path $path
    if ($null -eq $text) { $text = '' }
    $absent = @()
    foreach ($m in $c.Markers) {
        if (-not $text.Contains($m)) { $absent += $m }
    }
    if ($absent.Count -gt 0) {
        $problems++
        Say ("OLD/BROKEN  " + $path + "  (does not contain: " + ($absent -join ', ') + ")") 'Red'
        Say '            -> copy the whole new file again, from the first line to the last.' 'Yellow'
    }
    else {
        Say ("ok          " + $path) 'Green'
    }
}

# The same file name twice (for example one copy in lib and one in a sub-folder)
$dups = Get-ChildItem -Path 'lib', 'test' -Recurse -Filter '*.dart' -ErrorAction SilentlyContinue |
    Group-Object Name | Where-Object { $_.Count -gt 1 }
foreach ($d in $dups) {
    $problems++
    Say ("DUPLICATE   " + $d.Name + " exists in " + (($d.Group | ForEach-Object { Rel $_.DirectoryName }) -join '  AND  ')) 'Red'
}

Say ''
if ($problems -eq 0) {
    Say 'All Tier 2 files are in place.' 'Green'
}
else {
    Say ("$problems problem(s) found in step 1. Fix these first, then run this check again.") 'Yellow'
}

# The ffi package
Say ''
Say '== 2. The ffi package ==' 'Cyan'
$pubspec = Get-Content -Raw -Path 'pubspec.yaml'
if ($null -eq $pubspec) { $pubspec = '' }
if ($pubspec -match '(?m)^\s+ffi:') {
    Say 'ok          the ffi package is in pubspec.yaml' 'Green'
}
else {
    $problems++
    Say 'MISSING     the ffi package is not in pubspec.yaml' 'Red'
    Say '            -> run:  flutter pub add ffi' 'Yellow'
}

# The Android libraries
Say ''
Say '== 3. The Android libraries of the Rust engine ==' 'Cyan'
$libsFound = 0
foreach ($abi in @('arm64-v8a', 'armeabi-v7a', 'x86_64')) {
    $lib = "android/app/src/main/jniLibs/$abi/libkeymaster_engine.so"
    if (Test-Path $lib) {
        $size = (Get-Item $lib).Length
        $fs = [System.IO.File]::OpenRead((Resolve-Path $lib).Path)
        try {
            $buf = New-Object byte[] 4
            $null = $fs.Read($buf, 0, 4)
        }
        finally { $fs.Close() }
        $isElf = ($buf[0] -eq 0x7F -and $buf[1] -eq 0x45 -and $buf[2] -eq 0x4C -and $buf[3] -eq 0x46)
        if ($isElf -and $size -gt 50000) {
            $libsFound++
            Say ("ok          " + $lib + "  (" + $size + " bytes)") 'Green'
        }
        else {
            $problems++
            Say ("BROKEN      " + $lib + " is not a valid library. Run install_engine_libs.ps1 again.") 'Red'
        }
    }
    else {
        if ($RequireLibs) {
            $problems++
            Say ("MISSING     " + $lib) 'Red'
        }
        else {
            Say ("not yet     " + $lib) 'Yellow'
        }
    }
}
if ($libsFound -eq 3) {
    Say 'All three libraries are installed.' 'Green'
    if (Get-Command git -ErrorAction SilentlyContinue) {
        & git check-ignore -q 'android/app/src/main/jniLibs/arm64-v8a/libkeymaster_engine.so' 2>$null
        if ($LASTEXITCODE -eq 0) {
            $problems++
            Say 'git is set to IGNORE the libraries, so they would not be pushed.' 'Red'
            Say '            -> look for "*.so" or "jniLibs" in the .gitignore files and remove that line.' 'Yellow'
        }
        else {
            Say 'ok          git will include the libraries when you push.' 'Green'
        }
    }
}
elseif (-not $RequireLibs) {
    Say 'The libraries are not installed yet. That is fine until step 4 of the guide.' 'Yellow'
    Say 'Without them the app uses the Dart code, so everything still works.' 'Yellow'
}

# flutter analyze
Say ''
Say '== 4. What does the analyzer say? ==' 'Cyan'
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Say 'flutter was not found in this terminal. Open the terminal inside VS Code and run again.' 'Red'
}
else {
    Say 'Running flutter pub get ...'
    flutter pub get 2>&1 | Out-Null
    Say 'Running flutter analyze (about 30 seconds) ...'
    $out = @(flutter analyze --no-pub 2>&1 | ForEach-Object { $_.ToString() })
    Set-Content -Path 'tier2_analyze.txt' -Value $out -Encoding UTF8

    $errors = @($out | Where-Object { $_ -match '^\s*error\b' })
    $warnings = @($out | Where-Object { $_ -match '^\s*warning\b' })
    $infos = @($out | Where-Object { $_ -match '^\s*info\b' })

    Say ("errors: " + $errors.Count + "    warnings: " + $warnings.Count + "    infos: " + $infos.Count)
    $shown = 0
    foreach ($e in $errors) {
        if ($shown -ge 40) { Say '... (more in tier2_analyze.txt)'; break }
        Say $e.Trim() 'Red'
        $shown++
    }
    foreach ($w in ($warnings | Select-Object -First 15)) {
        Say $w.Trim() 'Yellow'
    }
    if ($errors.Count -eq 0) {
        Say 'The analyzer found no errors.' 'Green'
    }
}

# flutter test (all tests, about a minute or two)
Say ''
Say '== 5. Do the tests pass? ==' 'Cyan'
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Say 'flutter was not found, so the tests were skipped.' 'Red'
}
else {
    Say 'Running all the tests. The Argon2id answer checks take a while in debug mode ...'
    $t = @(flutter test 2>&1 | ForEach-Object { $_.ToString() })
    Set-Content -Path 'tier2_test.txt' -Value $t -Encoding UTF8

    $last = ($t | Where-Object { $_ -match 'All tests passed|Some tests failed|Error:' } | Select-Object -Last 1)
    if ($last -and $last -match 'All tests passed') {
        Say 'All the tests passed.' 'Green'
        Say 'The tests that load the Rust library are skipped on Windows. GitHub runs them.' 'Yellow'
    }
    else {
        Say 'The tests did not all pass. The first problems:' 'Red'
        $shown = 0
        foreach ($line in $t) {
            if ($line -match '\[E\]|Expected:|Actual:|Error:|reason') {
                if ($shown -ge 25) { break }
                Say $line.Trim() 'Red'
                $shown++
            }
        }
        if ($shown -eq 0 -and $t.Count -gt 0) {
            foreach ($line in ($t | Select-Object -Last 15)) { Say $line.Trim() 'Red' }
        }
    }
}

Set-Content -Path 'tier2_report.txt' -Value $report -Encoding UTF8
Write-Host ''
if (Test-Path 'tier2_analyze.txt') {
    Write-Host 'Saved tier2_report.txt, tier2_analyze.txt and tier2_test.txt in this folder.' -ForegroundColor Cyan
}
else {
    Write-Host 'Saved tier2_report.txt in this folder.' -ForegroundColor Cyan
}
Write-Host 'If something is still red, send me tier2_report.txt.' -ForegroundColor Cyan
