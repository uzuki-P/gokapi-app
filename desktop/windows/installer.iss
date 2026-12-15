#ifndef AppVersion
  #define AppVersion "0.3.0"
#endif

[Setup]
AppId={{8E2D73F5-9B44-4A6D-9D39-01C78F4F5C11}
AppName=Files - Gokapi Desktop
AppVersion={#AppVersion}
AppPublisher=uzuki-P
DefaultDirName={localappdata}\Programs\Files - Gokapi
DefaultGroupName=Files - Gokapi
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir=..\build\windows-installer
OutputBaseFilename=gokapi-desktop-setup-{#AppVersion}
SetupIconFile=..\assets\gokapi-desktop.ico
UninstallDisplayIcon={app}\gokapi-desktop.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
RestartApplications=yes

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional shortcuts:"; Flags: unchecked

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Files - Gokapi"; Filename: "{app}\gokapi-desktop.exe"
Name: "{autodesktop}\Files - Gokapi"; Filename: "{app}\gokapi-desktop.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\gokapi-desktop.exe"; Description: "Launch Files - Gokapi"; Flags: nowait postinstall skipifsilent
