param([Parameter(Mandatory)][string]$Tag)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    throw 'Run the installation and upgrade smoke test on a disposable GitHub-hosted Windows runner.'
}
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$info = node "$PSScriptRoot/release.mjs" info $Tag | ConvertFrom-Json
$stage = "$root/build/client-ci/$Tag"
$work = Join-Path $env:RUNNER_TEMP 'pillxa-install-check'
New-Item -ItemType Directory -Path $work | Out-Null
$zip = ($info.assets | Where-Object format -eq 'portable').filename
$setup = ($info.assets | Where-Object format -eq 'setup').filename
Expand-Archive -LiteralPath "$stage/parts/windows/$zip" -DestinationPath "$work/portable"
$workingDir = "$work/terminal-data"
New-Item -ItemType Directory -Path $workingDir | Out-Null
function Test-Launch([string]$Directory) {
    $process = Start-Process -FilePath "$Directory/pillxai_client.exe" -WorkingDirectory $workingDir -PassThru -WindowStyle Hidden
    try {
        if (!$process.WaitForInputIdle(20000) -or $process.HasExited) { throw "Pillxa failed to start from $Directory" }
    } finally { if (!$process.HasExited) { Stop-Process -Id $process.Id } }
}
function Install([string]$Installer) {
    $p = Start-Process -FilePath $Installer -ArgumentList @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART',"/DIR=`"$work/installed`"") -PassThru -Wait -WindowStyle Hidden
    if ($p.ExitCode) { throw "Inno Setup failed ($($p.ExitCode)): $Installer" }
}
Test-Launch "$work/portable"
$product = if ($info.prerelease) { 'Pillxa-Candidate' } else { 'Pillxa' }
$id = if ($info.prerelease) { 'Pillxa.Client.Windows.x64.Candidate' } else { 'Pillxa.Client.Windows.x64' }
# Same app files under a prior installer version exercise Inno's existing-install path.
& $env:PILLXA_ISCC "/DInstallId=$id" "/DDisplayName=$product" "/DProductFolder=$product" '/DAssetVersion=0.0.0' '/DNumericVersion=0.0.0.0' "/DBundle=$stage/bundle" "/DAppIcon=$root/apps/client/windows/runner/resources/app_icon.ico" "/DOutputDirPath=$work" '/DOutputName=previous' "$root/apps/client/windows/packaging/pillxa.iss"
Install "$work/previous.exe"
$uninstall = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\${id}_is1"
if ((Get-ItemPropertyValue $uninstall DisplayVersion) -ne '0.0.0') { throw 'Prior installation missing' }
Set-Content -LiteralPath "$workingDir/upgrade-marker" -Value 'retained'
Install "$stage/parts/windows/$setup"
if ((Get-ItemPropertyValue $uninstall DisplayVersion) -ne $info.version) { throw 'Installer did not upgrade the existing AppId' }
foreach ($file in Get-ChildItem -LiteralPath "$work/portable" -Recurse -File) {
    $relative = [IO.Path]::GetRelativePath("$work/portable", $file.FullName)
    if ((Get-FileHash -LiteralPath $file.FullName).Hash -ne (Get-FileHash -LiteralPath "$work/installed/$relative").Hash) { throw "Installed file differs: $relative" }
}
if ((Get-Content -LiteralPath "$workingDir/upgrade-marker") -ne 'retained') { throw 'Upgrade lost the workspace' }
Test-Launch "$work/installed"
