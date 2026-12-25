; SpaceSyntaxApp Windows x64 Per-User Installer (Inno Setup 6/7)
; Built via: pwsh -File tools\build-windows-installer.ps1
;
; Required /D defines passed by build-windows-installer.ps1:
;   MyAppVersion  (e.g. 1.1.0)
;   MyAppBuild    (e.g. 48)
;   SourceDir     (path to app\build\windows\x64\runner\Release)
;   CrtDir        (path to x64\Microsoft.VC143.CRT redistributable DLLs)
;   IconFile      (path to app\windows\runner\resources\app_icon.ico)
;   OutputDir     (output directory for SpaceSyntaxApp-Setup-*.exe)

#ifndef MyAppVersion
  #define MyAppVersion "1.1.0"
#endif
#ifndef MyAppBuild
  #define MyAppBuild "48"
#endif
#define MyAppName "SpaceSyntaxApp"
#define MyAppPublisher "Consilio Operazioni Inc."
#define MyAppExeName "SpaceSyntaxApp.exe"

[Setup]
AppId={{7E8B6C41-4A92-4E3F-B1C0-2D9E7A8F4B12}
AppName={#MyAppName}
AppVersion={#MyAppVersion} (Build {#MyAppBuild})
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={localappdata}\Programs\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
; Per-user install: colleagues never need IT Administrator privileges
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename=SpaceSyntaxApp-Setup-{#MyAppVersion}-{#MyAppBuild}-x64
SetupIconFile={#IconFile}
UninstallDisplayIcon={app}\{#MyAppExeName}
UninstallDisplayName={#MyAppName} {#MyAppVersion}
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a &desktop shortcut"; GroupDescription: "Additional shortcuts:"

[Files]
; Full Flutter Windows release bundle (SpaceSyntaxApp.exe, ss_ffi.dll, plugins, data\)
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; App-local Microsoft Visual C++ x64 CRT DLLs so fresh PCs need no VC++ Redistributable install
#ifdef CrtDir
Source: "{#CrtDir}\vcruntime140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#CrtDir}\vcruntime140_1.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#CrtDir}\msvcp140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#CrtDir}\msvcp140_1.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#CrtDir}\msvcp140_2.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#CrtDir}\concrt140.dll"; DestDir: "{app}"; Flags: ignoreversion
#endif

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "Launch {#MyAppName}"; Flags: nowait postinstall skipifsilent