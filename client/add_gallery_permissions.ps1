# KeyMaster - Phase 8: add the gallery permissions
#
# What it does: adds the permissions that the Photo Finder (ID Guard) needs to
# android/app/src/main/AndroidManifest.xml:
#   * read the photos (one permission for each Android version), and
#   * delete the originals after you confirm (Android 9 and older only; newer
#     Android versions ask you in their own dialog instead).
# Permissions that are already there are left alone. Before it changes
# anything it saves a copy of the file as AndroidManifest.xml.bak-phase8.
#
# How to run it (Terminal in VS Code, inside the client folder):
#   powershell -ExecutionPolicy Bypass -File .\add_gallery_permissions.ps1

$relative = 'android/app/src/main/AndroidManifest.xml'

if (-not (Test-Path 'pubspec.yaml')) {
    Write-Host 'Run this inside the client folder (the one that contains pubspec.yaml).' -ForegroundColor Red
    exit 1
}
if (-not (Test-Path $relative)) {
    Write-Host ("Cannot find " + $relative) -ForegroundColor Red
    exit 1
}

# name, then the full line to add
$wanted = @(
    @{ Name = 'android.permission.READ_EXTERNAL_STORAGE';
       Line = '<uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32" />' },
    @{ Name = 'android.permission.WRITE_EXTERNAL_STORAGE';
       Line = '<uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="28" />' },
    @{ Name = 'android.permission.READ_MEDIA_IMAGES';
       Line = '<uses-permission android:name="android.permission.READ_MEDIA_IMAGES" />' },
    @{ Name = 'android.permission.READ_MEDIA_VIDEO';
       Line = '<uses-permission android:name="android.permission.READ_MEDIA_VIDEO" />' },
    @{ Name = 'android.permission.READ_MEDIA_VISUAL_USER_SELECTED';
       Line = '<uses-permission android:name="android.permission.READ_MEDIA_VISUAL_USER_SELECTED" />' }
)

$full = (Resolve-Path $relative).Path
$text = [System.IO.File]::ReadAllText($full)

$missing = @()
foreach ($w in $wanted) {
    if (-not $text.Contains($w.Name)) { $missing += $w }
}

if ($missing.Count -eq 0) {
    Write-Host 'All the gallery permissions are already in AndroidManifest.xml. Nothing to do.' -ForegroundColor Green
    exit 0
}

# Keep the file's own line endings (Windows files use CR+LF).
$nl = "`n"
if ($text.Contains("`r`n")) { $nl = "`r`n" }

# The permissions go inside <manifest>, just before <application>.
$match = [regex]::Match($text, '(?m)^([ \t]*)<application\b')
if (-not $match.Success) {
    Write-Host 'Could not find the <application> line in AndroidManifest.xml.' -ForegroundColor Red
    Write-Host 'Add these lines by hand, inside <manifest> and above <application>:' -ForegroundColor Yellow
    foreach ($w in $missing) { Write-Host ('    ' + $w.Line) }
    exit 1
}

$indent = $match.Groups[1].Value
$add = ''
foreach ($w in $missing) { $add += $indent + $w.Line + $nl }

$backup = $full + '.bak-phase8'
if (-not (Test-Path $backup)) { Copy-Item -Path $full -Destination $backup }

$new = $text.Insert($match.Index, $add)
# UTF-8 without a byte order mark, the way Android Studio saves it.
[System.IO.File]::WriteAllText($full, $new, (New-Object System.Text.UTF8Encoding($false)))

Write-Host ('Added ' + $missing.Count + ' permission line(s) to AndroidManifest.xml:') -ForegroundColor Green
foreach ($w in $missing) { Write-Host ('  ' + $w.Name) }
Write-Host ('A copy of the old file is saved as ' + $relative + '.bak-phase8') -ForegroundColor Cyan
Write-Host 'Stop "flutter run" and start it again, so the new permissions are built into the app.' -ForegroundColor Cyan
