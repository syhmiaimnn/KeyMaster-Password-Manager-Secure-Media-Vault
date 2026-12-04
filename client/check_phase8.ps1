# KeyMaster - Phase 8 check (ID Guard: the Photo Finder)
#
# What it does: looks at your project, tells you which Phase 8 files are
# missing, saved under a wrong name, or still the old version, checks that the
# three new packages and the gallery permissions are in place, runs "flutter
# analyze" and all the tests (sensitive_rules_test.dart is the new one), and
# lists every problem. It changes nothing.
#
# How to run it (Terminal in VS Code, inside the client folder):
#   powershell -ExecutionPolicy Bypass -File .\check_phase8.ps1
#
# It writes phase8_report.txt (short), phase8_analyze.txt (full analyzer
# output) and phase8_test.txt (test output) next to pubspec.yaml.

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

# Each Phase 8 file, and words that are only in the NEW version of it.
$checks = @(
    @{ Path = 'lib/sensitive_rules.dart';              Markers = @('enum SensitiveKind', 'hasCardLookalike') },
    @{ Path = 'lib/photo_finder_service.dart';         Markers = @('class PhotoFinderService', 'deleteWithIds', 'firstError') },
    @{ Path = 'lib/photo_finder_screen.dart';          Markers = @('class PhotoFinderScreen', 'Find private photos in your gallery', 'Technical detail') },
    @{ Path = 'lib/media_vault_screen.dart';           Markers = @('PhotoFinderScreen', '_finderCard') },
    @{ Path = 'test/sensitive_rules_test.dart';        Markers = @('SensitiveRules.analyze', 'possible card on four lines') }
)

$problems = 0
Say '== 1. Are the Phase 8 files in place? ==' 'Cyan'

