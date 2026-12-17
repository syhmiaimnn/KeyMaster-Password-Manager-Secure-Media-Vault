# KeyMaster - Tier 3: allow the app to reach your sync server
#
# What it does: changes android/app/src/main/AndroidManifest.xml in two ways.
#   1. adds the INTERNET permission (a new Flutter app only has it in debug
#      builds, so a release build could not reach any server);
#   2. adds android:usesCleartextTraffic="true" to <application>, so the app
#      may talk plain http:// to a server on your own Wi-Fi. The app itself
#      refuses plain http to any address that is not on a private network.
# If both are already there, it does nothing. Before it changes anything it
# saves a copy of the file as AndroidManifest.xml.bak-tier3.
#
# How to run it (Terminal in VS Code, inside the client folder):
#   Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
#   .\add_network_permission.ps1

$relative = 'android/app/src/main/AndroidManifest.xml'

if (-not (Test-Path 'pubspec.yaml')) {
    Write-Host 'Run this inside the client folder (the one that contains pubspec.yaml).' -ForegroundColor Red
    exit 1
}
if (-not (Test-Path $relative)) {
    Write-Host ("Cannot find " + $relative) -ForegroundColor Red
    exit 1
}

$full = (Resolve-Path $relative).Path
$text = [System.IO.File]::ReadAllText($full)

$hasInternet = $text.Contains('android.permission.INTERNET')
$hasCleartext = $text.Contains('android:usesCleartextTraffic')

if ($hasInternet -and $hasCleartext) {
    Write-Host 'The INTERNET permission and usesCleartextTraffic are already in AndroidManifest.xml. Nothing to do.' -ForegroundColor Green
    exit 0
}

# Keep the file's own line endings (Windows files use CR+LF).
$nl = "`n"
if ($text.Contains("`r`n")) { $nl = "`r`n" }

$match = [regex]::Match($text, '(?m)^([ \t]*)<application\b')
if (-not $match.Success) {
    Write-Host 'Could not find the <application> line in AndroidManifest.xml.' -ForegroundColor Red
    Write-Host 'Add these by hand:' -ForegroundColor Yellow
    Write-Host '  1. above <application>:   <uses-permission android:name="android.permission.INTERNET" />'
    Write-Host '  2. inside the <application ...> tag:   android:usesCleartextTraffic="true"'
    exit 1
}

$new = $text

# 2 first (it is later in the file, so the position of 1 stays valid).
if (-not $hasCleartext) {
    $appTag = [regex]::Match($new, '<application\b')
    $new = $new.Insert($appTag.Index + $appTag.Length, $nl + $match.Groups[1].Value + '    android:usesCleartextTraffic="true"')
}

# 1: the permission goes inside <manifest>, just before <application>.
if (-not $hasInternet) {
    $indent = $match.Groups[1].Value
    $add = $indent + '<uses-permission android:name="android.permission.INTERNET" />' + $nl
    $again = [regex]::Match($new, '(?m)^([ \t]*)<application\b')
    $new = $new.Insert($again.Index, $add)
}

$backup = $full + '.bak-tier3'
if (-not (Test-Path $backup)) { Copy-Item -Path $full -Destination $backup }

# UTF-8 without a byte order mark, the way Android Studio saves it.
[System.IO.File]::WriteAllText($full, $new, (New-Object System.Text.UTF8Encoding($false)))

if (-not $hasInternet) { Write-Host 'Added the INTERNET permission to AndroidManifest.xml.' -ForegroundColor Green }
if (-not $hasCleartext) { Write-Host 'Added android:usesCleartextTraffic="true" to <application>.' -ForegroundColor Green }
Write-Host ('A copy of the old file is saved as ' + $relative + '.bak-tier3') -ForegroundColor Cyan
Write-Host 'Stop "flutter run" and start it again, so the change is built into the app.' -ForegroundColor Cyan
