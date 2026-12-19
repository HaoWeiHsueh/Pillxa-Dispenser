[Setup]
AppId={#InstallId}
AppName={#DisplayName}
AppVersion={#AssetVersion}
VersionInfoVersion={#NumericVersion}
AppPublisher=Pillxai Project Team
DefaultDirName={localappdata}\Programs\{#ProductFolder}
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
DisableProgramGroupPage=yes
SetupIconFile={#AppIcon}
UninstallDisplayIcon={app}\pillxai_client.exe
OutputDir={#OutputDirPath}
OutputBaseFilename={#OutputName}
Compression=lzma2
SolidCompression=yes
CloseApplications=no
RestartApplications=no

[Files]
Source: "{#Bundle}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\{#DisplayName}"; Filename: "{app}\Pillxa.cmd"; WorkingDir: "{app}"; IconFilename: "{app}\pillxai_client.exe"; Flags: runminimized
