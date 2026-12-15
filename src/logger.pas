unit Logger;

{ Registro de eventos de la aplicación: memoria (para la interfaz) y un archivo
  de texto por día (myMarstek-AAAA-MM-DD.log) en la carpeta de registros. Los
  archivos con más de RetentionDays días se borran solos.
  Solo debe llamarse desde el hilo principal. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

type
  TLogLevel = (llDebug, llNotice, llWarning, llError);

  TLogLineEvent = procedure(const Line: string; Level: TLogLevel) of object;

  TAppLogger = class
  private
    FLevel: TLogLevel;
    FToFile: Boolean;
    FDir: string;
    FLastDay: string;
    FOnLine: TLogLineEvent;
    procedure WriteToFile(const Line: string);
    procedure SetDir(const Value: string);
  public
    constructor Create;
    procedure Log(Level: TLogLevel; const Source, Msg: string);
    { borra los archivos diarios con más de RetentionDays días }
    procedure PurgeOld;
    function TodayFileName: string;
    property Level: TLogLevel read FLevel write FLevel;
    property ToFile: Boolean read FToFile write FToFile;
    property Dir: string read FDir write SetDir;
    property OnLine: TLogLineEvent read FOnLine write FOnLine;
  end;

const
  LogLevelNames: array[TLogLevel] of string = ('Debug', 'Notice', 'Warning', 'Error');
  LogLevelTags: array[TLogLevel] of string = ('DBG', 'INF', 'WRN', 'ERR');
  RetentionDays = 15;
  LogFilePrefix = 'myMarstek-';

var
  AppLog: TAppLogger;

implementation

constructor TAppLogger.Create;
begin
  inherited Create;
  FLevel := llNotice;
end;

procedure TAppLogger.SetDir(const Value: string);
begin
  FDir := IncludeTrailingPathDelimiter(Value);
  FLastDay := '';
end;

function TAppLogger.TodayFileName: string;
begin
  Result := FDir + LogFilePrefix + FormatDateTime('yyyy-mm-dd', Date) + '.log';
end;

procedure TAppLogger.PurgeOld;
var
  SR: TSearchRec;
  D: TDateTime;
  DayStr: string;
  FS: TFormatSettings;
begin
  if FDir = '' then
    Exit;
  FS := DefaultFormatSettings;
  FS.DateSeparator := '-';
  FS.ShortDateFormat := 'yyyy-mm-dd';
  if FindFirst(FDir + LogFilePrefix + '*.log', faAnyFile, SR) = 0 then
  try
    repeat
      DayStr := Copy(SR.Name, Length(LogFilePrefix) + 1, 10);
      if TryStrToDate(DayStr, D, FS) and (Date - D > RetentionDays) then
        DeleteFile(FDir + SR.Name);
    until FindNext(SR) <> 0;
  finally
    FindClose(SR);
  end;
end;

procedure TAppLogger.WriteToFile(const Line: string);
var
  F: TextFile;
  Day, FN: string;
begin
  if FDir = '' then
    Exit;
  try
    Day := FormatDateTime('yyyy-mm-dd', Date);
    if Day <> FLastDay then
    begin
      { nuevo día (o primer uso): crear la carpeta y limpiar los antiguos }
      FLastDay := Day;
      ForceDirectories(FDir);
      PurgeOld;
    end;
    FN := TodayFileName;
    AssignFile(F, FN);
    if FileExists(FN) then
      Append(F)
    else
      Rewrite(F);
    try
      WriteLn(F, Line);
    finally
      CloseFile(F);
    end;
  except
    { el registro nunca debe tumbar la aplicación }
  end;
end;

procedure TAppLogger.Log(Level: TLogLevel; const Source, Msg: string);
var
  Line: string;
begin
  if Level < FLevel then
    Exit;
  Line := '[' + FormatDateTime('dd"/"mm"/"yyyy hh:nn:ss', Now) + '] ' + LogLevelTags[Level] + ' ';
  if Source <> '' then
    Line := Line + '[' + Source + '] ';
  Line := Line + Msg;
  if FToFile then
    WriteToFile(Line);
  if Assigned(FOnLine) then
    FOnLine(Line, Level);
end;

initialization
  AppLog := TAppLogger.Create;

finalization
  FreeAndNil(AppLog);

end.
