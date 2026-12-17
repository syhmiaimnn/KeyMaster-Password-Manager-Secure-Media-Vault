# KeyMaster - Tier 3 check (blind sync server + Sync in the app)
#
# What it does: looks at your project and tells you which Tier 3 files are
# missing, saved under a wrong name, or still the old version; checks the
# Android network setting; runs the SERVER tests (npm install, npm test);
# runs "flutter analyze" and all the Flutter tests; and lists every problem.
# It changes nothing except that "npm install" fills the server's node_modules
# folder and "flutter pub get" refreshes packages.
#
# How to run it (Terminal in VS Code, inside the client folder):
#   Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
#   .\check_tier3.ps1
#
# It writes tier3_report.txt (short), tier3_server_test.txt, tier3_analyze.txt
# and tier3_test.txt next to pubspec.yaml. Do not commit those files.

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

# Each Tier 3 file, and words that are only in the NEW version of it.
# Paths that start with ..\ are in the repository folder, one level above client.
$checks = @(
    @{ Path = 'lib/sync_planner.dart';          Markers = @('class SyncPlanner', 'enum SyncAction', 'static int claim') },
    @{ Path = 'lib/sync_url.dart';              Markers = @('class SyncUrl', 'A plain http:// address is only allowed') },
    @{ Path = 'lib/sync_state.dart';            Markers = @('class SyncState', 'static SyncState parse') },
    @{ Path = 'lib/sync_crypto.dart';           Markers = @('class SyncCrypto', 'keymaster:v1:sync-item', 'keymaster/sync/v1/argon2-salt') },
    @{ Path = 'lib/sync_payload.dart';          Markers = @('class SyncPayload', 'toUtc()') },
    @{ Path = 'lib/sync_client.dart';           Markers = @('class SyncClient', 'enum SyncProblem', 'putItem') },
    @{ Path = 'lib/sync_service.dart';          Markers = @('class SyncService', 'prepareRestore', 'adoptRestore', 'sync_state_v1') },
    @{ Path = 'lib/sync_screen.dart';           Markers = @('class SyncScreen', 'Delete the server copy', 'What the server recorded') },
    @{ Path = 'lib/restore_sync_screen.dart';   Markers = @('class RestoreSyncScreen', 'Find my items') },
    @{ Path = 'lib/settings_screen.dart';       Markers = @("title: 'Sync (prototype)'", 'SyncScreen', 'Measured with the') },
    @{ Path = 'lib/onboarding_screen.dart';     Markers = @('Restore from KeyMaster Sync', 'RestoreSyncScreen') },
    @{ Path = 'lib/pin_setup_screen.dart';      Markers = @('SyncRestorePlan', 'adoptRestore', 'storeRecoveryWords') },
    @{ Path = 'test/sync_planner_test.dart';    Markers = @('SyncPlanner table', 'SyncPlanner.claim') },
    @{ Path = 'test/sync_url_test.dart';        Markers = @('SyncUrl table') },
    @{ Path = 'test/sync_crypto_test.dart';     Markers = @('known answers', 'Python program') },
    @{ Path = 'test/sync_state_test.dart';      Markers = @('copyWith changes only what it is given') },
    @{ Path = 'test/sync_payload_test.dart';    Markers = @('only passwords and notes are synced') },
    @{ Path = 'test/sync_client_test.dart';     Markers = @('a KeyMaster server is accepted', 'HttpServer.bind') },
    @{ Path = '..\server\package.json';         Markers = @('keymaster-blind-server', '"express"', '"mongoose"') },
    @{ Path = '..\server\package-lock.json';    Markers = @('keymaster-blind-server') },
    @{ Path = '..\server\.env.example';         Markers = @('MONGODB_URI', 'JWT_SECRET') },
    @{ Path = '..\server\src\app.js';           Markers = @('createApp', 'version_conflict', 'locked') },
    @{ Path = '..\server\src\auth.js';          Markers = @('scrypt') },
    @{ Path = '..\server\src\config.js';        Markers = @('JWT_SECRET') },
    @{ Path = '..\server\src\validate.js';      Markers = @('parseAuthKey') },
    @{ Path = '..\server\src\store_memory.js';  Markers = @('createMemoryStore') },
    @{ Path = '..\server\src\store_mongo.js';   Markers = @('createMongoStore') },
    @{ Path = '..\server\src\index.js';         Markers = @('--memory', 'listening') },
    @{ Path = '..\server\scripts\dump.js';      Markers = @('--find') },
    @{ Path = '..\server\test\api.test.js';     Markers = @('version_conflict') },
    @{ Path = '..\server\test\contract.js';     Markers = @('pages with a limit and says when there is more') },
    @{ Path = '..\server\test\store_memory.test.js'; Markers = @('contract') },
    @{ Path = '..\server\test\store_mongo.test.js';  Markers = @('keymaster_test_') }
)