foreach ($c in $checks) {
    $path = $c.Path
    if (-not (Test-Path $path)) {
        $problems++
        Say ("MISSING     " + $path) 'Red'
        $hit = Get-ChildItem -Path 'lib', 'test' -Recurse -Filter '*.dart' -ErrorAction SilentlyContinue |
            Select-String -SimpleMatch $c.Markers[0] -List |
            Select-Object -First 1
        if ($hit) {
            Say ("            the code is saved as " + (Rel $hit.Path) + " -> rename that file to " + (Split-Path $path -Leaf) + " (same folder: " + (Split-Path $path -Parent) + ")") 'Yellow'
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
        Say '            -> paste the whole new file again, from the first line to the last.' 'Yellow'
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

# Dart files that are not part of the project (typos in the name, copies)
$odd = Get-ChildItem -Path 'lib' -Recurse -Filter '*.dart' -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '(copy|\(\d+\)|_text\.dart$|_old|_new|backup)' }
foreach ($o in $odd) {
    Say ("SUSPICIOUS  " + $o.Name + " looks like a copy or a typo. Delete it if you do not need it.") 'Yellow'
}

Say ''
if ($problems -eq 0) {
    Say 'All Phase 8 files are in place.' 'Green'
}
else {
    Say ("$problems problem(s) found in step 1. Fix these first, then run this check again.") 'Yellow'
}


# The three packages and the gallery permissions
Say ''
Say '== 2. Packages, gallery permissions and release rules ==' 'Cyan'
$setupProblems = 0

$pubspec = Get-Content -Raw -Path 'pubspec.yaml'
if ($null -eq $pubspec) { $pubspec = '' }
foreach ($pkg in @('photo_manager', 'google_mlkit_text_recognition', 'wakelock_plus')) {
    if ($pubspec -match ('(?m)^\s+' + $pkg + ':')) {
        Say ("ok          " + $pkg + " is in pubspec.yaml") 'Green'
    }
    else {
        $setupProblems++
        Say ("MISSING     " + $pkg + " is not in pubspec.yaml") 'Red'
        Say ("            -> run:  flutter pub add " + $pkg) 'Yellow'
    }
}

$manifestPath = 'android/app/src/main/AndroidManifest.xml'
if (-not (Test-Path $manifestPath)) {
    $setupProblems++
    Say ("MISSING     " + $manifestPath) 'Red'
}
else {
    $manifest = Get-Content -Raw -Path $manifestPath
    if ($null -eq $manifest) { $manifest = '' }
    foreach ($perm in @('READ_MEDIA_IMAGES', 'READ_EXTERNAL_STORAGE', 'READ_MEDIA_VISUAL_USER_SELECTED')) {
        if ($manifest.Contains('android.permission.' + $perm)) {
            Say ("ok          the " + $perm + " permission is in AndroidManifest.xml") 'Green'
        }
        else {
            $setupProblems++
            Say ("MISSING     the " + $perm + " permission is not in AndroidManifest.xml") 'Red'
            Say '            -> run:  powershell -ExecutionPolicy Bypass -File .\add_gallery_permissions.ps1' 'Yellow'
        }
    }
}

# The release build rules for the text-reading plugin
if (Test-Path 'android/app/proguard-rules.pro') {
    Say 'ok          android/app/proguard-rules.pro' 'Green'
}
else {
    $setupProblems++
    Say 'MISSING     android/app/proguard-rules.pro' 'Red'
    Say '            -> copy it from the Phase 8 zip (android/app folder).' 'Yellow'
}
$gradlePath = 'android/app/build.gradle.kts'
if (Test-Path $gradlePath) {
    $gradle = Get-Content -Raw -Path $gradlePath
    if ($null -eq $gradle) { $gradle = '' }
    if ($gradle.Contains('proguard-rules.pro')) {
        Say 'ok          android/app/build.gradle.kts uses proguard-rules.pro' 'Green'
    }
    else {
        $setupProblems++
        Say 'OLD         android/app/build.gradle.kts does not use proguard-rules.pro' 'Red'
        Say '            -> copy build.gradle.kts from the Phase 8 zip (android/app folder).' 'Yellow'
    }
}
else {
    $setupProblems++
    Say ('MISSING     ' + $gradlePath) 'Red'
}

$problems += $setupProblems
if ($setupProblems -eq 0) {
    Say 'The packages, permissions and release rules are in place.' 'Green'
}

# flutter analyze
Say ''
Say '== 3. What does the analyzer say? ==' 'Cyan'
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Say 'flutter was not found in this terminal. Open the terminal inside VS Code and run again.' 'Red'
}
else {
    Say 'Running flutter pub get ...'
    $pub = @(flutter pub get 2>&1 | ForEach-Object { $_.ToString() })
    if ($LASTEXITCODE -ne 0) {
        Say 'flutter pub get failed. The last lines:' 'Red'
        foreach ($l in ($pub | Select-Object -Last 25)) { Say $l.Trim() 'Red' }
    }
    Say 'Running flutter analyze (about 30 seconds) ...'
    $out = @(flutter analyze --no-pub 2>&1 | ForEach-Object { $_.ToString() })
    Set-Content -Path 'phase8_analyze.txt' -Value $out -Encoding UTF8

    $errors = @($out | Where-Object { $_ -match '^\s*error\b' })
    $warnings = @($out | Where-Object { $_ -match '^\s*warning\b' })
    $infos = @($out | Where-Object { $_ -match '^\s*info\b' })

    Say ("errors: " + $errors.Count + "    warnings: " + $warnings.Count + "    infos: " + $infos.Count)
    $shown = 0
    foreach ($e in $errors) {
        if ($shown -ge 40) { Say '... (more in phase8_analyze.txt)'; break }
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

# flutter test (all tests, about a minute)
Say ''
Say '== 4. Do the tests pass? ==' 'Cyan'
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Say 'flutter was not found, so the tests were skipped.' 'Red'
}
else {
    Say 'Running all the tests, including the new sensitive_rules_test.dart ...'
    $t = @(flutter test 2>&1 | ForEach-Object { $_.ToString() })
    Set-Content -Path 'phase8_test.txt' -Value $t -Encoding UTF8

    $failed = @($t | Where-Object { $_ -match '\[E\]' })
    $last = ($t | Where-Object { $_ -match 'All tests passed|Some tests failed|Error:' } | Select-Object -Last 1)
    if ($last -and $last -match 'All tests passed') {
        Say 'All the tests passed.' 'Green'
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

Set-Content -Path 'phase8_report.txt' -Value $report -Encoding UTF8
Write-Host ''
if (Test-Path 'phase8_analyze.txt') {
    Write-Host 'Saved phase8_report.txt, phase8_analyze.txt and phase8_test.txt in this folder.' -ForegroundColor Cyan
}
else {
    Write-Host 'Saved phase8_report.txt in this folder.' -ForegroundColor Cyan
}
Write-Host 'If something is still red, send me phase8_report.txt.' -ForegroundColor Cyan
