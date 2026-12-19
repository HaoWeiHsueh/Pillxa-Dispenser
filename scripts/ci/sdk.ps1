# Shared process-local SDK setup. Hosted runners receive their SDK and caches from Actions.
$root = (Resolve-Path "$PSScriptRoot/../..").Path
if ($env:GITHUB_ACTIONS -ne 'true') {
    $env:PUB_CACHE = Join-Path $root '.tools/pub-cache'
    $env:GRADLE_USER_HOME = Join-Path $root '.tools/gradle'
    $env:ANDROID_USER_HOME = Join-Path $root '.tools/android-user'
    $env:TEMP = Join-Path $root '.tools/flutter-temp'
    $env:TMP = $env:TEMP
    $env:TMPDIR = $env:TEMP
    New-Item -ItemType Directory -Path $env:TEMP -Force | Out-Null
    $env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
    $env:DART_SUPPRESS_ANALYTICS = 'true'
    $bin = if ($IsWindows) { 'flutter.bat' } else { 'flutter' }
    $sdk = $env:PILLXAI_FLUTTER_SDK
    if (!$sdk -and (Test-Path -LiteralPath "$root/.tools/flutter/bin/$bin")) { $sdk = "$root/.tools/flutter" }
    if ($sdk) {
        $env:FLUTTER_ROOT = (Resolve-Path -LiteralPath $sdk).Path
        $env:PATH = "$env:FLUTTER_ROOT/bin" + [IO.Path]::PathSeparator + $env:PATH
    }
    if (!$env:ANDROID_HOME) {
        if ($env:ANDROID_SDK_ROOT) { $env:ANDROID_HOME = $env:ANDROID_SDK_ROOT }
        elseif (Test-Path -LiteralPath "$root/.tools/android-sdk") { $env:ANDROID_HOME = "$root/.tools/android-sdk" }
    }
    if ($IsWindows -and !$env:JAVA_HOME -and (Test-Path -LiteralPath "$env:ProgramFiles/Android/Android Studio/jbr")) {
        $env:JAVA_HOME = "$env:ProgramFiles/Android/Android Studio/jbr"
    }
}
