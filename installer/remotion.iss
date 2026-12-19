; Inno Setup script for REMOTION Server
; Build: ISCC.exe remotion.iss   (output -> E:\Projects\Remotion\dist\REMOTION-Server-Setup-1.0.0.exe)

#define MyAppName "REMOTION Server"
#define MyAppVersion "1.0.0"
#define MyAppPublisher "REMOTION"
#define MyAppExeName "REMOTION-Server.exe"
#define SourceExe "E:\Projects\Remotion\server\dist\REMOTION-Server.exe"
#define IconFile "E:\Projects\Remotion\server\assets\remotion.ico"

[Setup]
AppId={{B7E2B5F0-3A64-4C1E-9E0B-6D1B2F7C4A11}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={localappdata}\Programs\REMOTION
DefaultGroupName=REMOTION
DisableProgramGroupPage=yes
PrivilegesRequired=admin
OutputDir=E:\Projects\Remotion\dist
OutputBaseFilename=REMOTION-Server-Setup-1.0.0
SetupIconFile={#IconFile}
UninstallDisplayIcon={app}\{#MyAppExeName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
VersionInfoVersion=1.0.0.0
VersionInfoProductName=REMOTION Server
VersionInfoDescription=REMOTION Server - управление ПК с телефона (Android/iOS)
UninstallDisplayName=REMOTION Server

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "autostart"; Description: "Запускать REMOTION при входе в Windows (в трее)"; GroupDescription: "Дополнительно:"; Flags: unchecked

[Files]
Source: "{#SourceExe}"; DestDir: "{app}"; Flags: ignoreversion
Source: "E:\Projects\Remotion\README.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "E:\Projects\Remotion\server\assets\PawnIO_setup.exe"; DestDir: "{tmp}"; Flags: deleteafterinstall
Source: "E:\Projects\Remotion\installer\autostart_task.ps1"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\REMOTION Server"; Filename: "{app}\{#MyAppExeName}"; Comment: "Сервер REMOTION — управление ПК с телефона"
Name: "{autoprograms}\Удалить REMOTION Server"; Filename: "{uninstallexe}"
Name: "{autodesktop}\REMOTION Server"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "REMOTION Server"; Flags: deletevalue

[Run]
Filename: "{tmp}\PawnIO_setup.exe"; Parameters: "-install -silent"; StatusMsg: "Установка драйвера датчиков PawnIO…"; Flags: runhidden waituntilterminated; Check: not PawnIOInstalled
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\autostart_task.ps1"" install ""{app}\{#MyAppExeName}"""; Flags: runhidden waituntilterminated; Tasks: autostart
Filename: "{app}\{#MyAppExeName}"; Parameters: "--tray"; Description: "Запустить REMOTION Server сейчас (окно + значок в трее)"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "taskkill.exe"; Parameters: "/IM {#MyAppExeName} /F"; Flags: runhidden; RunOnceId: "KillRemotionServer"
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\autostart_task.ps1"" uninstall"; Flags: runhidden waituntilterminated; RunOnceId: "RemoveRemotionTask"

[Code]
function PawnIOInstalled(): Boolean;
begin
  Result := FileExists(ExpandConstant('{sd}\Program Files\PawnIO\uninstall.exe')) or
            FileExists(ExpandConstant('{sd}\Program Files (x86)\PawnIO\uninstall.exe'));
end;