$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$id = 'com.pillxai.pillxai_client.development'
if ((adb shell getprop ro.kernel.qemu).Trim() -ne '1') { throw 'A disposable Android emulator is required.' }
if ((adb shell pm list packages $id) -contains "package:$id") { throw "Development package already installed on this emulator." }
function Start-Client {
    $result = adb shell am start -W -n "$id/com.pillxai.pillxai_client.MainActivity"
    if (($result -join "`n") -notmatch '(?m)^Status: ok\s*$') { throw "Activity failed to start: $result" }
    if (!(adb shell pidof $id)) { throw 'Client process exited during launch.' }
}
function Get-InstalledBuild {
    $details = (adb shell dumpsys package $id) -join "`n"
    if ($details -notmatch '\bversionCode=(\d+)\b') { throw "Missing installed versionCode for $id" }
    return [int]$Matches[1]
}
Push-Location "$PSScriptRoot/../../apps/client"
try {
    $apk = 'build/app/outputs/flutter-apk/app-debug.apk'
    adb install $apk
    Start-Client
    $first = Get-InstalledBuild
    adb shell run-as $id mkdir -p files
    adb shell run-as $id touch files/pillxa-ci-upgrade
    $next = $first + 1
    flutter build apk --debug --no-pub --target-platform=android-x64 "--build-number=$next"
    adb install -r $apk
    if ((Get-InstalledBuild) -ne $next) { throw 'Android package upgrade did not take effect.' }
    adb shell run-as $id test -f files/pillxa-ci-upgrade
    Start-Client
    Write-Output "$id upgraded from $first to $next, retained private app data and launched."
} finally { Pop-Location }
