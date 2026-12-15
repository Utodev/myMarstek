unit MainUnit;

{ Ventana principal: una pestaña por batería, registro de eventos, icono en la
  bandeja del sistema con la carga, avisos y órdenes de cambio de modo. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, Contnrs, Forms, Controls, Graphics, Menus, ComCtrls,
  StdCtrls, ExtCtrls, Dialogs, LCLType, LMessages, IntfGraphics, FPImage, GraphType,
  AppSettings, Logger, MarstekApi, BatteryView, OptionsDlg, Lang, LogViewer;

type
  { TBatRuntime }

  TBatRuntime = class
  public
    Config: TBatteryConfig;
    Thread: TMarstekThread;
    Tab: TTabSheet;
    View: TBatteryView;
    State: TMkState;
    { avisos ya dados (para no repetirlos) }
    LowNotified, FullNotified, OfflineNotified: Boolean;
    LastMode: string;
    destructor Destroy; override;
  end;

  { TMainForm }

  TMainForm = class(TForm)
  private
    FSettings: TSettings;
    FRuntimes: TObjectList;
    Pages: TPageControl;
    LblEmpty: TLabel;
    CmbLog: TComboBox;
    Tray: TTrayIcon;
    TrayMenu: TPopupMenu;
    TabImages: TImageList;
    PollTimer: TTimer;
    FQuitting: Boolean;
    FTrayKey: string;
    FFirstRun: Boolean;
    FPurgeDay: TDateTime;
    FStartTick: QWord;
    FSnapshotDone: Boolean;
    procedure TakeSnapshot;
    procedure MnuHistoryAsync(Data: PtrInt);
    procedure SaveWindowBounds;
    procedure BuildMenu;
    procedure BuildTray;
    procedure BuildTabImages;
    function AddItem(AParent: TMenuItem; const ACaption: string; Handler: TNotifyEvent;
      AShortcut: TShortCut = 0): TMenuItem;
    function FindRuntime(const Id: string): TBatRuntime;
    function Runtime(I: Integer): TBatRuntime;
    function CurrentRuntime: TBatRuntime;
    procedure StartConn(RT: TBatRuntime);
    procedure StopConn(RT: TBatRuntime);
    procedure SyncRuntimes;
    procedure ApplyGlobalSettings;
    procedure UpdateTab(RT: TBatRuntime);
    procedure UpdateTray;
    procedure CheckNotifications(RT: TBatRuntime);
    procedure PurgeHistoryIfNeeded;
    procedure LogLine(const Line: string; Level: TLogLevel);
    procedure TimerTick(Sender: TObject);
    procedure ProcessThreadEvents;
    procedure OptionsApply(Sender: TObject);
    procedure MnuExit(Sender: TObject);
    procedure MnuOptions(Sender: TObject);
    procedure MnuConnectAll(Sender: TObject);
    procedure MnuDisconnectAll(Sender: TObject);
    procedure MnuRefresh(Sender: TObject);
    procedure MnuSetMode(Sender: TObject);
    procedure ViewCommand(Sender: TBatteryView; const ParamsJson, OrderLabel: string);
    procedure ViewMoreModes(Sender: TObject);
    procedure OpenModeDialog(RT: TBatRuntime; Preselect: Integer);
    function RuntimeOfView(V: TBatteryView): TBatRuntime;
    procedure MnuShowRaw(Sender: TObject);
    procedure MnuHistory(Sender: TObject);
    procedure MnuAbout(Sender: TObject);
    procedure MnuApiHelp(Sender: TObject);
    procedure MnuApiHelpAsync(Data: PtrInt);
    procedure MnuShow(Sender: TObject);
    procedure TrayClick(Sender: TObject);
    procedure AppMinimize(Sender: TObject);
    procedure FormCloseQueryHandler(Sender: TObject; var CanClose: Boolean);
    procedure FormShowHandler(Sender: TObject);
    procedure MnuOptionsAsync(Data: PtrInt);
    procedure RestartAsync(Data: PtrInt);
    procedure MnuViewLog(Sender: TObject);
    procedure MnuViewLogAsync(Data: PtrInt);
    procedure FitWindow;
    procedure FitWindowAsync(Data: PtrInt);
    procedure Notify(const ATitle, AText: string; AFlags: TBalloonFlags);
    procedure AppQueryEndSession(var Cancel: Boolean);
    procedure AppException(Sender: TObject; E: Exception);
  protected
    {$IFDEF WINDOWS}
    procedure WndProc(var TheMessage: TLMessage); override;
    {$ENDIF}
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure ShowFromTray;
    function StartHidden: Boolean;
  end;

var
  MainForm: TMainForm;

implementation

uses
  LCLIntf, FileInfo, SysPlatform, History, HistoryForm, ControlDlg, HelpDlg{$IFDEF WINDOWS}, Windows{$ENDIF};

const
  IMG_GRAY = 0;
  IMG_BLUE = 1;
  IMG_GREEN = 2;
  IMG_ORANGE = 3;
  IMG_RED = 4;
  IMG_YELLOW = 5;
  StateColors: array[0..5] of TColor = (TColor($A0A0A0), TColor($D08030), TColor($32A028),
    TColor($1E8CF0), TColor($2020E0), TColor($00C8E6));

{ TBatRuntime }

destructor TBatRuntime.Destroy;
begin
  if Thread <> nil then
  begin
    Thread.RequestStop;
    Thread.WaitFor;
    FreeAndNil(Thread);
  end;
  FreeAndNil(Tab);  { libera también la vista (y guarda el minuto pendiente del historial) }
  inherited Destroy;
end;

{ TMainForm }

constructor TMainForm.Create(AOwner: TComponent);
begin
  inherited CreateNew(AOwner, 0);
  Caption := 'myMarstek - ' + Tr('Baterías Marstek');
  Position := poScreenCenter;
  Width := S96(860);
  Height := S96(500);
  OnCloseQuery := @FormCloseQueryHandler;
  OnShow := @FormShowHandler;

  FRuntimes := TObjectList.Create(True);
  FSettings := TSettings.Create;
  FFirstRun := not FileExists(ConfigFileName);
  if not FFirstRun then
    try
      FSettings.LoadFromFile(ConfigFileName);
    except
      on E: Exception do
        MessageDlg('myMarstek', Format(Tr('No se pudo leer la configuración: %s'), [E.Message]), mtError, [mbOK], 0);
    end;

  { el tamaño de la ventana se ajusta siempre a los gráficos (FitWindow): del INI solo la posición }
  BorderIcons := BorderIcons - [biMaximize];
  if (FSettings.WinWidth > 0) and (FSettings.WinHeight > 0) then
  begin
    Position := poDesigned;
    SetBounds(FSettings.WinLeft, FSettings.WinTop, Width, Height);
    if (Left + 100 > Screen.DesktopLeft + Screen.DesktopWidth) or (Left + Width < Screen.DesktopLeft + 100) or
      (Top < Screen.DesktopTop) or (Top + 50 > Screen.DesktopTop + Screen.DesktopHeight) then
      Position := poScreenCenter;
  end;

  BuildTabImages;
  BuildMenu;

  CmbLog := TComboBox.Create(Self);
  CmbLog.Parent := Self;
  CmbLog.Style := csDropDownList;
  CmbLog.Align := alBottom;
  CmbLog.BorderSpacing.Around := S96(4);
  CmbLog.DropDownCount := 20;

  Pages := TPageControl.Create(Self);
  Pages.Parent := Self;
  Pages.Align := alClient;
  Pages.Images := TabImages;
  Pages.BorderSpacing.Around := S96(4);

  { en el formulario, no en Pages: GTK/Cocoa no admiten hijos de TPageControl que no sean pestañas }
  LblEmpty := TLabel.Create(Self);
  LblEmpty.Parent := Self;
  LblEmpty.Visible := False;
  LblEmpty.Align := alClient;
  LblEmpty.Alignment := taCenter;
  LblEmpty.Layout := tlCenter;
  LblEmpty.Caption := Tr('No hay baterías configuradas.') + LineEnding +
    Tr('Añada una en Configuración > Opciones.');

  BuildTray;

  AppLog.OnLine := @LogLine;
  Application.OnMinimize := @AppMinimize;
  Application.OnQueryEndSession := @AppQueryEndSession;
  Application.OnException := @AppException;
  ApplyGlobalSettings;
  AppLog.Log(llNotice, '', Tr('myMarstek iniciado'));
  SyncRuntimes;
  PurgeHistoryIfNeeded;

  FStartTick := GetTickCount64;
  PollTimer := TTimer.Create(Self);
  PollTimer.Interval := 200;
  PollTimer.OnTimer := @TimerTick;
end;

destructor TMainForm.Destroy;
begin
  if PollTimer <> nil then
    PollTimer.Enabled := False;
  AppLog.OnLine := nil;
  FRuntimes.Free;   { detiene los hilos }
  FSettings.Free;
  inherited Destroy;
end;

function TMainForm.AddItem(AParent: TMenuItem; const ACaption: string; Handler: TNotifyEvent;
  AShortcut: TShortCut): TMenuItem;
begin
  Result := TMenuItem.Create(Self);
  Result.Caption := ACaption;
  Result.OnClick := Handler;
  Result.ShortCut := AShortcut;
  AParent.Add(Result);
end;

procedure TMainForm.BuildMenu;
var
  M: TMainMenu;
  MI: TMenuItem;
begin
  M := TMainMenu.Create(Self);
  Menu := M;

  MI := TMenuItem.Create(Self);
  MI.Caption := Tr('&Archivo');
  M.Items.Add(MI);
  AddItem(MI, Tr('&Historial...'), @MnuHistory, ShortCut(VK_H, [ssCtrl]));
  AddItem(MI, Tr('&Ver registro...'), @MnuViewLog, ShortCut(VK_L, [ssCtrl]));
  AddItem(MI, '-', nil);
  AddItem(MI, Tr('&Salir'), @MnuExit, ShortCut(VK_Q, [ssCtrl]));

  MI := TMenuItem.Create(Self);
  MI.Caption := Tr('&Batería');
  M.Items.Add(MI);
  AddItem(MI, Tr('&Actualizar ahora'), @MnuRefresh, ShortCut(VK_F5, []));
  AddItem(MI, Tr('&Cambiar modo...'), @MnuSetMode, ShortCut(VK_M, [ssCtrl]));
  AddItem(MI, '-', nil);
  AddItem(MI, Tr('C&onsultar todas'), @MnuConnectAll);
  AddItem(MI, Tr('&Detener todas'), @MnuDisconnectAll);
  AddItem(MI, '-', nil);
  AddItem(MI, Tr('Ver &respuestas de la actual...'), @MnuShowRaw);

  MI := TMenuItem.Create(Self);
  MI.Caption := Tr('C&onfiguración');
  M.Items.Add(MI);
  AddItem(MI, Tr('&Opciones...'), @MnuOptions, ShortCut(VK_O, [ssCtrl]));

  MI := TMenuItem.Create(Self);
  MI.Caption := Tr('A&yuda');
  M.Items.Add(MI);
  AddItem(MI, Tr('Cómo activar la &API local...'), @MnuApiHelp);
  AddItem(MI, '-', nil);
  AddItem(MI, Tr('&Acerca de...'), @MnuAbout);
end;

procedure TMainForm.BuildTabImages;
var
  I, Sz: Integer;
  B: Graphics.TBitmap;
begin
  Sz := S96(12);
  TabImages := TImageList.Create(Self);
  TabImages.Width := Sz;
  TabImages.Height := Sz;
  for I := 0 to High(StateColors) do
  begin
    B := Graphics.TBitmap.Create;
    try
      B.SetSize(Sz, Sz);
      B.Canvas.Brush.Color := clFuchsia;
      B.Canvas.FillRect(0, 0, Sz, Sz);
      B.Canvas.Brush.Color := StateColors[I];
      B.Canvas.Pen.Color := TColor($505050);
      B.Canvas.Ellipse(1, 1, Sz - 1, Sz - 1);
      TabImages.AddMasked(B, clFuchsia);
    finally
      B.Free;
    end;
  end;
end;

procedure TMainForm.BuildTray;
begin
  TrayMenu := TPopupMenu.Create(Self);
  AddItem(TrayMenu.Items, Tr('&Mostrar myMarstek'), @MnuShow).Default := True;
  AddItem(TrayMenu.Items, Tr('&Historial...'), @MnuHistory);
  AddItem(TrayMenu.Items, Tr('&Opciones...'), @MnuOptions);
  AddItem(TrayMenu.Items, '-', nil);
  AddItem(TrayMenu.Items, Tr('&Actualizar ahora'), @MnuRefresh);
  AddItem(TrayMenu.Items, Tr('&Ver registro...'), @MnuViewLog);
  AddItem(TrayMenu.Items, '-', nil);
  AddItem(TrayMenu.Items, Tr('&Salir'), @MnuExit);

  Tray := TTrayIcon.Create(Self);
  Tray.PopUpMenu := TrayMenu;
  Tray.OnClick := @TrayClick;
  Tray.Hint := 'myMarstek';
  Tray.BalloonTitle := 'myMarstek';
  UpdateTray;
  Tray.Visible := True;
end;

{ ---- baterías ---- }

function TMainForm.Runtime(I: Integer): TBatRuntime;
begin
  Result := TBatRuntime(FRuntimes[I]);
end;

function TMainForm.FindRuntime(const Id: string): TBatRuntime;
var
  I: Integer;
begin
  for I := 0 to FRuntimes.Count - 1 do
    if Runtime(I).Config.Id = Id then
      Exit(Runtime(I));
  Result := nil;
end;

function TMainForm.CurrentRuntime: TBatRuntime;
var
  I: Integer;
begin
  for I := 0 to FRuntimes.Count - 1 do
    if Runtime(I).Tab = Pages.ActivePage then
      Exit(Runtime(I));
  Result := nil;
end;

procedure TMainForm.StartConn(RT: TBatRuntime);
var
  P: TMkConnParams;
begin
  if (RT.Thread <> nil) or (RT.Config.Host = '') then
    Exit;
  P.Host := RT.Config.Host;
  P.Port := RT.Config.Port;
  P.PollMs := Max(MinPollInterval, RT.Config.PollInterval) * 1000;
  RT.State := msConnecting;
  RT.View.SetState(msConnecting);
  RT.Thread := TMarstekThread.Create(P);
  UpdateTab(RT);
end;

procedure TMainForm.StopConn(RT: TBatRuntime);
var
  Ev: TMkEventArray;
begin
  if RT.Thread = nil then
    Exit;
  RT.Thread.RequestStop;
  RT.Thread.WaitFor;
  RT.Thread.FetchEvents(Ev);  { se descartan }
  FreeAndNil(RT.Thread);
  RT.State := msStopped;
  RT.View.SetState(msStopped);
  AppLog.Log(llNotice, RT.Config.DisplayName, Tr('Consulta detenida'));
  UpdateTab(RT);
end;

procedure TMainForm.SyncRuntimes;
var
  I: Integer;
  C: TBatteryConfig;
  RT: TBatRuntime;
begin
  for I := FRuntimes.Count - 1 downto 0 do
    if FSettings.FindById(Runtime(I).Config.Id) = nil then
    begin
      AppLog.Log(llNotice, Runtime(I).Config.DisplayName, Tr('Batería eliminada'));
      FRuntimes.Delete(I);
    end;

  for I := 0 to FSettings.Count - 1 do
  begin
    C := FSettings[I];
    RT := FindRuntime(C.Id);
    if RT = nil then
    begin
      RT := TBatRuntime.Create;
      RT.Config := C;
      RT.Tab := Pages.AddTabSheet;
      RT.View := TBatteryView.CreateView(RT.Tab, C);
      RT.View.Parent := RT.Tab;
      RT.View.Align := alClient;
      RT.View.Recorder.Enabled := FSettings.HistoryEnabled;
      RT.View.OnCommand := @ViewCommand;
      RT.View.OnMoreModes := @ViewMoreModes;
      RT.State := msStopped;
      FRuntimes.Add(RT);
      if C.Enabled then
        StartConn(RT);
    end
    else
    begin
      if not RT.Config.SameConnection(C) then
      begin
        StopConn(RT);
        RT.Config := C;
        RT.View.SetConfig(C);
        if C.Enabled then
          StartConn(RT);
      end
      else
      begin
        RT.Config := C;
        RT.View.SetConfig(C);
      end;
      RT.View.Recorder.Enabled := FSettings.HistoryEnabled;
    end;
    RT.Tab.PageIndex := I;
    UpdateTab(RT);
  end;
  Pages.Visible := FSettings.Count > 0;
  LblEmpty.Visible := not Pages.Visible;
  UpdateTray;
  if HandleAllocated then
    Application.QueueAsyncCall(@FitWindowAsync, 0);
end;

procedure TMainForm.ApplyGlobalSettings;
begin
  AppLog.Level := FSettings.LogLevel;
  AppLog.Dir := LogDir;
  AppLog.ToFile := FSettings.LogToFile;
  try
    SetAutoStart(FSettings.StartWithSession);
  except
    on E: Exception do
      {$IFDEF WINDOWS}
      AppLog.Log(llWarning, '', Format(Tr('No se pudo configurar el inicio con Windows: %s'), [E.Message]));
      {$ELSE}
      AppLog.Log(llWarning, '', Format(Tr('No se pudo configurar el inicio con la sesión: %s'), [E.Message]));
      {$ENDIF}
  end;
end;

procedure TMainForm.UpdateTab(RT: TBatRuntime);
var
  Img: Integer;
begin
  case RT.State of
    msConnecting: Img := IMG_YELLOW;
    msDisconnected: Img := IMG_RED;
    msConnected:
      case RT.View.Flow of
        fsCharging: Img := IMG_GREEN;
        fsDischarging: Img := IMG_ORANGE;
      else
        Img := IMG_BLUE;
      end;
  else
    Img := IMG_GRAY;
  end;
  if RT.Tab.ImageIndex <> Img then
    RT.Tab.ImageIndex := Img;
  if RT.Tab.Caption <> RT.Config.DisplayName then
    RT.Tab.Caption := RT.Config.DisplayName;
end;

procedure TMainForm.PurgeHistoryIfNeeded;
var
  I: Integer;
begin
  if FPurgeDay = Date then
    Exit;
  FPurgeDay := Date;
  if FSettings.HistoryDays > 0 then
    for I := 0 to FSettings.Count - 1 do
      PurgeHistory(FSettings[I].Id, FSettings.HistoryDays);
end;

{ ---- icono de bandeja: pila con el nivel de carga ---- }

function MakeTrayIcon(Col: TColor; FillPct: Double): TIcon;
var
  Img: TLazIntfImage;
  B: Graphics.TBitmap;
  Dark, Body, Lvl: TFPColor;
  FillTop: Integer;

  procedure FillR(X1, Y1, X2, Y2: Integer; const C: TFPColor);
  var
    X, Y: Integer;
  begin
    for Y := Max(0, Y1) to Min(31, Y2) do
      for X := Max(0, X1) to Min(31, X2) do
        Img.Colors[X, Y] := C;
  end;

begin
  Img := TLazIntfImage.Create(32, 32, [riqfRGB, riqfAlpha]);
  B := Graphics.TBitmap.Create;
  try
    Img.CreateData;
    Img.FillPixels(colTransparent);
    Dark := FPColor($3000, $3000, $3000, $FFFF);
    Body := FPColor($FFFF, $FFFF, $FFFF, $FFFF);
    Lvl := TColorToFPColor(ColorToRGB(Col));
    Lvl.Alpha := $FFFF;
    { pila horizontal: cuerpo y borne a la derecha }
    FillR(0, 6, 28, 26, Dark);
    FillR(28, 11, 31, 21, Dark);
    FillR(3, 9, 25, 23, Body);
    if IsNan(FillPct) then
      FillPct := 100;
    FillPct := EnsureRange(FillPct, 0, 100);
    FillTop := 3 + Round(22 * FillPct / 100);
    if FillPct > 0 then
      FillR(3, 9, FillTop, 23, Lvl);
    B.LoadFromIntfImage(Img);
    Result := TIcon.Create;
    Result.Assign(B);
  finally
    B.Free;
    Img.Free;
  end;
end;

procedure TMainForm.UpdateTray;
var
  I, Lvl: Integer;
  RT: TBatRuntime;
  SumStored, SumCap, Pct, St, Cp: Double;
  TipText, Key: string;
  Ico: TIcon;
  AnyOnline, AnyOffline, AnyLow: Boolean;
begin
  if Tray = nil then
    Exit;
  Lvl := IMG_GRAY;
  SumStored := 0;
  SumCap := 0;
  AnyOnline := False;
  AnyOffline := False;
  AnyLow := False;
  TipText := 'myMarstek';
  for I := 0 to FRuntimes.Count - 1 do
  begin
    RT := Runtime(I);
    TipText := TipText + LineEnding + RT.View.Summary;
    if (RT.State = msConnected) and RT.View.HasData then
    begin
      AnyOnline := True;
      St := RT.View.StoredWh;
      Cp := RT.View.CapacityWh;
      if not IsNan(St) and not IsNan(Cp) and (Cp > 0) then
      begin
        SumStored := SumStored + St;
        SumCap := SumCap + Cp;
      end;
      if not IsNan(RT.View.Data.Soc) and (RT.View.Data.Soc < FSettings.LowSocPct) then
        AnyLow := True;
      case RT.View.Flow of
        fsCharging: Lvl := IMG_GREEN;
        fsDischarging: if Lvl <> IMG_GREEN then Lvl := IMG_ORANGE;
        fsIdle: if Lvl = IMG_GRAY then Lvl := IMG_BLUE;
      end;
    end
    else if RT.State = msDisconnected then
      AnyOffline := True;
  end;
  if AnyLow then
    Lvl := IMG_RED;
  if not AnyOnline and AnyOffline then
    Lvl := IMG_GRAY;
  if Length(TipText) > 127 then
    TipText := Copy(TipText, 1, 124) + '...';
  Tray.Hint := TipText;

  if SumCap > 0 then
    Pct := SumStored / SumCap * 100
  else
    Pct := NaN;
  if IsNan(Pct) then
    Key := IntToStr(Lvl) + '/-'
  else
    Key := IntToStr(Lvl) + '/' + IntToStr(Round(Pct / 10));
  if Key = FTrayKey then
    Exit;
  FTrayKey := Key;
  if IsNan(Pct) then
    Ico := MakeTrayIcon(StateColors[Lvl], NaN)
  else
    Ico := MakeTrayIcon(StateColors[Lvl], Round(Pct / 10) * 10);
  try
    Tray.Icon.Assign(Ico);
  finally
    Ico.Free;
  end;
  if Tray.Visible then
    Tray.InternalUpdate;
end;

{ ---- ciclo principal ---- }

procedure TMainForm.TimerTick(Sender: TObject);
begin
  try
    { Unix: otra instancia pidió mostrar la ventana (en Windows llega como mensaje) }
    if ShowRequested then
      ShowFromTray;
    ProcessThreadEvents;
    PurgeHistoryIfNeeded;
    if not FSnapshotDone and Application.HasOption('snapshot') and (GetTickCount64 - FStartTick > 40000) then
      TakeSnapshot;
  except
    on E: Exception do
      AppException(Self, E);
  end;
end;

{ parámetro de prueba --snapshot=archivo.png: a los 40 s guarda la imagen de cada
  ventana visible (archivo.png, archivo-1.png...) }
procedure TMainForm.TakeSnapshot;
var
  I, N: Integer;
  B: Graphics.TBitmap;
  P: TPortableNetworkGraphic;
  FN: string;
  {$IFDEF WINDOWS}
  DC: HDC;
  Full: Graphics.TBitmap;
  R: TRect;
  {$ENDIF}
begin
  FSnapshotDone := True;
  N := 0;
  for I := 0 to Screen.FormCount - 1 do
    if Screen.Forms[I].Visible then
    begin
      FN := Application.GetOptionValue('snapshot');
      if N > 0 then
        FN := ChangeFileExt(FN, '') + '-' + IntToStr(N) + '.png';
      {$IFDEF WINDOWS}
      { en Windows GetFormImage no dibuja los controles gráficos (relojes, botones):
        se copia de la pantalla la zona de la ventana, traída antes al frente }
      Screen.Forms[I].BringToFront;
      Application.ProcessMessages;
      Sleep(300);
      Application.ProcessMessages;
      B := Graphics.TBitmap.Create;
      B.PixelFormat := pf24bit;
      B.SetSize(Screen.Forms[I].Width, Screen.Forms[I].Height);
      Full := Graphics.TBitmap.Create;
      DC := GetDC(0);
      try
        Full.LoadFromDevice(DC);
        R := Screen.Forms[I].BoundsRect;
        B.Canvas.CopyRect(Classes.Rect(0, 0, B.Width, B.Height), Full.Canvas, R);
      finally
        ReleaseDC(0, DC);
        Full.Free;
      end;
      {$ELSE}
      B := Screen.Forms[I].GetFormImage;
      {$ENDIF}
      P := TPortableNetworkGraphic.Create;
      try
        P.Assign(B);
        P.SaveToFile(FN);
      finally
        P.Free;
        B.Free;
      end;
      Inc(N);
    end;
end;

procedure TMainForm.MnuHistoryAsync(Data: PtrInt);
begin
  MnuHistory(nil);
end;

procedure TMainForm.CheckNotifications(RT: TBatRuntime);
var
  Soc: Double;
  BName, M: string;
begin
  BName := RT.Config.DisplayName;
  Soc := RT.View.Data.Soc;
  if not IsNan(Soc) then
  begin
    if Soc < FSettings.LowSocPct then
    begin
      if not RT.LowNotified then
      begin
        RT.LowNotified := True;
        AppLog.Log(llWarning, BName, Format(Tr('Carga baja: %.0f %%'), [Soc]));
        if FSettings.NotifyLowSoc then
          Notify(Tr('Carga baja'), Format(Tr('%s: carga al %.0f %%'), [BName, Soc]), bfWarning);
      end;
    end
    else if Soc >= FSettings.LowSocPct + 5 then
      RT.LowNotified := False;
    if Soc >= 100 then
    begin
      if not RT.FullNotified then
      begin
        RT.FullNotified := True;
        AppLog.Log(llNotice, BName, Tr('Batería llena'));
        if FSettings.NotifyFull then
          Notify(Tr('Batería llena'), Format(Tr('%s: carga al 100 %%'), [Name]), bfInfo);
      end;
    end
    else if Soc <= 95 then
      RT.FullNotified := False;
  end;
  M := RT.View.Data.Mode;
  if (M <> '') and (M <> RT.LastMode) then
  begin
    if RT.LastMode <> '' then
    begin
      AppLog.Log(llNotice, BName, Format(Tr('Modo cambiado: %s → %s'), [ModeName(RT.LastMode), ModeName(M)]));
      if FSettings.NotifyMode then
        Notify(Tr('Cambio de modo'), Format(Tr('%s: modo %s'), [BName, ModeName(M)]), bfInfo);
    end;
    RT.LastMode := M;
  end;
end;

procedure TMainForm.ProcessThreadEvents;
var
  I, J: Integer;
  RT: TBatRuntime;
  Ev: TMkEventArray;
  AnyChange: Boolean;
begin
  AnyChange := False;
  for I := 0 to FRuntimes.Count - 1 do
  begin
    RT := Runtime(I);
    if (RT.Thread = nil) or not RT.Thread.FetchEvents(Ev) then
      Continue;
    AnyChange := True;
    for J := 0 to High(Ev) do
      case Ev[J].Kind of
        ekLog:
          AppLog.Log(Ev[J].Level, RT.Config.DisplayName, Ev[J].Text);
        ekState:
          if Ev[J].State <> msStopped then
          begin
            RT.State := Ev[J].State;
            RT.View.SetState(RT.State);
            if RT.State = msDisconnected then
            begin
              if not RT.OfflineNotified and FSettings.NotifyOffline then
                Notify(Tr('Batería sin respuesta'), Format(Tr('%s no responde'), [RT.Config.DisplayName]), bfWarning);
              RT.OfflineNotified := True;
            end
            else if RT.State = msConnected then
            begin
              if RT.OfflineNotified and FSettings.NotifyOffline then
                Notify(Tr('Batería conectada'), Format(Tr('%s vuelve a responder'), [RT.Config.DisplayName]), bfInfo);
              RT.OfflineNotified := False;
            end;
          end;
        ekData:
          begin
            RT.State := msConnected;
            RT.View.UpdateData(Ev[J].Data);
            CheckNotifications(RT);
          end;
        ekCommand:
          if Ev[J].Ok then
            Notify('myMarstek', Format(Tr('%s: orden aceptada (%s)'), [RT.Config.DisplayName, Ev[J].Text]), bfInfo)
          else
            Notify('myMarstek', Format(Tr('%s: la orden no se confirmó (%s)'), [RT.Config.DisplayName, Ev[J].Text]),
              bfError);
      end;
    UpdateTab(RT);
  end;
  if AnyChange then
    UpdateTray;
end;

{ ---- registro ---- }

procedure TMainForm.LogLine(const Line: string; Level: TLogLevel);
begin
  if CmbLog = nil then
    Exit;
  CmbLog.Items.Insert(0, Line);
  while CmbLog.Items.Count > 300 do
    CmbLog.Items.Delete(CmbLog.Items.Count - 1);
  CmbLog.ItemIndex := 0;
end;

{ ---- opciones ---- }

procedure TMainForm.OptionsApply(Sender: TObject);
var
  NewS, Old: TSettings;
  LangChanged: Boolean;
begin
  NewS := TOptionsForm(Sender).Work.Clone;
  LangChanged := not SameText(NewS.Language, FSettings.Language);
  Old := FSettings;
  FSettings := NewS;
  try
    SyncRuntimes;   { reasigna las referencias a la nueva configuración }
  finally
    Old.Free;
  end;
  ApplyGlobalSettings;
  try
    FSettings.SaveToFile(ConfigFileName);
    AppLog.Log(llNotice, '', Tr('Configuración guardada'));
  except
    on E: Exception do
      AppLog.Log(llError, '', Format(Tr('No se pudo guardar la configuración: %s'), [E.Message]));
  end;
  FPurgeDay := 0;
  PurgeHistoryIfNeeded;
  if LangChanged then
  begin
    SetLanguage(FSettings.Language);
    TranslateLCLDialogs;
    if MessageDlg('myMarstek', Tr('El idioma se aplicará al reiniciar myMarstek. ¿Reiniciar ahora?'),
      mtConfirmation, [mbYes, mbNo], 0) = mrYes then
      Application.QueueAsyncCall(@RestartAsync, 0);
  end;
end;

procedure TMainForm.MnuViewLog(Sender: TObject);
begin
  if not Visible then
    ShowFromTray;
  ShowLogViewer;
end;

procedure TMainForm.MnuViewLogAsync(Data: PtrInt);
begin
  ShowLogViewer;
end;

procedure TMainForm.FitWindow;
var
  I, DW, DH, Pass: Integer;
  V: TBatteryView;
begin
  V := nil;
  for I := 0 to FRuntimes.Count - 1 do
    if Assigned(Runtime(I).View) then
    begin
      V := Runtime(I).View;
      Break;
    end;
  if V = nil then
    Exit;
  for Pass := 1 to 2 do
  begin
    V.FitDelta(DW, DH);
    if (DW = 0) and (DH = 0) then
      Break;
    Constraints.MinWidth := 0;
    Constraints.MaxWidth := 0;
    Constraints.MinHeight := 0;
    Constraints.MaxHeight := 0;
    SetBounds(Left, Top, Width + DW, Height + DH);
  end;
  Constraints.MinWidth := Width;
  Constraints.MaxWidth := Width;
  Constraints.MinHeight := Height;
  Constraints.MaxHeight := Height;
end;

procedure TMainForm.FitWindowAsync(Data: PtrInt);
begin
  FitWindow;
end;

procedure TMainForm.Notify(const ATitle, AText: string; AFlags: TBalloonFlags);
begin
  Tray.BalloonTitle := ATitle;
  Tray.BalloonHint := AText;
  Tray.BalloonFlags := AFlags;
  Tray.BalloonTimeout := 10000;
  Tray.ShowBalloonHint;
end;

procedure TMainForm.RestartAsync(Data: PtrInt);
begin
  if LaunchSelf('--restart') then
  begin
    FQuitting := True;
    Close;
  end;
end;

procedure TMainForm.MnuOptions(Sender: TObject);
var
  F: TOptionsForm;
begin
  F := TOptionsForm.CreateOptions(Self, FSettings);
  try
    F.OnApply := @OptionsApply;
    F.Pages.ActivePageIndex := EnsureRange(StrToIntDef(Application.GetOptionValue('options'), 0), 0,
      F.Pages.PageCount - 1);
    if not Visible then
      ShowFromTray;
    F.ShowModal;
  finally
    F.Free;
  end;
end;

procedure TMainForm.MnuOptionsAsync(Data: PtrInt);
begin
  MnuOptions(nil);
end;

{ ---- menús ---- }

procedure TMainForm.MnuExit(Sender: TObject);
begin
  FQuitting := True;
  Close;
end;

procedure TMainForm.MnuConnectAll(Sender: TObject);
var
  I: Integer;
begin
  for I := 0 to FRuntimes.Count - 1 do
    StartConn(Runtime(I));
end;

procedure TMainForm.MnuDisconnectAll(Sender: TObject);
var
  I: Integer;
begin
  for I := 0 to FRuntimes.Count - 1 do
    StopConn(Runtime(I));
  UpdateTray;
end;

procedure TMainForm.MnuRefresh(Sender: TObject);
var
  RT: TBatRuntime;
begin
  RT := CurrentRuntime;
  if RT = nil then
    Exit;
  if RT.Thread = nil then
    StartConn(RT)
  else
    RT.Thread.Kick;
end;

procedure TMainForm.MnuSetMode(Sender: TObject);
begin
  OpenModeDialog(CurrentRuntime, -1);
end;

function TMainForm.RuntimeOfView(V: TBatteryView): TBatRuntime;
var
  I: Integer;
begin
  for I := 0 to FRuntimes.Count - 1 do
    if TBatRuntime(FRuntimes[I]).View = V then
      Exit(TBatRuntime(FRuntimes[I]));
  Result := nil;
end;

{ botón "Manual / Pasivo..." de la barra de modo: abre el diálogo completo }
procedure TMainForm.ViewMoreModes(Sender: TObject);
var
  RT: TBatRuntime;
begin
  RT := RuntimeOfView(Sender as TBatteryView);
  if RT = nil then
    Exit;
  if LowerCase(RT.View.Data.Mode) = 'passive' then
    OpenModeDialog(RT, 3)
  else
    OpenModeDialog(RT, 2);
end;

{ botones Automático / IA de la barra de modo }
procedure TMainForm.ViewCommand(Sender: TBatteryView; const ParamsJson, OrderLabel: string);
var
  RT: TBatRuntime;
begin
  RT := RuntimeOfView(Sender);
  if RT = nil then
    Exit;
  if RT.Thread = nil then
  begin
    MessageDlg('myMarstek', Tr('La consulta de esta batería está detenida.'), mtWarning, [mbOK], 0);
    Exit;
  end;
  if MessageDlg('myMarstek', Format(Tr('¿Enviar a %s la orden: %s?'), [RT.Config.DisplayName, OrderLabel]),
    mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
    Exit;
  AppLog.Log(llNotice, RT.Config.DisplayName, Format(Tr('Orden solicitada: %s'), [OrderLabel]));
  RT.Thread.PostCommand('ES.SetMode', ParamsJson, OrderLabel);
end;

procedure TMainForm.OpenModeDialog(RT: TBatRuntime; Preselect: Integer);
var
  F: TControlForm;
begin
  if RT = nil then
    Exit;
  if RT.Thread = nil then
  begin
    MessageDlg('myMarstek', Tr('La consulta de esta batería está detenida.'), mtWarning, [mbOK], 0);
    Exit;
  end;
  F := TControlForm.CreateControl(Self, RT.Config, RT.View.Data.Mode, Preselect);
  try
    if F.ShowModal = mrOk then
    begin
      AppLog.Log(llNotice, RT.Config.DisplayName, Format(Tr('Orden solicitada: %s'), [F.OrderLabel]));
      RT.Thread.PostCommand(F.Method, F.ParamsJson, F.OrderLabel);
    end;
  finally
    F.Free;
  end;
end;

procedure TMainForm.MnuShowRaw(Sender: TObject);
var
  RT: TBatRuntime;
  F: TForm;
  M: TMemo;
begin
  RT := CurrentRuntime;
  if RT = nil then
    Exit;
  F := TForm.CreateNew(Self, 0);
  try
    F.Caption := Format(Tr('Respuestas de la batería - %s'), [RT.Config.DisplayName]);
    F.Position := poMainFormCenter;
    F.Width := S96(520);
    F.Height := S96(600);
    M := TMemo.Create(F);
    M.Parent := F;
    M.Align := alClient;
    M.ReadOnly := True;
    M.ScrollBars := ssAutoBoth;
    M.Font.Name := MonoFontName;
    if RT.Thread <> nil then
      M.Lines.Text := RT.Thread.RawText;
    if Trim(M.Lines.Text) = '' then
      M.Lines.Text := Tr('(sin datos)');
    F.ShowModal;
  finally
    F.Free;
  end;
end;

procedure TMainForm.MnuHistory(Sender: TObject);
var
  RT: TBatRuntime;
  Id: string;
begin
  if not Visible then
    ShowFromTray;
  RT := CurrentRuntime;
  if RT <> nil then
    Id := RT.Config.Id
  else
    Id := '';
  ShowHistory(FSettings, Id);
end;

procedure TMainForm.MnuApiHelp(Sender: TObject);
begin
  ShowApiHelp(Self);
end;

procedure TMainForm.MnuApiHelpAsync(Data: PtrInt);
begin
  ShowApiHelp(Self);
end;

{ Versión del producto (ProductVersion) leída de los recursos del propio ejecutable;
  se define en myMarstek.lpi (Opciones del proyecto → Información de versión). }
function AppVersion: string;
var
  FI: TFileVersionInfo;
begin
  Result := '';
  FI := TFileVersionInfo.Create(nil);
  try
    try
      FI.ReadFileInfo;
      Result := FI.VersionStrings.Values['ProductVersion'];
    except
      Result := '';
    end;
  finally
    FI.Free;
  end;
end;

procedure TMainForm.MnuAbout(Sender: TObject);
var
  Ver: string;
begin
  Ver := AppVersion;
  if Ver <> '' then
    Ver := ' ' + Format(Tr('versión %s'), [Ver]);
  MessageDlg(Tr('Acerca de myMarstek'),
    'myMarstek' + Ver + ' - ' + Tr('Monitor y control de baterías Marstek Venus') + LineEnding + LineEnding +
    Tr('Consulta una o varias baterías por su API local (UDP), muestra el estado, la energía y el historial, y permite cambiar el modo de trabajo.') +
    LineEnding + LineEnding + Format(Tr('Configuración: %s'), [ConfigFileName]), mtInformation, [mbOK], 0);
end;

{ ---- bandeja / ventana ---- }

procedure TMainForm.ShowFromTray;
begin
  Show;
  WindowState := wsNormal;
  Application.Restore;
  Application.BringToFront;
  BringToFront;
end;

procedure TMainForm.MnuShow(Sender: TObject);
begin
  ShowFromTray;
end;

procedure TMainForm.TrayClick(Sender: TObject);
begin
  if Visible and (WindowState <> wsMinimized) then
    Hide
  else
    ShowFromTray;
end;

procedure TMainForm.AppMinimize(Sender: TObject);
begin
  if FSettings.MinimizeToTray then
    Hide;
end;

procedure TMainForm.FormCloseQueryHandler(Sender: TObject; var CanClose: Boolean);
begin
  if not FQuitting and FSettings.CloseToTray and not Application.Terminated then
  begin
    CanClose := False;
    Hide;
    Exit;
  end;
  CanClose := True;
  SaveWindowBounds;
end;

function TMainForm.StartHidden: Boolean;
begin
  { con --snapshot la ventana se muestra siempre, para poder capturarla }
  Result := FSettings.StartMinimized and FSettings.MinimizeToTray and not FFirstRun and
    not Application.HasOption('snapshot');
end;

procedure TMainForm.FormShowHandler(Sender: TObject);
begin
  OnShow := nil;
  Application.QueueAsyncCall(@FitWindowAsync, 0);
  if FSettings.StartMinimized and not FSettings.MinimizeToTray and not FFirstRun and
    not Application.HasOption('snapshot') then
    WindowState := wsMinimized;
  if Application.HasOption('log') then
    Application.QueueAsyncCall(@MnuViewLogAsync, 0);
  if Application.HasOption('history') then
    Application.QueueAsyncCall(@MnuHistoryAsync, 0);
  if Application.HasOption('apihelp') then
    Application.QueueAsyncCall(@MnuApiHelpAsync, 0);
  { primera ejecución o parámetro --options: abrir las opciones }
  if FFirstRun or Application.HasOption('options') then
  begin
    FFirstRun := False;
    Application.QueueAsyncCall(@MnuOptionsAsync, 0);
  end;
end;

{$IFDEF WINDOWS}
var
  ShowMsgId: Cardinal = 0;

procedure TMainForm.WndProc(var TheMessage: TLMessage);
begin
  if ShowMsgId = 0 then
    ShowMsgId := Windows.RegisterWindowMessage(MYMARSTEK_SHOW_MSG);
  if TheMessage.Msg = ShowMsgId then
  begin
    ShowFromTray;
    TheMessage.Result := 1;
    Exit;
  end;
  inherited WndProc(TheMessage);
end;
{$ENDIF}

procedure TMainForm.SaveWindowBounds;
begin
  if WindowState = wsNormal then
  begin
    FSettings.WinLeft := Left;
    FSettings.WinTop := Top;
    FSettings.WinWidth := Width;
    FSettings.WinHeight := Height;
  end
  else
  begin
    FSettings.WinLeft := RestoredLeft;
    FSettings.WinTop := RestoredTop;
    FSettings.WinWidth := RestoredWidth;
    FSettings.WinHeight := RestoredHeight;
  end;
  try
    FSettings.SaveToFile(ConfigFileName);
  except
  end;
end;

procedure TMainForm.AppException(Sender: TObject; E: Exception);
var
  F: TextFile;
  I: Integer;
begin
  AppLog.Log(llError, '', Format(Tr('Excepción no controlada: %s'), [E.ClassName + ': ' + E.Message]));
  try
    AssignFile(F, ConfigDir + 'crash.log');
    if FileExists(ConfigDir + 'crash.log') then
      Append(F)
    else
      Rewrite(F);
    WriteLn(F, FormatDateTime('yyyy-mm-dd hh:nn:ss', Now), ' ', E.ClassName, ': ', E.Message);
    WriteLn(F, BackTraceStrFunc(ExceptAddr));
    for I := 0 to ExceptFrameCount - 1 do
      WriteLn(F, BackTraceStrFunc(ExceptFrames[I]));
    CloseFile(F);
  except
  end;
end;

procedure TMainForm.AppQueryEndSession(var Cancel: Boolean);
begin
  FQuitting := True;
  SaveWindowBounds;
end;

end.
