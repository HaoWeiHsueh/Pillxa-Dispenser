param(
    [ValidateSet('stable', 'test')][string]$Channel = 'test',
    [switch]$Build,
    [switch]$BuildOnly
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$release = Join-Path $root 'release'
$versions = Get-Content -LiteralPath (Join-Path $release 'versions.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$version = $versions.windows.$Channel
$folder = if ($Channel -eq 'stable') { '稳定版' } else { '测试版' }
$current = Join-Path $release "$folder/Windows-$version"
$program = Join-Path $current 'pillxai_client.exe'
$workingDirectory = Join-Path $release '数据/Windows'
if (Get-Process pillxai_client -ErrorAction SilentlyContinue) {
    throw '请先关闭 Pillxai，再更新或切换版本。'
}
if ($Build -or $BuildOnly -or !(Test-Path -LiteralPath $program)) {
    if ($Channel -eq 'stable') { throw '稳定版使用已归档程序；源码构建请使用 -Channel test。' }
    if ($version -notmatch '^(.+)\+([0-9]+)$') { throw '版本格式应为版本名+构建号。' }
    & (Join-Path $PSScriptRoot 'flutter.cmd') build windows --release --no-pub "--build-name=$($Matches[1])" "--build-number=$($Matches[2])"
    if ($LASTEXITCODE) { throw 'Windows build failed.' }
    $source = Join-Path $root 'apps/client/build/windows/x64/runner/Release'
    New-Item -ItemType Directory -Path $current -Force | Out-Null
    Get-ChildItem -LiteralPath $source -File | Copy-Item -Destination $current -Force
    Copy-Item -LiteralPath (Join-Path $source 'data') -Destination $current -Recurse -Force
    Copy-Item -LiteralPath (Join-Path $root 'LICENSE') -Destination $current -Force
}
if ($BuildOnly) { return }
New-Item -ItemType Directory -Path $workingDirectory -Force | Out-Null
Start-Process -FilePath $program -WorkingDirectory $workingDirectory
