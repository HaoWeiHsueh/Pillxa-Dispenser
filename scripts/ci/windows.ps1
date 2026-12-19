param([Parameter(Mandatory)][string]$Tag, [string]$Output)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
. "$PSScriptRoot/sdk.ps1"
$app = Join-Path $root 'apps/client'
$info = node "$PSScriptRoot/release.mjs" info $Tag | ConvertFrom-Json
if (!$Output) { $Output = "$root/build/client-ci/$Tag/parts/windows" }
$Output = [IO.Path]::GetFullPath($Output)
$bundle = "$root/build/client-ci/$Tag/bundle"
if (Test-Path -LiteralPath $bundle) { throw "Use a clean staging directory for packaging: $bundle" }
Push-Location $app
try {
    flutter pub get --enforce-lockfile
    flutter build windows --release --no-pub "--build-name=$($info.appVersion)" --build-number=0
} finally { Pop-Location }
$runner = "$app/build/windows/x64/runner/Release"
foreach ($name in 'pillxai_client.exe','flutter_windows.dll','sqlite3.dll','data/app.so','data/flutter_assets','data/icudtl.dat') {
    if (!(Test-Path -LiteralPath "$runner/$name")) { throw "Missing Windows x64 runtime file: $name" }
}
New-Item -ItemType Directory -Path $bundle,$Output -Force | Out-Null
Get-ChildItem -LiteralPath $runner -Force | Copy-Item -Destination $bundle -Recurse
Copy-Item -LiteralPath "$root/LICENSE" -Destination $bundle
Copy-Item -LiteralPath "$app/assets/fonts/LICENSE.txt" -Destination "$bundle/NotoSansCJKsc-LICENSE.txt"
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$vs) { throw 'Visual Studio x64 C++ build tools are required.' }
$redist = Get-ChildItem "$vs/VC/Redist/MSVC/*/x64/Microsoft.VC*.CRT" -Directory | Where-Object { $_.Parent.Parent.Name -match '^\d+(\.\d+)+$' } | Sort-Object { [version]$_.Parent.Parent.Name } -Descending | Select-Object -First 1
if (!$redist) { throw 'Visual C++ x64 redistributable DLLs were not found.' }
Get-ChildItem -LiteralPath $redist.FullName -Filter '*.dll' | Copy-Item -Destination $bundle -Force
$product = if ($info.prerelease) { 'Pillxa-Candidate' } else { 'Pillxa' }
$installId = if ($info.prerelease) { 'Pillxa.Client.Windows.x64.Candidate' } else { 'Pillxa.Client.Windows.x64' }
$launcher = Get-Content -LiteralPath "$app/windows/packaging/Pillxa.cmd.in" -Raw
[IO.File]::WriteAllText("$bundle/Pillxa.cmd", $launcher.Replace('@PRODUCT_FOLDER@',$product))
$zip = ($info.assets | Where-Object format -eq 'portable').filename
# .NET's ZIP writer includes all files, including nested and hidden assets.
[IO.Compression.ZipFile]::CreateFromDirectory($bundle, (Join-Path $Output $zip))
$compiler = $env:PILLXA_ISCC
if (!$compiler) { $compiler = Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6/ISCC.exe' }
if (!(Test-Path -LiteralPath $compiler)) { throw 'Set PILLXA_ISCC to the Inno Setup 6 compiler.' }
$setup = ($info.assets | Where-Object format -eq 'setup').filename
$name = [IO.Path]::GetFileNameWithoutExtension($setup)
& $compiler "/DInstallId=$installId" "/DDisplayName=$product" "/DProductFolder=$product" "/DAssetVersion=$($info.version)" "/DNumericVersion=$($info.appVersion).0" "/DBundle=$bundle" "/DAppIcon=$app/windows/runner/resources/app_icon.ico" "/DOutputDirPath=$Output" "/DOutputName=$name" "$app/windows/packaging/pillxa.iss"
node "$PSScriptRoot/release.mjs" part $Tag windows $Output
