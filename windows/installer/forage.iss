; Build with windows\installer\build-setup.ps1.

#ifndef MyAppVersion
  #define MyAppVersion "1.1.0"
#endif
#ifndef MyFileVersion
  #define MyFileVersion "1.1.0.0"
#endif

#define MyAppName "FORAGE ZOUHOUR"
#define MyAppPublisher "FORAGE ZOUHOUR"
#define MyAppExeName "forage.exe"
#define MyAppSource "..\..\build\windows\x64\runner\Release"

[Setup]
AppId={{A4BCF994-8B8E-4D44-8D78-EAFA2BD42D56}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
VersionInfoVersion={#MyFileVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={localappdata}\Programs\FORAGE ZOUHOUR
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
OutputDir=..\..\build\installer
OutputBaseFilename=Forage-Zouhour-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
DisableWelcomePage=no
WizardImageFile=forage-wizard.png
WizardSmallImageFile=..\..\assets\app_logo.png
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
UninstallDisplayName={#MyAppName}
SetupIconFile=..\runner\resources\app_icon.ico
RestartApplications=no

[Languages]
Name: "french"; MessagesFile: "compiler:Languages\French.isl"

[Messages]
french.WelcomeLabel1=Bienvenue dans l’assistant d’installation de FORAGE ZOUHOUR
french.WelcomeLabel2=Cet assistant installe FORAGE ZOUHOUR sur votre ordinateur.%n%nCliquez sur Suivant pour choisir vos options d’installation.

[Tasks]
Name: "desktopicon"; Description: "Créer un raccourci sur le Bureau"; GroupDescription: "Raccourcis :"; Flags: unchecked

[Files]
Source: "{#MyAppSource}\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#MyAppSource}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#MyAppSource}\data\*"; DestDir: "{app}\data"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; Description: "Lancer {#MyAppName}"; Flags: nowait postinstall skipifsilent
Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{code:UpdateWorkingDirectory}"; Flags: nowait skipifnotsilent; Check: IsForageUpdate

[Code]
function OpenProcess(DesiredAccess: Cardinal; InheritHandle: Boolean; ProcessId: Cardinal): THandle;
  external 'OpenProcess@kernel32.dll stdcall';
function WaitForSingleObject(Handle: THandle; Milliseconds: Cardinal): Cardinal;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function CloseHandle(Handle: THandle): Boolean;
  external 'CloseHandle@kernel32.dll stdcall';

function IsForageUpdate: Boolean;
begin
  Result := WizardSilent and (ExpandConstant('{param:FORAGEPID|}') <> '');
end;

function UpdateWorkingDirectory(Param: String): String;
begin
  Result := ExpandConstant('{param:FORAGECWD|}');
  if not DirExists(Result) then
    Result := ExpandConstant('{app}');
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  ProcessId: Integer;
  AppHandle: THandle;
  InstalledExe: String;
begin
  Result := '';
  if not IsForageUpdate then Exit;

  InstalledExe := ExpandConstant('{app}\{#MyAppExeName}');
  ProcessId := StrToIntDef(ExpandConstant('{param:FORAGEPID|}'), 0);
  if (ProcessId <= 0) or not FileExists(InstalledExe) or
    (CompareText(ExpandConstant('{param:FORAGEEXE|}'), InstalledExe) <> 0) then
  begin
    Result := 'L’installation de FORAGE ZOUHOUR est introuvable. Ouvrez l’assistant d’installation.';
    Exit;
  end;

  // Wait only for the process that requested this update. It may already have exited.
  AppHandle := OpenProcess($00100000, False, ProcessId);
  if AppHandle <> 0 then
  begin
    if WaitForSingleObject(AppHandle, 15000) <> 0 then
      Result := 'Fermez FORAGE ZOUHOUR et réessayez la mise à jour.';
    CloseHandle(AppHandle);
  end;
end;
