unit AppSettings;

{ Configuración: baterías (una por IP), opciones varias, avisos e historial.
  Se guarda en myMarstek.ini en el directorio de datos del usuario, de forma atómica. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, Contnrs, IniFiles, Logger;

type
  { TBatteryConfig }

  TBatteryConfig = class
  public
    Id: string;
    Name: string;
    Host: string;
    Port: Integer;
    PollInterval: Integer;    { segundos; mínimo 15: la batería se satura con muchas peticiones }
    Enabled: Boolean;
    { parámetros }
    MaxPowerW: Double;        { potencia máxima de carga/descarga (rango del reloj) }
    MeterRangeW: Double;      { rango del reloj del medidor de red (±) }
    MinSoc: Double;           { % por debajo del cual la batería no descarga (100 - DOD) }
    EnergyScale: Double;      { Wh por unidad de los contadores de energía de la batería }
    { botones Cargar/Descargar de la pestaña: últimos valores usados }
    QuickPowerW: Integer;
    QuickMinutes: Integer;
    constructor Create;
    procedure Assign(Src: TBatteryConfig);
    function Clone: TBatteryConfig;
    { mismos parámetros de conexión (si cambian hay que reiniciar el hilo) }
    function SameConnection(Other: TBatteryConfig): Boolean;
    function DisplayName: string;
  end;

  { TSettings }

  TSettings = class
  private
    FBatteries: TObjectList;
    function GetBat(I: Integer): TBatteryConfig;
    function GetCount: Integer;
  public
    MinimizeToTray: Boolean;
    StartMinimized: Boolean;
    CloseToTray: Boolean;
    StartWithSession: Boolean;
    LogToFile: Boolean;
    LogLevel: TLogLevel;
    Language: string;   { '' = automático }
    { avisos (globo de la bandeja) }
    NotifyLowSoc: Boolean;
    LowSocPct: Integer;
    NotifyFull: Boolean;
    NotifyOffline: Boolean;
    NotifyMode: Boolean;
    { historial }
    HistoryEnabled: Boolean;
    HistoryDays: Integer;    { 0 = sin límite }
    { posición de la ventana }
    WinLeft, WinTop, WinWidth, WinHeight: Integer;
    constructor Create;
    destructor Destroy; override;
    procedure Assign(Src: TSettings);
    function Clone: TSettings;
    function Add(C: TBatteryConfig): Integer;
    procedure Delete(I: Integer);
    function FindById(const AId: string): TBatteryConfig;
    procedure LoadFromFile(const FileName: string);
    procedure SaveToFile(const FileName: string);
    property Count: Integer read GetCount;
    property Bat[I: Integer]: TBatteryConfig read GetBat; default;
  end;

const
  MinPollInterval = 15;
  DefaultPollInterval = 30;

function ConfigDir: string;
function ConfigFileName: string;
function LogDir: string;
function HistoryDir: string;
function NewId: string;
function ReadLanguageSetting: string;

implementation

uses
  LazFileUtils, SysPlatform;

var
  InvFS: TFormatSettings;

function ConfigDir: string;
begin
  Result := AppDataDir;
end;

function ConfigFileName: string;
begin
  Result := ConfigDir + 'myMarstek.ini';
end;

function LogDir: string;
begin
  Result := ConfigDir + 'logs' + PathDelim;
end;

function HistoryDir: string;
begin
  Result := ConfigDir + 'history' + PathDelim;
end;

function ReadLanguageSetting: string;
var
  Ini: TIniFile;
begin
  Result := '';
  if not FileExists(ConfigFileName) then
    Exit;
  Ini := TIniFile.Create(ConfigFileName);
  try
    Result := Ini.ReadString('General', 'Language', '');
  finally
    Ini.Free;
  end;
end;

function NewId: string;
var
  G: TGUID;
begin
  CreateGUID(G);
  { sin llaves ni guiones: se usa también como nombre de carpeta del historial }
  Result := LowerCase(StringReplace(Copy(GUIDToString(G), 2, 36), '-', '', [rfReplaceAll]));
end;

{ TBatteryConfig }

constructor TBatteryConfig.Create;
begin
  inherited Create;
  Id := NewId;
  Host := '';
  Port := 30000;
  PollInterval := DefaultPollInterval;
  Enabled := True;
  MaxPowerW := 2500;
  MeterRangeW := 5000;
  MinSoc := 12;
  EnergyScale := 1;
  QuickPowerW := 800;
  QuickMinutes := 60;
end;

procedure TBatteryConfig.Assign(Src: TBatteryConfig);
begin
  Id := Src.Id;
  Name := Src.Name;
  Host := Src.Host;
  Port := Src.Port;
  PollInterval := Src.PollInterval;
  Enabled := Src.Enabled;
  MaxPowerW := Src.MaxPowerW;
  MeterRangeW := Src.MeterRangeW;
  MinSoc := Src.MinSoc;
  EnergyScale := Src.EnergyScale;
  QuickPowerW := Src.QuickPowerW;
  QuickMinutes := Src.QuickMinutes;
end;

function TBatteryConfig.Clone: TBatteryConfig;
begin
  Result := TBatteryConfig.Create;
  Result.Assign(Self);
end;

function TBatteryConfig.SameConnection(Other: TBatteryConfig): Boolean;
begin
  Result := (Host = Other.Host) and (Port = Other.Port) and
    (PollInterval = Other.PollInterval) and (Enabled = Other.Enabled);
end;

function TBatteryConfig.DisplayName: string;
begin
  if Trim(Name) <> '' then
    Result := Trim(Name)
  else if Host <> '' then
    Result := Host
  else
    Result := '?';
end;

{ TSettings }

constructor TSettings.Create;
begin
  inherited Create;
  FBatteries := TObjectList.Create(True);
  MinimizeToTray := True;
  CloseToTray := True;
  LogToFile := True;
  LogLevel := llNotice;
  NotifyLowSoc := True;
  LowSocPct := 20;
  NotifyFull := False;
  NotifyOffline := True;
  NotifyMode := True;
  HistoryEnabled := True;
  HistoryDays := 730;
end;

destructor TSettings.Destroy;
begin
  FBatteries.Free;
  inherited Destroy;
end;

function TSettings.GetBat(I: Integer): TBatteryConfig;
begin
  Result := TBatteryConfig(FBatteries[I]);
end;

function TSettings.GetCount: Integer;
begin
  Result := FBatteries.Count;
end;

procedure TSettings.Assign(Src: TSettings);
var
  I: Integer;
begin
  FBatteries.Clear;
  for I := 0 to Src.Count - 1 do
    FBatteries.Add(Src[I].Clone);
  MinimizeToTray := Src.MinimizeToTray;
  StartMinimized := Src.StartMinimized;
  CloseToTray := Src.CloseToTray;
  StartWithSession := Src.StartWithSession;
  LogToFile := Src.LogToFile;
  LogLevel := Src.LogLevel;
  Language := Src.Language;
  NotifyLowSoc := Src.NotifyLowSoc;
  LowSocPct := Src.LowSocPct;
  NotifyFull := Src.NotifyFull;
  NotifyOffline := Src.NotifyOffline;
  NotifyMode := Src.NotifyMode;
  HistoryEnabled := Src.HistoryEnabled;
  HistoryDays := Src.HistoryDays;
  WinLeft := Src.WinLeft;
  WinTop := Src.WinTop;
  WinWidth := Src.WinWidth;
  WinHeight := Src.WinHeight;
end;

function TSettings.Clone: TSettings;
begin
  Result := TSettings.Create;
  Result.Assign(Self);
end;

function TSettings.Add(C: TBatteryConfig): Integer;
begin
  Result := FBatteries.Add(C);
end;

procedure TSettings.Delete(I: Integer);
begin
  FBatteries.Delete(I);
end;

function TSettings.FindById(const AId: string): TBatteryConfig;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if Bat[I].Id = AId then
      Exit(Bat[I]);
  Result := nil;
end;

function ReadFloat(Ini: TCustomIniFile; const Sec, Key: string; Def: Double): Double;
begin
  Result := StrToFloatDef(Ini.ReadString(Sec, Key, ''), Def, InvFS);
end;

procedure WriteFloat(Ini: TCustomIniFile; const Sec, Key: string; V: Double);
begin
  Ini.WriteString(Sec, Key, FloatToStr(V, InvFS));
end;

procedure TSettings.LoadFromFile(const FileName: string);
var
  Ini: TIniFile;
  N, I, L: Integer;
  Sec: string;
  C: TBatteryConfig;
begin
  FBatteries.Clear;
  Ini := TIniFile.Create(FileName);
  try
    MinimizeToTray := Ini.ReadBool('General', 'MinimizeToTray', MinimizeToTray);
    StartMinimized := Ini.ReadBool('General', 'StartMinimized', StartMinimized);
    CloseToTray := Ini.ReadBool('General', 'CloseToTray', CloseToTray);
    StartWithSession := Ini.ReadBool('General', 'StartWithSession', StartWithSession);
    LogToFile := Ini.ReadBool('General', 'LogToFile', LogToFile);
    Language := Ini.ReadString('General', 'Language', '');
    L := Ini.ReadInteger('General', 'LogLevel', Ord(LogLevel));
    if (L >= Ord(Low(TLogLevel))) and (L <= Ord(High(TLogLevel))) then
      LogLevel := TLogLevel(L);

    NotifyLowSoc := Ini.ReadBool('Notify', 'LowSoc', NotifyLowSoc);
    LowSocPct := Ini.ReadInteger('Notify', 'LowSocPct', LowSocPct);
    NotifyFull := Ini.ReadBool('Notify', 'Full', NotifyFull);
    NotifyOffline := Ini.ReadBool('Notify', 'Offline', NotifyOffline);
    NotifyMode := Ini.ReadBool('Notify', 'Mode', NotifyMode);

    HistoryEnabled := Ini.ReadBool('History', 'Enabled', HistoryEnabled);
    HistoryDays := Ini.ReadInteger('History', 'Days', HistoryDays);

    WinLeft := Ini.ReadInteger('Window', 'Left', 0);
    WinTop := Ini.ReadInteger('Window', 'Top', 0);
    WinWidth := Ini.ReadInteger('Window', 'Width', 0);
    WinHeight := Ini.ReadInteger('Window', 'Height', 0);

    N := Ini.ReadInteger('General', 'Batteries', 0);
    for I := 0 to N - 1 do
    begin
      Sec := 'Battery' + IntToStr(I);
      C := TBatteryConfig.Create;
      C.Id := Ini.ReadString(Sec, 'Id', C.Id);
      C.Name := Ini.ReadString(Sec, 'Name', '');
      C.Host := Ini.ReadString(Sec, 'Host', C.Host);
      C.Port := Ini.ReadInteger(Sec, 'Port', C.Port);
      C.PollInterval := Ini.ReadInteger(Sec, 'PollInterval', C.PollInterval);
      if C.PollInterval < MinPollInterval then
        C.PollInterval := MinPollInterval;
      C.Enabled := Ini.ReadBool(Sec, 'Enabled', C.Enabled);
      C.MaxPowerW := ReadFloat(Ini, Sec, 'MaxPowerW', C.MaxPowerW);
      C.MeterRangeW := ReadFloat(Ini, Sec, 'MeterRangeW', C.MeterRangeW);
      C.MinSoc := ReadFloat(Ini, Sec, 'MinSoc', C.MinSoc);
      C.EnergyScale := ReadFloat(Ini, Sec, 'EnergyScale', C.EnergyScale);
      C.QuickPowerW := Max(0, Min(10000, Ini.ReadInteger(Sec, 'QuickPowerW', C.QuickPowerW)));
      C.QuickMinutes := Max(1, Min(1440, Ini.ReadInteger(Sec, 'QuickMinutes', C.QuickMinutes)));
      if C.EnergyScale <= 0 then
        C.EnergyScale := 1;
      FBatteries.Add(C);
    end;
  finally
    Ini.Free;
  end;
end;

procedure TSettings.SaveToFile(const FileName: string);
var
  Ini: TMemIniFile;
  I: Integer;
  Sec, Tmp: string;
  C: TBatteryConfig;
  Old: TStringList;
begin
  { todo en un temporal y se sustituye de una vez (ReplaceFileAtomic) }
  ForceDirectoriesUTF8(ExtractFilePath(FileName));
  Tmp := FileName + '.tmp';
  Ini := TMemIniFile.Create(FileName);
  Old := TStringList.Create;
  try
    Ini.ReadSections(Old);
    for I := 0 to Old.Count - 1 do
      if Copy(Old[I], 1, 7) = 'Battery' then
        Ini.EraseSection(Old[I]);

    Ini.WriteBool('General', 'MinimizeToTray', MinimizeToTray);
    Ini.WriteBool('General', 'StartMinimized', StartMinimized);
    Ini.WriteBool('General', 'CloseToTray', CloseToTray);
    Ini.WriteBool('General', 'StartWithSession', StartWithSession);
    Ini.WriteBool('General', 'LogToFile', LogToFile);
    Ini.WriteString('General', 'Language', Language);
    Ini.WriteInteger('General', 'LogLevel', Ord(LogLevel));
    Ini.WriteInteger('General', 'Batteries', Count);

    Ini.WriteBool('Notify', 'LowSoc', NotifyLowSoc);
    Ini.WriteInteger('Notify', 'LowSocPct', LowSocPct);
    Ini.WriteBool('Notify', 'Full', NotifyFull);
    Ini.WriteBool('Notify', 'Offline', NotifyOffline);
    Ini.WriteBool('Notify', 'Mode', NotifyMode);

    Ini.WriteBool('History', 'Enabled', HistoryEnabled);
    Ini.WriteInteger('History', 'Days', HistoryDays);

    Ini.WriteInteger('Window', 'Left', WinLeft);
    Ini.WriteInteger('Window', 'Top', WinTop);
    Ini.WriteInteger('Window', 'Width', WinWidth);
    Ini.WriteInteger('Window', 'Height', WinHeight);

    for I := 0 to Count - 1 do
    begin
      C := Bat[I];
      Sec := 'Battery' + IntToStr(I);
      Ini.WriteString(Sec, 'Id', C.Id);
      Ini.WriteString(Sec, 'Name', C.Name);
      Ini.WriteString(Sec, 'Host', C.Host);
      Ini.WriteInteger(Sec, 'Port', C.Port);
      Ini.WriteInteger(Sec, 'PollInterval', C.PollInterval);
      Ini.WriteBool(Sec, 'Enabled', C.Enabled);
      WriteFloat(Ini, Sec, 'MaxPowerW', C.MaxPowerW);
      WriteFloat(Ini, Sec, 'MeterRangeW', C.MeterRangeW);
      WriteFloat(Ini, Sec, 'MinSoc', C.MinSoc);
      WriteFloat(Ini, Sec, 'EnergyScale', C.EnergyScale);
      Ini.WriteInteger(Sec, 'QuickPowerW', C.QuickPowerW);
      Ini.WriteInteger(Sec, 'QuickMinutes', C.QuickMinutes);
    end;
    Ini.Rename(Tmp, False);
    Ini.UpdateFile;
  finally
    Old.Free;
    Ini.Free;
  end;
  ReplaceFileAtomic(Tmp, FileName);
end;

initialization
  InvFS := DefaultFormatSettings;
  InvFS.DecimalSeparator := '.';
  InvFS.ThousandSeparator := #0;

end.
