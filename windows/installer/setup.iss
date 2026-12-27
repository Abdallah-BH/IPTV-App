; Built by .github/workflows/windows.yml with /DAppVersion=x.y.z
#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif

[Setup]
; Never change AppId: it is how a new version finds the installed one.
AppId={{6B0E6C0B-8C6D-4C1F-9E57-2D0F6B7C41A9}
AppName=IPTV App
AppVersion={#AppVersion}
AppPublisher=IPTV App
DefaultDirName={autopf}\IPTV App
DisableProgramGroupPage=yes
; For this user only, so neither installing nor updating needs an admin. The
; folder is not offered as a choice: Program Files would fail without one.
DisableDirPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=force
RestartApplications=no
UninstallDisplayIcon={app}\iptv_app.exe
SetupIconFile=..\runner\resources\app_icon.ico
OutputDir=..\..\build\installer
OutputBaseFilename=IPTV-App-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Tasks]
Name: desktopicon; Description: "Create a desktop shortcut"

[InstallDelete]
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{autoprograms}\IPTV App"; Filename: "{app}\iptv_app.exe"
Name: "{autodesktop}\IPTV App"; Filename: "{app}\iptv_app.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\iptv_app.exe"; Description: "Open IPTV App"; Flags: nowait postinstall skipifsilent
; An update from inside the app runs silently: open the new version again.
Filename: "{app}\iptv_app.exe"; Flags: nowait skipifnotsilent
