; Instalador de myMarstek para Windows (Inno Setup 6).
; Compilar desde la carpeta del proyecto:
;   ISCC.exe /DAppVersion=1.2 installer\myMarstek.iss
; Resultado: bin\myMarstek-<versión>-setup.exe

#ifndef AppVersion
  #define AppVersion "1.2"
#endif

[Setup]
AppId={{168946E6-CEF2-49D9-A228-2A28C57B45E0}
AppName=myMarstek
AppVersion={#AppVersion}
AppVerName=myMarstek {#AppVersion}
AppPublisher=Utodev
AppPublisherURL=https://github.com/Utodev/myMarstek
AppSupportURL=https://github.com/Utodev/myMarstek/issues
AppUpdatesURL=https://github.com/Utodev/myMarstek/releases
VersionInfoVersion={#AppVersion}
DefaultDirName={autopf}\myMarstek
DefaultGroupName=myMarstek
DisableProgramGroupPage=yes
LicenseFile=..\LICENSE
; Por defecto, instalación para el usuario actual (sin permisos de administrador)
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
; La aplicación usa este mutex para la instancia única: el instalador pide cerrarla
AppMutex=Local\myMarstek_SingleInstance
CloseApplications=yes
SetupIconFile=..\myMarstek.ico
UninstallDisplayIcon={app}\myMarstek.exe
UninstallDisplayName=myMarstek
OutputDir=..\bin
OutputBaseFilename=myMarstek-{#AppVersion}-setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ShowLanguageDialog=auto

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "fr"; MessagesFile: "compiler:Languages\French.isl"
Name: "it"; MessagesFile: "compiler:Languages\Italian.isl"
Name: "de"; MessagesFile: "compiler:Languages\German.isl"
Name: "nl"; MessagesFile: "compiler:Languages\Dutch.isl"
Name: "pt"; MessagesFile: "compiler:Languages\Portuguese.isl"
Name: "ca"; MessagesFile: "compiler:Languages\Catalan.isl"

[CustomMessages]
en.AutoStart=Start myMarstek when I sign in to Windows
es.AutoStart=Iniciar myMarstek al iniciar sesión en Windows
fr.AutoStart=Lancer myMarstek à l'ouverture de session Windows
it.AutoStart=Avvia myMarstek all'accesso a Windows
de.AutoStart=myMarstek bei der Windows-Anmeldung starten
nl.AutoStart=myMarstek starten bij aanmelden in Windows
pt.AutoStart=Iniciar o myMarstek ao iniciar sessão no Windows
ca.AutoStart=Inicia myMarstek en iniciar la sessió a Windows

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "autostart"; Description: "{cm:AutoStart}"; Flags: unchecked

[Files]
Source: "..\bin\myMarstek.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\myMarstek"; Filename: "{app}\myMarstek.exe"
Name: "{group}\{cm:UninstallProgram,myMarstek}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\myMarstek"; Filename: "{app}\myMarstek.exe"; Tasks: desktopicon

[Registry]
; Mismo valor que escribe la propia aplicación (Opciones → Iniciar con la sesión)
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "myMarstek"; ValueData: """{app}\myMarstek.exe"""; Tasks: autostart

[Run]
Filename: "{app}\myMarstek.exe"; Description: "{cm:LaunchProgram,myMarstek}"; Flags: nowait postinstall skipifsilent

[Code]
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  { Quitar el inicio con la sesión, lo haya activado el instalador o la aplicación.
    La configuración y el historial del usuario (%LOCALAPPDATA%\myMarstek) se conservan. }
  if CurUninstallStep = usPostUninstall then
    RegDeleteValue(HKEY_CURRENT_USER, 'Software\Microsoft\Windows\CurrentVersion\Run', 'myMarstek');
end;