$problems = 0
Say '== 1. Are the Tier 3 files in place? ==' 'Cyan'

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
        Say '            -> copy the whole new file again from the Tier 3 zip.' 'Yellow'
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
    Say 'All Tier 3 files are in place.' 'Green'
}
else {
    Say ("$problems problem(s) found in step 1. Fix these first, then run this check again.") 'Yellow'
}

# ---------------------------------------------------------------------------
# 2. Android network setting
# ---------------------------------------------------------------------------
Say ''
Say '== 2. Can the release app reach a server? (Android manifest) ==' 'Cyan'
$setupProblems = 0

$manifestPath = 'android/app/src/main/AndroidManifest.xml'
if (-not (Test-Path $manifestPath)) {
    $setupProblems++
    Say ("MISSING     " + $manifestPath) 'Red'
}
else {
    $manifest = Get-Content -Raw -Path $manifestPath
    if ($null -eq $manifest) { $manifest = '' }
    if ($manifest.Contains('android.permission.INTERNET')) {
        Say 'ok          the INTERNET permission is in AndroidManifest.xml' 'Green'
    }
    else {
        $setupProblems++
        Say 'MISSING     the INTERNET permission is not in AndroidManifest.xml' 'Red'
        Say '            -> run:  .\add_network_permission.ps1' 'Yellow'
    }
    if ($manifest.Contains('android:usesCleartextTraffic')) {
        Say 'ok          usesCleartextTraffic is set (plain http to your own Wi-Fi server)' 'Green'
    }
    else {
        $setupProblems++
        Say 'MISSING     usesCleartextTraffic is not set, so http://192.168... will be blocked' 'Red'
        Say '            -> run:  .\add_network_permission.ps1' 'Yellow'
    }
}
$problems += $setupProblems
if ($setupProblems -eq 0) {
    Say 'The Android network setting is in place.' 'Green'
}

# ---------------------------------------------------------------------------
# 3. The server
# ---------------------------------------------------------------------------
Say ''
Say '== 3. Does the server pass its tests? ==' 'Cyan'
$serverDir = Join-Path (Get-Location).Path '..\server'
if (-not (Test-Path $serverDir)) {
    $problems++
    Say 'MISSING     the server folder (..\server). Extract the Tier 3 zip in the repository folder.' 'Red'
}
elseif (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    Say 'node was not found. Install Node.js (the LTS version) from https://nodejs.org and open a new terminal.' 'Yellow'
    Say 'The server tests were skipped. The Flutter checks below still run.' 'Yellow'
}
else {
    $nodeVersion = (node --version) 2>&1 | Out-String
    $nodeVersion = $nodeVersion.Trim()
    $major = 0
    if ($nodeVersion -match '^v(\d+)') { $major = [int]$Matches[1] }
    Say ("info        node " + $nodeVersion)
    if ($major -lt 20) {
        $problems++
        Say 'OLD         the server needs Node.js 20 or newer. Install the LTS version from https://nodejs.org' 'Red'
    }
    else {
        Push-Location $serverDir
        try {
            Say 'Running npm install in the server folder (first time: about a minute) ...'
            $install = @(npm.cmd install --no-audit --no-fund 2>&1 | ForEach-Object { $_.ToString() })
            if ($LASTEXITCODE -ne 0) {
                $problems++
                Say 'npm install failed. The last lines:' 'Red'
                foreach ($l in ($install | Select-Object -Last 15)) { Say $l.Trim() 'Red' }
            }
            else {
                Say 'Running npm test ...'
                $srv = @(npm.cmd test 2>&1 | ForEach-Object { $_.ToString() })
                $srvExit = $LASTEXITCODE
                Set-Content -Path (Join-Path (Get-Location).Path '..\client\tier3_server_test.txt') -Value $srv -Encoding UTF8
                $pass = ($srv | Where-Object { $_ -match '^\W*pass\s+\d+\s*$' } | Select-Object -Last 1)
                $fail = ($srv | Where-Object { $_ -match '^\W*fail\s+\d+\s*$' } | Select-Object -Last 1)
                if ($srvExit -eq 0) {
                    $n = ''
                    if ($pass -and $pass -match '(\d+)') { $n = ' (' + $Matches[1] + ' tests)' }
                    Say ('The server tests passed' + $n + '.') 'Green'
                }
                else {
                    $problems++
                    Say 'The server tests did not all pass. The first problems:' 'Red'
                    $shown = 0
                    foreach ($line in $srv) {
                        if ($line -match 'not ok|Error|expected|actual|failureType') {
                            if ($shown -ge 20) { break }
                            Say $line.Trim() 'Red'
                            $shown++
                        }
                    }
                }
            }
        }
        finally {
            Pop-Location
        }
        if (-not (Test-Path (Join-Path $serverDir '.env'))) {
            Say 'info        no ..\server\.env yet. Create it from .env.example before "npm start" (the guide shows how).'
        }
    }
}

