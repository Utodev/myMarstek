unit SysPlatform;

{ Todo lo que depende del sistema operativo (Windows, Linux, macOS) está aquí o
  en bloques $IFDEF de marstekapi.pas / mainunit.pas:
  - directorio de datos del usuario, idioma del sistema, fuente monoespaciada;
  - sustitución atómica de archivos;
  - inicio automático con la sesión (registro Run / XDG autostart / LaunchAgent);
  - una sola instancia y petición a la instancia en marcha para que muestre su ventana;
  - relanzar la propia aplicación (--restart) y ejecutar órdenes externas. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

const
  {$IFDEF WINDOWS}
  MonoFontName = 'Consolas';
  {$ELSE}
  {$IFDEF DARWIN}
  MonoFontName = 'Menlo';
  {$ELSE}
  MonoFontName = 'Monospace';
  {$ENDIF}
  {$ENDIF}
  { Windows: mensaje registrado con el que otra instancia pide mostrar la ventana }
  MYMARSTEK_SHOW_MSG = 'myMarstek_ShowMainWindow';

{ Directorio de datos de myMarstek (con separador final; se crea si no existe):
  Windows %LOCALAPPDATA%\myMarstek\, Linux $XDG_CONFIG_HOME/myMarstek/ (~/.config/myMarstek/),
  macOS ~/Library/Application Support/myMarstek/ }
function AppDataDir: string;
{ Código de dos letras del idioma de la interfaz del sistema ('es', 'en'...) }
function SystemLanguageCode: string;
{ Sustituye Dst por Src de forma atómica (Src desaparece). Lanza excepción si falla. }
procedure ReplaceFileAtomic(const Src, Dst: string);
procedure SetAutoStart(Enable: Boolean);
{ Lanza una nueva instancia de la aplicación con el parámetro dado }
function LaunchSelf(const Param: string): Boolean;
{ Ejecuta una orden externa y espera a que termine; False si no se pudo o el código de salida <> 0 }
function RunExternal(const Exe: string; const Args: array of string; out Output: string): Boolean;

{ Una sola instancia por usuario. WaitSec > 0: esperar a que termine la anterior (--restart). }
function AcquireSingleInstance(WaitSec: Integer): Boolean;
procedure ReleaseSingleInstance;
{ Pide a la instancia en marcha que muestre su ventana. False si no se pudo comprobar. }
function SignalRunningInstance: Boolean;
{ Unix: True (una vez) si otra instancia pidió mostrar la ventana. Windows: siempre False
  (allí llega como mensaje de ventana MYMARSTEK_SHOW_MSG). }
function ShowRequested: Boolean;

implementation

uses
  {$IFDEF WINDOWS}
  Windows, Registry, ShellApi,
  {$ELSE}
  BaseUnix, Unix,
  {$ENDIF}
  Process, LazFileUtils, LazUTF8;

{ ---- directorio de datos ---- }

function AppDataDir: string;
begin
  {$IFDEF WINDOWS}
  { fijo, independiente del nombre del ejecutable }
  Result := GetEnvironmentVariableUTF8('LOCALAPPDATA');
  if Result = '' then
    Result := ExtractFilePath(ExcludeTrailingPathDelimiter(GetAppConfigDirUTF8(False)));
  {$ELSE}
  {$IFDEF DARWIN}
  Result := IncludeTrailingPathDelimiter(GetUserDir) + 'Library/Application Support';
  {$ELSE}
  Result := GetEnvironmentVariableUTF8('XDG_CONFIG_HOME');
  if Result = '' then
    Result := IncludeTrailingPathDelimiter(GetUserDir) + '.config';
  {$ENDIF}
  {$ENDIF}
  Result := IncludeTrailingPathDelimiter(Result) + 'myMarstek' + PathDelim;
  ForceDirectoriesUTF8(Result);
end;

{ ---- idioma ---- }

{$IFDEF WINDOWS}
function GetUserDefaultUILanguage: Word; stdcall; external 'kernel32.dll';
{$ENDIF}

function SystemLanguageCode: string;
{$IFDEF WINDOWS}
begin
  case GetUserDefaultUILanguage and $3FF of
    $0A: Result := 'es';
    $0C: Result := 'fr';
    $10: Result := 'it';
    $07: Result := 'de';
    $13: Result := 'nl';
    $18: Result := 'ro';
    $16: Result := 'pt';
    $56: Result := 'gl';
    $03: Result := 'ca';
    $2D: Result := 'eu';
  else
    Result := 'en';
  end;
end;
{$ELSE}
var
  S, Outp: string;
begin
  { LANGUAGE puede ser una lista "es:en"; LC_ALL/LC_MESSAGES/LANG como "es_ES.UTF-8" }
  S := GetEnvironmentVariable('LC_ALL');
  if S = '' then S := GetEnvironmentVariable('LC_MESSAGES');
  if S = '' then S := GetEnvironmentVariable('LANG');
  if (S = '') or (S = 'C') or (S = 'POSIX') or (Copy(S, 1, 2) = 'C.') then
    S := GetEnvironmentVariable('LANGUAGE');
  {$IFDEF DARWIN}
  { las aplicaciones lanzadas desde el Finder no suelen tener LANG }
  if ((S = '') or (S = 'C') or (Copy(S, 1, 2) = 'C.')) and
    RunExternal('/usr/bin/defaults', ['read', '-g', 'AppleLocale'], Outp) then
    S := Trim(Outp);
  {$ENDIF}
  Result := LowerCase(Copy(S, 1, 2));
  if (Length(Result) <> 2) or not (Result[1] in ['a'..'z']) or not (Result[2] in ['a'..'z']) then
    Result := 'en';
end;
{$ENDIF}

{ ---- archivos ---- }

procedure ReplaceFileAtomic(const Src, Dst: string);
{$IFDEF WINDOWS}
begin
  if not MoveFileExW(PWideChar(UTF8Decode(Src)), PWideChar(UTF8Decode(Dst)),
    MOVEFILE_REPLACE_EXISTING or $8 { MOVEFILE_WRITE_THROUGH }) then
    raise Exception.CreateFmt('MoveFileEx: %s', [SysErrorMessage(GetLastError)]);
end;
{$ELSE}
var
  Fd: cint;
begin
  { solo el usuario puede leer el INI }
  FpChmod(Src, &600);
  Fd := FpOpen(Src, O_RDONLY);
  if Fd >= 0 then
  begin
    FpFsync(Fd);
    FpClose(Fd);
  end;
  if FpRename(Src, Dst) <> 0 then
    raise Exception.CreateFmt('rename: %s', [SysErrorMessage(fpgeterrno)]);
end;
{$ENDIF}

{ ---- inicio con la sesión ---- }

{$IFNDEF WINDOWS}
procedure WriteTextFile(const FileName, Text: string);
var
  L: TStringList;
begin
  ForceDirectoriesUTF8(ExtractFilePath(FileName));
  L := TStringList.Create;
  try
    L.Text := Text;
    L.SaveToFile(FileName);
  finally
    L.Free;
  end;
end;
{$ENDIF}

{$IFDEF DARWIN}
function XmlEscape(const S: string): string;
begin
  Result := StringReplace(S, '&', '&amp;', [rfReplaceAll]);
  Result := StringReplace(Result, '<', '&lt;', [rfReplaceAll]);
  Result := StringReplace(Result, '>', '&gt;', [rfReplaceAll]);
end;
{$ENDIF}

procedure SetAutoStart(Enable: Boolean);
{$IFDEF WINDOWS}
const
  RunKey = '\Software\Microsoft\Windows\CurrentVersion\Run';
var
  R: TRegistry;
begin
  R := TRegistry.Create;
  try
    R.RootKey := HKEY_CURRENT_USER;
    if R.OpenKey(RunKey, True) then
    begin
      if Enable then
        R.WriteString('myMarstek', '"' + ParamStr(0) + '"')
      else if R.ValueExists('myMarstek') then
        R.DeleteValue('myMarstek');
      R.CloseKey;
    end;
  finally
    R.Free;
  end;
end;
{$ELSE}
{$IFDEF DARWIN}
var
  F: string;
begin
  { LaunchAgent del usuario: se aplica en el siguiente inicio de sesión }
  F := IncludeTrailingPathDelimiter(GetUserDir) + 'Library/LaunchAgents/com.mymarstek.app.plist';
  if Enable then
    WriteTextFile(F,
      '<?xml version="1.0" encoding="UTF-8"?>' + LineEnding +
      '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' + LineEnding +
      '<plist version="1.0">' + LineEnding +
      '<dict>' + LineEnding +
      '  <key>Label</key><string>com.mymarstek.app</string>' + LineEnding +
      '  <key>ProgramArguments</key><array><string>' + XmlEscape(ParamStr(0)) + '</string></array>' + LineEnding +
      '  <key>RunAtLoad</key><true/>' + LineEnding +
      '</dict>' + LineEnding +
      '</plist>')
  else if FileExists(F) then
    DeleteFile(F);
end;
{$ELSE}
var
  F, Exe: string;
begin
  { XDG autostart (GNOME, KDE, XFCE...) }
  F := GetEnvironmentVariableUTF8('XDG_CONFIG_HOME');
  if F = '' then
    F := IncludeTrailingPathDelimiter(GetUserDir) + '.config';
  F := IncludeTrailingPathDelimiter(F) + 'autostart/myMarstek.desktop';
  if Enable then
  begin
    Exe := ParamStr(0);
    Exe := StringReplace(Exe, '\', '\\', [rfReplaceAll]);
    Exe := StringReplace(Exe, '"', '\"', [rfReplaceAll]);
    Exe := StringReplace(Exe, '`', '\`', [rfReplaceAll]);
    Exe := StringReplace(Exe, '$', '\$', [rfReplaceAll]);
    WriteTextFile(F,
      '[Desktop Entry]' + LineEnding +
      'Type=Application' + LineEnding +
      'Name=myMarstek' + LineEnding +
      'Comment=Marstek battery monitor' + LineEnding +
      'Exec="' + Exe + '"' + LineEnding +
      'Terminal=false' + LineEnding +
      'X-GNOME-Autostart-enabled=true');
  end
  else if FileExists(F) then
    DeleteFile(F);
end;
{$ENDIF}
{$ENDIF}

{ ---- procesos ---- }

function LaunchSelf(const Param: string): Boolean;
{$IFDEF WINDOWS}
begin
  Result := ShellExecuteW(0, 'open', PWideChar(UTF8Decode(ParamStr(0))), PWideChar(UTF8Decode(Param)),
    nil, SW_SHOWNORMAL) > 32;
end;
{$ELSE}
var
  P: TProcess;
begin
  P := TProcess.Create(nil);
  try
    P.Executable := ParamStr(0);
    P.Parameters.Add(Param);
    P.Options := [];
    try
      P.Execute;
      Result := True;
    except
      Result := False;
    end;
  finally
    P.Free;
  end;
end;
{$ENDIF}

function RunExternal(const Exe: string; const Args: array of string; out Output: string): Boolean;
begin
  Output := '';
  try
    Result := RunCommand(Exe, Args, Output, [poStderrToOutPut]);
  except
    on E: Exception do
    begin
      Output := E.Message;
      Result := False;
    end;
  end;
end;

{ ---- una sola instancia ---- }

{$IFDEF WINDOWS}
var
  Mutex: THandle = 0;
  FoundWnd: HWND = 0;

function TryMutex: Boolean;
begin
  Mutex := CreateMutex(nil, True, 'Local\myMarstek_SingleInstance');
  { si no se puede crear el mutex, se arranca igualmente }
  Result := (Mutex = 0) or (GetLastError <> ERROR_ALREADY_EXISTS);
  if not Result and (Mutex <> 0) then
  begin
    CloseHandle(Mutex);
    Mutex := 0;
  end;
end;

function AcquireSingleInstance(WaitSec: Integer): Boolean;
var
  I: Integer;
begin
  Result := TryMutex;
  I := 0;
  while not Result and (I < WaitSec * 4) do
  begin
    Sleep(250);
    Result := TryMutex;
    Inc(I);
  end;
end;

procedure ReleaseSingleInstance;
begin
  if Mutex <> 0 then
    CloseHandle(Mutex);
  Mutex := 0;
end;

function FindMainWnd(H: HWND; L: LPARAM): BOOL; stdcall;
var
  Buf: array[0..255] of WideChar;
begin
  Result := True;
  if GetWindowTextW(H, @Buf[0], 255) > 0 then
    if Pos('myMarstek - ', UTF8Encode(WideString(PWideChar(@Buf[0])))) = 1 then
    begin
      { la ventana principal atiende el mensaje; las demás lo ignoran }
      PostMessage(H, RegisterWindowMessage(MYMARSTEK_SHOW_MSG), 0, 0);
      FoundWnd := H;
    end;
end;

function SignalRunningInstance: Boolean;
begin
  FoundWnd := 0;
  EnumWindows(@FindMainWnd, 0);
  Result := FoundWnd <> 0;
end;

function ShowRequested: Boolean;
begin
  Result := False;
end;
{$ELSE}
{ Unix: flock sobre un archivo del directorio de datos (el núcleo lo libera si el
  proceso muere). La petición de mostrar la ventana es un archivo que la instancia
  en marcha consulta con su temporizador. }
var
  LockFd: cint = -1;
  ShowFile: string = '';

const
  LOCK_EX = 2;
  LOCK_NB = 4;

function FpFlock(Fd, Operation: cint): cint; cdecl; external 'c' name 'flock';

function ShowRequestFile: string;
begin
  if ShowFile = '' then
    ShowFile := AppDataDir + 'show.request';
  Result := ShowFile;
end;

function TryLock: Boolean;
begin
  if LockFd < 0 then
    LockFd := FpOpen(AppDataDir + 'myMarstek.lock', O_RDWR or O_CREAT, &600);
  { si no se puede crear el archivo de bloqueo, se arranca igualmente }
  Result := (LockFd < 0) or (FpFlock(LockFd, LOCK_EX or LOCK_NB) = 0);
end;

function AcquireSingleInstance(WaitSec: Integer): Boolean;
var
  I: Integer;
begin
  Result := TryLock;
  I := 0;
  while not Result and (I < WaitSec * 4) do
  begin
    Sleep(250);
    Result := TryLock;
    Inc(I);
  end;
  if Result and FileExists(ShowRequestFile) then
    DeleteFile(ShowRequestFile);
end;

procedure ReleaseSingleInstance;
begin
  if LockFd >= 0 then
    FpClose(LockFd);
  LockFd := -1;
end;

function SignalRunningInstance: Boolean;
begin
  try
    WriteTextFile(ShowRequestFile, 'show');
    Result := True;
  except
    Result := False;
  end;
end;

function ShowRequested: Boolean;
begin
  Result := FileExists(ShowRequestFile);
  if Result then
    DeleteFile(ShowRequestFile);
end;
{$ENDIF}

end.
