; Установщик Pereкид (Inno Setup 6). Запускается после flutter build windows.
[Setup]
AppId={{8C1F4E5B-6B0E-4C55-9E2F-5B7D0A3E9C41}
AppName=Pereкид
AppVersion=1.0.0
AppPublisher=Pereкид
DefaultDirName={autopf}\Perekid
DefaultGroupName=Pereкид
DisableProgramGroupPage=yes
OutputDir=..\dist
OutputBaseFilename=Perekid-Setup
SetupIconFile=..\platform_overlay\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\perekid.exe
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
PrivilegesRequired=admin

[Languages]
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"

[Tasks]
Name: "desktopicon"; Description: "Значок на рабочем столе"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{group}\Pereкид"; Filename: "{app}\perekid.exe"
Name: "{autodesktop}\Pereкид"; Filename: "{app}\perekid.exe"; Tasks: desktopicon

[Run]
; Разрешаем входящие подключения только из своей локальной сети.
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""Perekid"" dir=in action=allow program=""{app}\perekid.exe"" enable=yes profile=any remoteip=localsubnet"; Flags: runhidden
Filename: "{app}\perekid.exe"; Description: "Запустить Pereкид"; Flags: nowait postinstall skipifsilent runasoriginaluser

[UninstallRun]
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""Perekid"""; Flags: runhidden; RunOnceId: "FirewallRule"
