program myMarstek;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  {$IFDEF WINDOWS}Windows,{$ENDIF}
  Interfaces, Forms, SysUtils, Math,
  SysPlatform, Lang, Logger, AppSettings, MarstekApi, History, MkGauge, BatteryView,
  HistoryForm, ControlDlg, HelpDlg, OptionsDlg, LogViewer, MainUnit;

{$R *.res}

procedure WriteCrashLog(E: Exception);
var
  F: TextFile;
  I: Integer;
begin
  try
    ForceDirectories(ConfigDir);
    AssignFile(F, ConfigDir + 'crash.log');
    Rewrite(F);
    WriteLn(F, FormatDateTime('yyyy-mm-dd hh:nn:ss', Now), ' ', E.ClassName, ': ', E.Message);
    WriteLn(F, BackTraceStrFunc(ExceptAddr));
    for I := 0 to ExceptFrameCount - 1 do
      WriteLn(F, BackTraceStrFunc(ExceptFrames[I]));
    CloseFile(F);
  except
  end;
end;

function HasRestartParam: Boolean;
var
  K: Integer;
begin
  for K := 1 to ParamCount do
    if SameText(ParamStr(K), '--restart') then
      Exit(True);
  Result := False;
end;

procedure UnhandledExcept(Obj: TObject; Addr: CodePointer; FrameCount: Longint; Frame: PCodePointer);
var
  F: TextFile;
  I: Integer;
begin
  try
    AssignFile(F, ConfigDir + 'crash.log');
    if FileExists(ConfigDir + 'crash.log') then Append(F) else Rewrite(F);
    Write(F, FormatDateTime('yyyy-mm-dd hh:nn:ss', Now), ' UNHANDLED thread=', GetCurrentThreadId, ' ');
    if Obj is Exception then
      WriteLn(F, Exception(Obj).ClassName, ': ', Exception(Obj).Message)
    else if Obj <> nil then
      WriteLn(F, Obj.ClassName)
    else
      WriteLn(F, 'nil');
    WriteLn(F, BackTraceStrFunc(Addr));
    for I := 0 to FrameCount - 1 do
      WriteLn(F, BackTraceStrFunc(Frame[I]));
    CloseFile(F);
  except
  end;
end;

begin
  ExceptProc := @UnhandledExcept;
  SetLanguage(ReadLanguageSetting);
  TranslateLCLDialogs;
  { una sola instancia por usuario; --restart: esperar (hasta 15 s) a que la anterior termine }
  if not AcquireSingleInstance(IfThen(HasRestartParam, 15, 0)) then
  begin
    { pedir a la instancia en marcha que muestre su ventana }
    {$IFDEF WINDOWS}
    if not SignalRunningInstance then
      MessageBoxW(0, PWideChar(UTF8Decode(Tr('myMarstek ya se está ejecutando (mire en la bandeja del sistema).'))),
        'myMarstek', MB_OK or MB_ICONINFORMATION);
    {$ELSE}
    SignalRunningInstance;
    {$ENDIF}
    Exit;
  end;

  { se usa NaN como "sin dato": desactivar excepciones de coma flotante }
  SetExceptionMask([exInvalidOp, exDenormalized, exZeroDivide, exOverflow, exUnderflow, exPrecision]);
  RequireDerivedFormResource := False;
  Application.Title := 'myMarstek';
  Application.Scaled := True;
  Application.Initialize;
  try
    Application.CreateForm(TMainForm, MainForm);
  except
    on E: Exception do
    begin
      WriteCrashLog(E);
      {$IFDEF WINDOWS}
      MessageBoxW(0, PWideChar(UTF8Decode(Format(Tr('Error al iniciar myMarstek: %s'), [E.Message]))), 'myMarstek',
        MB_OK or MB_ICONERROR);
      {$ELSE}
      Application.MessageBox(PChar(Format(Tr('Error al iniciar myMarstek: %s'), [E.Message])), 'myMarstek', 16 { MB_ICONERROR });
      {$ENDIF}
      Exit;
    end;
  end;
  if MainForm.StartHidden then
    Application.ShowMainForm := False;
  {$IFDEF MYMARSTEK_DEBUG}
  Application.CaptureExceptions := False;
  {$ENDIF}
  try
    Application.Run;
  except
    on E: Exception do
    begin
      WriteCrashLog(E);
      raise;
    end;
  end;

  ReleaseSingleInstance;
end.
