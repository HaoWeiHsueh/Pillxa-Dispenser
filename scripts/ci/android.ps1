param([Parameter(Mandatory)][string]$Tag, [string]$Output, [switch]$VerifyOnly)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
. "$PSScriptRoot/sdk.ps1"
if ($IsWindows) { $env:FLUTTER_WINDOWS = 'false' }
$app = Join-Path $root 'apps/client'
$info = node "$PSScriptRoot/release.mjs" info $Tag | ConvertFrom-Json
if (!$Output) { $Output = "$root/build/client-ci/$Tag/parts/android" }
$Output = [IO.Path]::GetFullPath($Output)
$package = 'com.pillxai.pillxai_client'
$mode = 'release'
if ($info.prerelease) { $package += '.development'; $mode = 'debug' }
if ($mode -eq 'release') {
    $cert = "$env:PILLXAI_SIGNING_CERT_SHA256".Replace(':','').Trim().ToLowerInvariant()
    if ($cert -notmatch '^[a-f0-9]{64}$') { throw 'Set the SHA-256 fingerprint of the existing production signing certificate.' }
    if (!$VerifyOnly) {
        foreach ($name in 'PILLXAI_SIGNING_STORE','PILLXAI_SIGNING_STORE_PASSWORD','PILLXAI_SIGNING_KEY_ALIAS','PILLXAI_SIGNING_KEY_PASSWORD') {
            if (![Environment]::GetEnvironmentVariable($name)) { throw "Missing release signing input: $name" }
        }
        if (!(Test-Path -LiteralPath $env:PILLXAI_SIGNING_STORE -PathType Leaf)) { throw 'Production keystore file is unavailable.' }
    }
}
$sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { $env:ANDROID_SDK_ROOT }
if (!$sdk) { throw 'Set ANDROID_HOME to the Android SDK directory.' }
$tools = Join-Path $sdk 'build-tools/36.0.0'
$aapt = Join-Path $tools $(if ($IsWindows) { 'aapt.exe' } else { 'aapt' })
$signer = Join-Path $tools $(if ($IsWindows) { 'apksigner.bat' } else { 'apksigner' })
if (!$VerifyOnly) {
    Push-Location $app
    try {
        flutter pub get --enforce-lockfile
        flutter build apk "--$mode" --no-pub --split-per-abi --target-platform=android-arm,android-arm64,android-x64 "--build-name=$($info.appVersion)" "--build-number=$($info.buildNumber)"
    } finally { Pop-Location }
}
New-Item -ItemType Directory -Path $Output -Force | Out-Null
$firstSigner = $null
$firstSdk = $null
foreach ($asset in $info.assets | Where-Object platform -eq 'android') {
    $abi = $asset.abi
    $destination = Join-Path $Output $asset.filename
    if (!$VerifyOnly) { Copy-Item -LiteralPath "$app/build/app/outputs/flutter-apk/app-$abi-$mode.apk" -Destination $destination -Force }
    $archive = [IO.Compression.ZipFile]::OpenRead($destination)
    try {
        foreach ($notice in 'LICENSE','NotoSansCJKsc-LICENSE.txt') {
            if (!$archive.GetEntry("assets/licenses/$notice")) { throw "Missing $notice in $destination" }
        }
    } finally { $archive.Dispose() }
    $manifest = (& $aapt dump badging $destination) -join "`n"
    $identity = "package: name='$package' versionCode='$($info.buildNumber)' versionName='$($info.appVersion)'"
    if (!$manifest.StartsWith($identity) -or $manifest -notmatch "(?m)^native-code: '$abi'\s*$") {
        throw "Unexpected application ID, version or native ABI for $destination (expected $identity, $abi)"
    }
    $debuggable = $manifest -match '(?m)^application-debuggable'
    if ($debuggable -ne $info.prerelease) { throw "Wrong Android build type for $destination" }
    $signature = (& $signer verify --verbose --print-certs $destination) -join "`n"
    $fingerprints = [regex]::Matches($signature, '(?im)^Signer #\d+ certificate SHA-256 digest:\s*([0-9a-f]{64})\s*$')
    if ($fingerprints.Count -ne 1) { throw "Expected exactly one verified signer: $destination" }
    $actual = $fingerprints[0].Groups[1].Value.ToLowerInvariant()
    if ($mode -eq 'release' -and ($actual -ne $cert -or $signature -match '(?i)certificate DN:.*CN=Android Debug')) { throw "Production signing identity mismatch: $destination" }
    if ($manifest -notmatch "(?m)^sdkVersion:'(\d+)'") { throw "APK has no minimum SDK: $destination" }
    $minimumSdk = [int]$Matches[1]
    if ($firstSigner -and ($firstSigner -ne $actual -or $firstSdk -ne $minimumSdk)) { throw "Inconsistent signer or minimum SDK across APKs: $destination" }
    $firstSigner = $actual
    $firstSdk = $minimumSdk
    Write-Output "$($asset.filename)  $package  $abi  versionCode=$($info.buildNumber)  signer=$actual"
}
node "$PSScriptRoot/release.mjs" part $Tag android $Output $firstSigner $firstSdk
