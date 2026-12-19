param([Parameter(Mandatory)][ValidateSet('app','packages','android','windows')][string]$Target)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
. "$PSScriptRoot/sdk.ps1"
if ($IsWindows -and $Target -ne 'windows') { $env:FLUTTER_WINDOWS = 'false' }
$app = Join-Path $root 'apps/client'

function Check-Package([string]$Directory, [switch]$Flutter, [switch]$Coverage, [switch]$Generated) {
    Push-Location $Directory
    try {
        if ($Flutter) { flutter pub get --enforce-lockfile } else { dart pub get --enforce-lockfile }
        $dirs = @(@('lib', 'test', 'tool', 'bin', 'integration_test', 'platform_test') | Where-Object {
            (Test-Path -LiteralPath $_) -and !($Generated -and $_ -eq 'lib')
        })
        if ($dirs) { dart format --output=none --set-exit-if-changed @dirs }
        node "$PSScriptRoot/analyze.mjs"
        if ($Coverage) {
            flutter test --no-pub --coverage --reporter expanded
            node "$PSScriptRoot/coverage.mjs"
        } elseif (Test-Path -LiteralPath 'test') {
            if ($Flutter) { flutter test --no-pub --reporter expanded } else { dart test --reporter expanded }
        }
        if ($Generated) { dart run tool/check_update_contract.dart }
    } finally { Pop-Location }
}

switch ($Target) {
    'app' { Check-Package $app -Flutter -Coverage }
    'packages' {
        foreach ($dir in Get-ChildItem -LiteralPath "$root/packages" -Directory) {
            if (!(Test-Path -LiteralPath "$($dir.FullName)/pubspec.yaml")) { continue }
            Check-Package $dir.FullName -Generated:($dir.Name -eq 'api_client') -Flutter:(
                (Get-Content -LiteralPath "$($dir.FullName)/pubspec.yaml" -Raw) -match '(?m)^\s+sdk:\s*flutter\s*$'
            )
        }
    }
    'windows' {
        Push-Location $app
        try {
            flutter pub get --enforce-lockfile
            flutter build windows --debug --no-pub
            flutter test --no-pub platform_test/windows_terminal_test.dart --reporter expanded
        } finally { Pop-Location }
        # Exercise the real Windows SQLite DLL in a disposable directory.
        Push-Location "$root/packages/device_runtime"
        try { dart pub get --enforce-lockfile; dart test --reporter expanded } finally { Pop-Location }
    }
    'android' {
        Push-Location $app
        try {
            flutter pub get --enforce-lockfile
            # Flutter installs its pinned wrapper into a clean Android checkout.
            flutter build apk --debug --no-pub
            Push-Location android
            try {
                if ($IsWindows) { .\gradlew.bat :app:testDebugUnitTest } else { ./gradlew :app:testDebugUnitTest }
            } finally { Pop-Location }
        } finally { Pop-Location }
    }
}
