unit History;

{ Historial por batería: un CSV por día en <datos>/history/<id>/AAAA-MM-DD.csv con
  una fila por minuto (media de las lecturas de ese minuto):
    hora;soc;bat_w;grid_w;temp;in_wh;out_wh;mode
  bat_w: potencia de la batería vista desde ella (> 0 cargando, < 0 descargando).
  grid_w: medidor de red (> 0 importando). in_wh/out_wh: contadores de energía
  cargada/descargada de la batería en Wh (ya multiplicados por EnergyScale).
  Vacío = sin dato. Se borran solos los días más antiguos que HistoryDays. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, DateUtils;

type
  THistSample = record
    T: TDateTime;      { fecha y hora }
    Soc, BatW, GridW, Temp, InWh, OutWh: Double;
    Mode: string;
  end;
  THistSamples = array of THistSample;

  TDaySummary = record
    Day: TDateTime;
    ChargedWh, DischargedWh, ImportWh, ExportWh: Double;
    SocMin, SocMax, SocEnd: Double;
    Samples: Integer;
  end;
  TDaySummaries = array of TDaySummary;

  { THistoryRecorder: acumula las lecturas de una batería y escribe una fila por minuto }

  THistoryRecorder = class
  private
    FDir: string;
    FMinute: TDateTime;     { minuto en curso (truncado) }
    FSamples: Integer;
    FSoc, FBatW, FGridW, FTemp: Double;
    FNSoc, FNBat, FNGrid, FNTemp: Integer;
    FInWh, FOutWh: Double;
    FMode: string;
    FDay: TDateTime;
    FDayIn0, FDayOut0: Double;   { contadores al empezar el día }
    FLastIn, FLastOut: Double;
    procedure Flush;
    procedure LoadDayStart(D: TDateTime);
  public
    Enabled: Boolean;
    constructor Create(const BatteryId: string);
    destructor Destroy; override;
    procedure AddSample(When: TDateTime; Soc, BatW, GridW, Temp, InWh, OutWh: Double; const Mode: string);
    { energía cargada / descargada hoy según los contadores (NaN si no se sabe) }
    function TodayChargedWh: Double;
    function TodayDischargedWh: Double;
    property Dir: string read FDir;
  end;

function BatteryHistoryDir(const BatteryId: string): string;
function DayFileName(const BatteryId: string; Day: TDateTime): string;
{ días con datos, de más antiguo a más reciente }
procedure ListDays(const BatteryId: string; Days: TStrings);
function LoadDay(const BatteryId: string; Day: TDateTime): THistSamples;
function SummarizeDay(const S: THistSamples; Day: TDateTime): TDaySummary;
{ resúmenes de los últimos N días (incluido hoy), los días sin datos con Samples = 0 }
function LastDaysSummary(const BatteryId: string; N: Integer): TDaySummaries;
procedure PurgeHistory(const BatteryId: string; KeepDays: Integer);

implementation

uses
  AppSettings;

var
  InvFS: TFormatSettings;

function BatteryHistoryDir(const BatteryId: string): string;
begin
  Result := HistoryDir + BatteryId + PathDelim;
end;

function DayFileName(const BatteryId: string; Day: TDateTime): string;
begin
  Result := BatteryHistoryDir(BatteryId) + FormatDateTime('yyyy-mm-dd', Day) + '.csv';
end;

function NumStr(V: Double; Decimals: Integer): string;
begin
  if IsNan(V) then
    Result := ''
  else
    Result := FloatToStrF(V, ffFixed, 15, Decimals, InvFS);
end;

function StrNum(const S: string): Double;
begin
  if not TryStrToFloat(Trim(S), Result, InvFS) then
    Result := NaN;
end;

function ParseDayName(const Name: string; out D: TDateTime): Boolean;
var
  Y, M, Dd: Integer;
begin
  Result := False;
  if (Length(Name) <> 14) or (LowerCase(ExtractFileExt(Name)) <> '.csv') then
    Exit;
  Y := StrToIntDef(Copy(Name, 1, 4), 0);
  M := StrToIntDef(Copy(Name, 6, 2), 0);
  Dd := StrToIntDef(Copy(Name, 9, 2), 0);
  Result := TryEncodeDate(Y, M, Dd, D);
end;

procedure ListDays(const BatteryId: string; Days: TStrings);
var
  SR: TSearchRec;
  D: TDateTime;
  L: TStringList;
begin
  Days.Clear;
  L := TStringList.Create;
  try
    if FindFirst(BatteryHistoryDir(BatteryId) + '*.csv', faAnyFile, SR) = 0 then
    try
      repeat
        if ParseDayName(SR.Name, D) then
          L.Add(FormatDateTime('yyyy-mm-dd', D));
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
    L.Sort;
    Days.Assign(L);
  finally
    L.Free;
  end;
end;

function LoadDay(const BatteryId: string; Day: TDateTime): THistSamples;
var
  L, F: TStringList;
  I, N, H, Mi: Integer;
  FN: string;
  FS: TFileStream;
begin
  Result := nil;
  FN := DayFileName(BatteryId, Day);
  if not FileExists(FN) then
    Exit;
  L := TStringList.Create;
  F := TStringList.Create;
  try
    try
      FS := TFileStream.Create(FN, fmOpenRead or fmShareDenyNone);
      try
        L.LoadFromStream(FS);
      finally
        FS.Free;
      end;
    except
      Exit;
    end;
    F.Delimiter := ';';
    F.StrictDelimiter := True;
    SetLength(Result, L.Count);
    N := 0;
    for I := 0 to L.Count - 1 do
    begin
      F.DelimitedText := L[I];
      if (F.Count < 7) or (Length(F[0]) <> 5) or (F[0][3] <> ':') then
        Continue;   { cabecera o línea dañada }
      H := StrToIntDef(Copy(F[0], 1, 2), -1);
      Mi := StrToIntDef(Copy(F[0], 4, 2), -1);
      if (H < 0) or (H > 23) or (Mi < 0) or (Mi > 59) then
        Continue;
      Result[N].T := Trunc(Day) + EncodeTime(H, Mi, 0, 0);
      Result[N].Soc := StrNum(F[1]);
      Result[N].BatW := StrNum(F[2]);
      Result[N].GridW := StrNum(F[3]);
      Result[N].Temp := StrNum(F[4]);
      Result[N].InWh := StrNum(F[5]);
      Result[N].OutWh := StrNum(F[6]);
      if F.Count > 7 then
        Result[N].Mode := F[7]
      else
        Result[N].Mode := '';
      Inc(N);
    end;
    SetLength(Result, N);
  finally
    F.Free;
    L.Free;
  end;
end;

function SummarizeDay(const S: THistSamples; Day: TDateTime): TDaySummary;
var
  I: Integer;
  Dt: Double;
  FirstIn, LastIn, FirstOut, LastOut, IntIn, IntOut: Double;
begin
  Result := Default(TDaySummary);
  Result.Day := Trunc(Day);
  Result.ChargedWh := NaN;
  Result.DischargedWh := NaN;
  Result.SocMin := NaN;
  Result.SocMax := NaN;
  Result.SocEnd := NaN;
  Result.Samples := Length(S);
  if Length(S) = 0 then
    Exit;
  FirstIn := NaN;
  LastIn := NaN;
  FirstOut := NaN;
  LastOut := NaN;
  IntIn := 0;
  IntOut := 0;
  for I := 0 to High(S) do
  begin
    if not IsNan(S[I].Soc) then
    begin
      if IsNan(Result.SocMin) or (S[I].Soc < Result.SocMin) then Result.SocMin := S[I].Soc;
      if IsNan(Result.SocMax) or (S[I].Soc > Result.SocMax) then Result.SocMax := S[I].Soc;
      Result.SocEnd := S[I].Soc;
    end;
    if not IsNan(S[I].InWh) then
    begin
      if IsNan(FirstIn) then FirstIn := S[I].InWh;
      LastIn := S[I].InWh;
    end;
    if not IsNan(S[I].OutWh) then
    begin
      if IsNan(FirstOut) then FirstOut := S[I].OutWh;
      LastOut := S[I].OutWh;
    end;
    { integración de potencias: cada fila vale hasta la siguiente (máx. 5 min) }
    if I < High(S) then
      Dt := Min(5, (S[I + 1].T - S[I].T) * MinsPerDay) / 60
    else
      Dt := 1 / 60;
    if not IsNan(S[I].BatW) then
      if S[I].BatW > 0 then
        IntIn := IntIn + S[I].BatW * Dt
      else
        IntOut := IntOut - S[I].BatW * Dt;
    if not IsNan(S[I].GridW) then
      if S[I].GridW > 0 then
        Result.ImportWh := Result.ImportWh + S[I].GridW * Dt
      else
        Result.ExportWh := Result.ExportWh - S[I].GridW * Dt;
  end;
  { los contadores de la batería son más exactos que integrar lecturas cada 30 s }
  if not IsNan(FirstIn) and (LastIn >= FirstIn) and (LastIn - FirstIn < 100000) then
    Result.ChargedWh := LastIn - FirstIn
  else
    Result.ChargedWh := IntIn;
  if not IsNan(FirstOut) and (LastOut >= FirstOut) and (LastOut - FirstOut < 100000) then
    Result.DischargedWh := LastOut - FirstOut
  else
    Result.DischargedWh := IntOut;
end;

function LastDaysSummary(const BatteryId: string; N: Integer): TDaySummaries;
var
  I: Integer;
  D: TDateTime;
begin
  Result := nil;
  SetLength(Result, N);
  for I := 0 to N - 1 do
  begin
    D := Date - (N - 1 - I);
    Result[I] := SummarizeDay(LoadDay(BatteryId, D), D);
  end;
end;

procedure PurgeHistory(const BatteryId: string; KeepDays: Integer);
var
  SR: TSearchRec;
  D: TDateTime;
  Dir: string;
begin
  if KeepDays <= 0 then
    Exit;
  Dir := BatteryHistoryDir(BatteryId);
  if FindFirst(Dir + '*.csv', faAnyFile, SR) = 0 then
  try
    repeat
      if ParseDayName(SR.Name, D) and (Date - D > KeepDays) then
        DeleteFile(Dir + SR.Name);
    until FindNext(SR) <> 0;
  finally
    FindClose(SR);
  end;
end;

{ THistoryRecorder }

constructor THistoryRecorder.Create(const BatteryId: string);
begin
  inherited Create;
  FDir := BatteryHistoryDir(BatteryId);
  FMinute := 0;
  FDay := 0;
  FDayIn0 := NaN;
  FDayOut0 := NaN;
  FLastIn := NaN;
  FLastOut := NaN;
  Enabled := True;
end;

destructor THistoryRecorder.Destroy;
begin
  Flush;
  inherited Destroy;
end;

procedure THistoryRecorder.LoadDayStart(D: TDateTime);
var
  S: THistSamples;
  I: Integer;
  Id: string;
begin
  { primeros contadores del día (si myMarstek ya estuvo en marcha hoy) }
  FDay := Trunc(D);
  FDayIn0 := NaN;
  FDayOut0 := NaN;
  Id := ExtractFileName(ExcludeTrailingPathDelimiter(FDir));
  S := LoadDay(Id, FDay);
  for I := 0 to High(S) do
  begin
    if IsNan(FDayIn0) and not IsNan(S[I].InWh) then
      FDayIn0 := S[I].InWh;
    if IsNan(FDayOut0) and not IsNan(S[I].OutWh) then
      FDayOut0 := S[I].OutWh;
  end;
end;

procedure THistoryRecorder.Flush;

  function Avg(Sum: Double; N: Integer): Double;
  begin
    if N > 0 then
      Result := Sum / N
    else
      Result := NaN;
  end;

var
  FN, Line: string;
  F: TextFile;
begin
  if (FMinute = 0) or (FSamples = 0) then
    Exit;
  try
    if Enabled then
    begin
      ForceDirectories(FDir);
      FN := FDir + FormatDateTime('yyyy-mm-dd', FMinute) + '.csv';
      Line := FormatDateTime('hh:nn', FMinute) + ';' + NumStr(Avg(FSoc, FNSoc), 0) + ';' +
        NumStr(Avg(FBatW, FNBat), 0) + ';' + NumStr(Avg(FGridW, FNGrid), 0) + ';' +
        NumStr(Avg(FTemp, FNTemp), 1) + ';' + NumStr(FInWh, 0) + ';' + NumStr(FOutWh, 0) + ';' +
        StringReplace(FMode, ';', ',', [rfReplaceAll]);
      AssignFile(F, FN);
      if FileExists(FN) then
        Append(F)
      else
      begin
        Rewrite(F);
        WriteLn(F, 'time;soc;bat_w;grid_w;temp;in_wh;out_wh;mode');
      end;
      try
        WriteLn(F, Line);
      finally
        CloseFile(F);
      end;
    end;
  except
    { el historial nunca debe tumbar la aplicación }
  end;
  FSamples := 0;
  FSoc := 0; FBatW := 0; FGridW := 0; FTemp := 0;
  FNSoc := 0; FNBat := 0; FNGrid := 0; FNTemp := 0;
end;

procedure THistoryRecorder.AddSample(When: TDateTime; Soc, BatW, GridW, Temp, InWh, OutWh: Double;
  const Mode: string);
var
  M: TDateTime;
begin
  M := RecodeSecond(RecodeMilliSecond(When, 0), 0);
  if (FMinute <> 0) and (M <> FMinute) then
    Flush;
  FMinute := M;
  if Trunc(When) <> FDay then
    LoadDayStart(When);
  Inc(FSamples);
  if not IsNan(Soc) then begin FSoc := FSoc + Soc; Inc(FNSoc); end;
  if not IsNan(BatW) then begin FBatW := FBatW + BatW; Inc(FNBat); end;
  if not IsNan(GridW) then begin FGridW := FGridW + GridW; Inc(FNGrid); end;
  if not IsNan(Temp) then begin FTemp := FTemp + Temp; Inc(FNTemp); end;
  FInWh := InWh;
  FOutWh := OutWh;
  FMode := Mode;
  if not IsNan(InWh) then
  begin
    FLastIn := InWh;
    if IsNan(FDayIn0) then
      FDayIn0 := InWh;
  end;
  if not IsNan(OutWh) then
  begin
    FLastOut := OutWh;
    if IsNan(FDayOut0) then
      FDayOut0 := OutWh;
  end;
end;

function THistoryRecorder.TodayChargedWh: Double;
begin
  if (Trunc(Now) = FDay) and not IsNan(FDayIn0) and not IsNan(FLastIn) then
    Result := Max(0, FLastIn - FDayIn0)
  else
    Result := NaN;
end;

function THistoryRecorder.TodayDischargedWh: Double;
begin
  if (Trunc(Now) = FDay) and not IsNan(FDayOut0) and not IsNan(FLastOut) then
    Result := Max(0, FLastOut - FDayOut0)
  else
    Result := NaN;
end;

initialization
  InvFS := DefaultFormatSettings;
  InvFS.DecimalSeparator := '.';
  InvFS.ThousandSeparator := #0;

end.