# ---------------------------------------------------------------------------
# 4. flutter analyze
# ---------------------------------------------------------------------------
Say ''
Say '== 4. What does the analyzer say? ==' 'Cyan'
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Say 'flutter was not found in this terminal. Open the terminal inside VS Code and run again.' 'Red'
}
else {
    Say 'Running flutter pub get ...'
    $pub = @(flutter pub get 2>&1 | ForEach-Object { $_.ToString() })
    if ($LASTEXITCODE -ne 0) {
        $problems++
        Say 'flutter pub get failed. The last lines:' 'Red'
        foreach ($l in ($pub | Select-Object -Last 25)) { Say $l.Trim() 'Red' }
    }

    Say 'Running flutter analyze (about 30 seconds) ...'
    $out = @(flutter analyze --no-pub 2>&1 | ForEach-Object { $_.ToString() })
    Set-Content -Path 'tier3_analyze.txt' -Value $out -Encoding UTF8

    $errors = @($out | Where-Object { $_ -match '^\s*error\b' })
    $warnings = @($out | Where-Object { $_ -match '^\s*warning\b' })
    $infos = @($out | Where-Object { $_ -match '^\s*info\b' })

    Say ("errors: " + $errors.Count + "    warnings: " + $warnings.Count + "    infos: " + $infos.Count)
    $shown = 0
    foreach ($e in $errors) {
        if ($shown -ge 40) { Say '... (more in tier3_analyze.txt)'; break }
        Say $e.Trim() 'Red'
        $shown++
    }
    foreach ($w in ($warnings | Select-Object -First 15)) {
        Say $w.Trim() 'Yellow'
    }
    if ($errors.Count -eq 0) {
        Say 'The analyzer found no errors.' 'Green'
    }
    else {
        $problems += $errors.Count
    }
}

# ---------------------------------------------------------------------------
# 5. flutter test
# ---------------------------------------------------------------------------
Say ''
Say '== 5. Do the Flutter tests pass? ==' 'Cyan'
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Say 'flutter was not found, so the tests were skipped.' 'Red'
}
else {
    Say 'Running all the tests (the key-derivation test needs about a minute: it runs Argon2id in Dart) ...'
    $t = @(flutter test 2>&1 | ForEach-Object { $_.ToString() })
    Set-Content -Path 'tier3_test.txt' -Value $t -Encoding UTF8

    $last = ($t | Where-Object { $_ -match 'All tests passed|Some tests failed|Error:' } | Select-Object -Last 1)
    if ($last -and $last -match 'All tests passed') {
        $counted = ($t | Where-Object { $_ -match '\+(\d+)' } | Select-Object -Last 1)
        if ($counted -and $counted -match '\+(\d+)') {
            Say ("All the tests passed (" + $Matches[1] + " tests).") 'Green'
        }
        else {
            Say 'All the tests passed.' 'Green'
        }
    }
    else {
        $problems++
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

Say ''
if ($problems -eq 0) {
    Say 'Tier 3 check: no problems found.' 'Green'
}
else {
    Say ("Tier 3 check: " + $problems + " problem(s). Send me tier3_report.txt.") 'Yellow'
}

Set-Content -Path 'tier3_report.txt' -Value $report -Encoding UTF8
Write-Host ''
Write-Host 'Saved tier3_report.txt, tier3_server_test.txt, tier3_analyze.txt and tier3_test.txt in this folder.' -ForegroundColor Cyan
Write-Host 'If something is still red, send me tier3_report.txt. Do not commit these four files.' -ForegroundColor Cyan
