unit OptionsDlg;

{ Diálogo de opciones (construido en código): Baterías, Parámetros, Varios y
  Avisos/historial. Trabaja sobre una copia de la configuración; Aceptar/Aplicar
  la entregan mediante OnApply. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, StdCtrls, ExtCtrls, ComCtrls, Spin,
  Dialogs, LCLIntf, Graphics, fpjson, AppSettings, Logger, Lang;

type
  { TOptionsForm }

  TOptionsForm = class(TForm)
  private
    FWork: TSettings;
    FCur: TBatteryConfig;
    FLoading: Boolean;
    FOnApply: TNotifyEvent;
    BtnOk, BtnApply, BtnCancel: TButton;
    { baterías }
    LstBat: TListBox;
    BtnAdd, BtnDel, BtnTest: TButton;
    EdName, EdHost: TEdit;
    SpPort, SpPoll: TSpinEdit;
    CbEnabled: TCheckBox;
    PnlBatEdit: TPanel;
    { parámetros }
    LblParBat: TLabel;
    FsMaxPower, FsMeterRange, FsMinSoc, FsScale: TFloatSpinEdit;
    { varios }
    CbMinTray, CbStartMin, CbCloseTray, CbStartSession, CbLogFile: TCheckBox;
    CmbLogLevel, CmbLanguage: TComboBox;
    { avisos e historial }
    CbLowSoc, CbFull, CbOffline, CbMode, CbHistory: TCheckBox;
    SpLowSoc, SpHistDays: TSpinEdit;
    function NewPage(const ACaption: string): TTabSheet;
    function Row(AParent: TWinControl; var Y: Integer; const ACaption: string;
      Ctrl: TControl; CtrlW: Integer = 0): TControl;
    function MakeEdit(AParent: TWinControl): TEdit;
    function MakeSpin(AParent: TWinControl; AMin, AMax: Integer): TSpinEdit;
    function MakeFloat(AParent: TWinControl; AMin, AMax: Double; Dec: Integer): TFloatSpinEdit;
    function MakeCheck(AParent: TWinControl; var Y: Integer; const ACaption: string): TCheckBox;
    function Note(AParent: TWinControl; var Y: Integer; const ACaption: string): TLabel;
    procedure BuildBatteries;
    procedure BuildParams;
    procedure BuildMisc;
    procedure BuildNotify;
    procedure Changed(Sender: TObject);
    procedure BatFieldChanged(Sender: TObject);
    procedure LstBatClick(Sender: TObject);
    procedure BtnAddClick(Sender: TObject);
    procedure BtnDelClick(Sender: TObject);
    procedure BtnTestClick(Sender: TObject);
    procedure BtnOkClick(Sender: TObject);
    procedure BtnApplyClick(Sender: TObject);
    procedure BtnViewLogClick(Sender: TObject);
    procedure BtnFolderClick(Sender: TObject);
    procedure LoadBat;
    procedure SaveBat;
    procedure RefreshList;
    procedure LoadGlobal;
    procedure SaveGlobal;
    function Commit: Boolean;
  public
    Pages: TPageControl;
    constructor CreateOptions(AOwner: TComponent; Src: TSettings);
    destructor Destroy; override;
    property Work: TSettings read FWork;
    property OnApply: TNotifyEvent read FOnApply write FOnApply;
  end;

implementation

uses
  MarstekApi, BatteryView, LogViewer;

{ TOptionsForm }

constructor TOptionsForm.CreateOptions(AOwner: TComponent; Src: TSettings);
var
  P: TPanel;
begin
  inherited CreateNew(AOwner, 0);
  FWork := Src.Clone;
  Caption := Tr('Opciones');
  BorderStyle := bsDialog;
  Position := poMainFormCenter;
  ClientWidth := S96(720);
  ClientHeight := S96(420);
  ShowHint := True;

  P := TPanel.Create(Self);
  P.Parent := Self;
  P.Align := alBottom;
  P.Height := S96(44);
  P.BevelOuter := bvNone;
  P.Caption := '';

  BtnCancel := TButton.Create(Self);
  BtnCancel.Parent := P;
  BtnCancel.Caption := Tr('Cancelar');
  BtnCancel.Cancel := True;
  BtnCancel.ModalResult := mrCancel;
  BtnCancel.SetBounds(ClientWidth - S96(100), S96(9), S96(90), S96(27));

  BtnApply := TButton.Create(Self);
  BtnApply.Parent := P;
  BtnApply.Caption := Tr('Aplicar');
  BtnApply.Enabled := False;
  BtnApply.OnClick := @BtnApplyClick;
  BtnApply.SetBounds(ClientWidth - S96(196), S96(9), S96(90), S96(27));

  BtnOk := TButton.Create(Self);
  BtnOk.Parent := P;
  BtnOk.Caption := Tr('Aceptar');
  BtnOk.Default := True;
  BtnOk.OnClick := @BtnOkClick;
  BtnOk.SetBounds(ClientWidth - S96(292), S96(9), S96(90), S96(27));

  Pages := TPageControl.Create(Self);
  Pages.Parent := Self;
  Pages.Align := alClient;
  Pages.BorderSpacing.Around := S96(6);

  FLoading := True;
  try
    BuildBatteries;
    BuildParams;
    BuildMisc;
    BuildNotify;
    LoadGlobal;
    RefreshList;
    if FWork.Count > 0 then
      LstBat.ItemIndex := 0;
    LstBatClick(nil);
  finally
    FLoading := False;
  end;
  Pages.ActivePageIndex := 0;
end;

destructor TOptionsForm.Destroy;
begin
  FWork.Free;
  inherited Destroy;
end;

function TOptionsForm.NewPage(const ACaption: string): TTabSheet;
begin
  Result := Pages.AddTabSheet;
  Result.Caption := ACaption;
end;

function TOptionsForm.Row(AParent: TWinControl; var Y: Integer; const ACaption: string;
  Ctrl: TControl; CtrlW: Integer): TControl;
var
  L: TLabel;
begin
  L := TLabel.Create(Self);
  L.Parent := AParent;
  L.Caption := ACaption;
  L.Left := S96(10);
  L.Top := Y + S96(4);
  Ctrl.Parent := AParent;
  if CtrlW = 0 then
    CtrlW := AParent.ClientWidth - S96(230) - S96(12);
  Ctrl.SetBounds(S96(230), Y, CtrlW, S96(24));
  L.FocusControl := TWinControl(Ctrl);
  Inc(Y, S96(30));
  Result := Ctrl;
end;

function TOptionsForm.MakeEdit(AParent: TWinControl): TEdit;
begin
  Result := TEdit.Create(Self);
  Result.Parent := AParent;
  Result.OnChange := @BatFieldChanged;
end;

function TOptionsForm.MakeSpin(AParent: TWinControl; AMin, AMax: Integer): TSpinEdit;
begin
  Result := TSpinEdit.Create(Self);
  Result.Parent := AParent;
  Result.MinValue := AMin;
  Result.MaxValue := AMax;
  Result.OnChange := @Changed;
end;

function TOptionsForm.MakeFloat(AParent: TWinControl; AMin, AMax: Double; Dec: Integer): TFloatSpinEdit;
begin
  Result := TFloatSpinEdit.Create(Self);
  Result.Parent := AParent;
  Result.MinValue := AMin;
  Result.MaxValue := AMax;
  Result.DecimalPlaces := Dec;
  Result.Increment := 1;
  Result.OnChange := @BatFieldChanged;
end;

function TOptionsForm.MakeCheck(AParent: TWinControl; var Y: Integer;
  const ACaption: string): TCheckBox;
begin
  Result := TCheckBox.Create(Self);
  Result.Parent := AParent;
  Result.Caption := ACaption;
  Result.Left := S96(10);
  Result.Top := Y;
  Result.OnClick := @Changed;
  Inc(Y, S96(28));
end;

function TOptionsForm.Note(AParent: TWinControl; var Y: Integer; const ACaption: string): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := AParent;
  Result.AutoSize := False;
  Result.WordWrap := True;
  Result.Caption := ACaption;
  Result.Font.Color := clGrayText;
  Result.SetBounds(S96(10), Y + S96(4), S96(500), S96(48));
  Inc(Y, S96(50));
end;

procedure TOptionsForm.BuildBatteries;
var
  T: TTabSheet;
  L: TPanel;
  Y: Integer;
begin
  T := NewPage(Tr('Baterías'));

  L := TPanel.Create(Self);
  L.Parent := T;
  L.Align := alLeft;
  L.Width := S96(170);
  L.BevelOuter := bvNone;
  L.Caption := '';
  L.BorderSpacing.Around := S96(6);

  BtnTest := TButton.Create(Self);
  BtnTest.Parent := L;
  BtnTest.Caption := Tr('Probar conexión');
  BtnTest.Top := 1003;
  BtnTest.Align := alBottom;
  BtnTest.Height := S96(27);
  BtnTest.BorderSpacing.Top := S96(4);
  BtnTest.Hint := Tr('Pide el estado a la batería y muestra el modelo y la carga');
  BtnTest.OnClick := @BtnTestClick;

  BtnDel := TButton.Create(Self);
  BtnDel.Parent := L;
  BtnDel.Caption := Tr('Eliminar');
  BtnDel.Top := 1002;
  BtnDel.Align := alBottom;
  BtnDel.Height := S96(27);
  BtnDel.BorderSpacing.Top := S96(4);
  BtnDel.OnClick := @BtnDelClick;

  BtnAdd := TButton.Create(Self);
  BtnAdd.Parent := L;
  BtnAdd.Caption := Tr('Añadir');
  BtnAdd.Top := 1001;
  BtnAdd.Align := alBottom;
  BtnAdd.Height := S96(27);
  BtnAdd.BorderSpacing.Top := S96(4);
  BtnAdd.OnClick := @BtnAddClick;

  LstBat := TListBox.Create(Self);
  LstBat.Parent := L;
  LstBat.Align := alClient;
  LstBat.OnClick := @LstBatClick;

  PnlBatEdit := TPanel.Create(Self);
  PnlBatEdit.Parent := T;
  PnlBatEdit.Align := alClient;
  PnlBatEdit.BevelOuter := bvNone;
  PnlBatEdit.Caption := '';
  PnlBatEdit.Width := S96(500);
  PnlBatEdit.HandleNeeded;

  Y := S96(8);
  EdName := TEdit(Row(PnlBatEdit, Y, Tr('Nombre'), MakeEdit(PnlBatEdit), S96(230)));
  EdName.TextHint := Tr('opcional');
  EdHost := TEdit(Row(PnlBatEdit, Y, Tr('Dirección IP'), MakeEdit(PnlBatEdit), S96(230)));
  EdHost.TextHint := '192.168.1.50';
  SpPort := TSpinEdit(Row(PnlBatEdit, Y, Tr('Puerto UDP'), MakeSpin(PnlBatEdit, 1, 65535), S96(90)));
  SpPort.OnChange := @BatFieldChanged;
  SpPoll := TSpinEdit(Row(PnlBatEdit, Y, Tr('Intervalo de consulta (s)'),
    MakeSpin(PnlBatEdit, MinPollInterval, 3600), S96(90)));
  SpPoll.OnChange := @BatFieldChanged;
  SpPoll.Hint := Tr('La batería se satura si se le pregunta muy a menudo: mínimo 15 s, recomendado 30 s o más');
  CbEnabled := MakeCheck(PnlBatEdit, Y, Tr('Consultar esta batería'));
  CbEnabled.OnClick := @BatFieldChanged;
  Inc(Y, S96(6));
  Note(PnlBatEdit, Y, Tr('La API local (Open API) debe estar activada en la app de Marstek (vea Ayuda > Cómo activar la API local). Puerto por defecto: 30000.'));
end;

procedure TOptionsForm.BuildParams;
var
  T: TTabSheet;
  Y: Integer;
begin
  T := NewPage(Tr('Parámetros'));
  Y := S96(8);
  LblParBat := TLabel.Create(Self);
  LblParBat.Parent := T;
  LblParBat.Left := S96(10);
  LblParBat.Top := Y;
  LblParBat.Font.Style := [fsBold];
  Inc(Y, S96(26));

  FsMaxPower := TFloatSpinEdit(Row(T, Y, Tr('Potencia máxima de la batería (W)'), MakeFloat(T, 100, 100000, 0), S96(100)));
  FsMaxPower.Hint := Tr('Rango del reloj de potencia de la batería (Venus E: 2500 W)');
  FsMeterRange := TFloatSpinEdit(Row(T, Y, Tr('Rango del medidor de red (± W)'), MakeFloat(T, 100, 100000, 0), S96(100)));
  FsMinSoc := TFloatSpinEdit(Row(T, Y, Tr('SOC mínimo (%)'), MakeFloat(T, 0, 100, 0), S96(100)));
  FsMinSoc.Hint := Tr('Carga por debajo de la cual la batería no descarga (100 - profundidad de descarga). Se usa para la energía disponible y el tiempo restante.');
  FsScale := TFloatSpinEdit(Row(T, Y, Tr('Contadores de energía (Wh por unidad)'), MakeFloat(T, 0.001, 1000, 3), S96(100)));
  FsScale.Increment := 0.1;
  FsScale.Hint := Tr('Factor de los contadores total_grid_input/output_energy de la batería. 1 = Wh.');
  Inc(Y, S96(6));
  Note(T, Y, Tr('Los parámetros se aplican a la batería seleccionada en la pestaña Baterías.'));
end;

procedure TOptionsForm.BuildMisc;
var
  Lc: TLangCode;
  T: TTabSheet;
  Y: Integer;
  B: TButton;
begin
  T := NewPage(Tr('Varios'));
  Y := S96(10);
  CbMinTray := MakeCheck(T, Y, Tr('Minimizar a la bandeja del sistema'));
  CbStartMin := MakeCheck(T, Y, Tr('Iniciar minimizado'));
  CbCloseTray := MakeCheck(T, Y, Tr('Cerrar a la bandeja del sistema'));
  {$IFDEF WINDOWS}
  CbStartSession := MakeCheck(T, Y, Tr('Iniciar con Windows'));
  {$ELSE}
  CbStartSession := MakeCheck(T, Y, Tr('Iniciar al abrir la sesión'));
  {$ENDIF}
  CbLogFile := MakeCheck(T, Y, Tr('Guardar registro diario (se conservan 15 días)'));

  B := TButton.Create(Self);
  B.Parent := T;
  B.Caption := Tr('Ver registro');
  B.SetBounds(S96(30), Y, S96(140), S96(25));
  B.OnClick := @BtnViewLogClick;
  B := TButton.Create(Self);
  B.Parent := T;
  B.Caption := Tr('Abrir carpeta');
  B.SetBounds(S96(176), Y, S96(140), S96(25));
  B.OnClick := @BtnFolderClick;
  Inc(Y, S96(38));

  CmbLogLevel := TComboBox.Create(Self);
  CmbLogLevel.Style := csDropDownList;
  CmbLogLevel.Items.Add('Debug');
  CmbLogLevel.Items.Add('Notice');
  CmbLogLevel.Items.Add('Warning');
  CmbLogLevel.Items.Add('Error');
  CmbLogLevel.OnChange := @Changed;
  Row(T, Y, Tr('Nivel de registro'), CmbLogLevel, S96(150));

  CmbLanguage := TComboBox.Create(Self);
  CmbLanguage.Style := csDropDownList;
  CmbLanguage.Items.Add(Format(Tr('Automático (%s)'), [LangNativeNames[DetectLanguage]]));
  for Lc := Low(TLangCode) to High(TLangCode) do
    CmbLanguage.Items.Add(LangNativeNames[Lc]);
  CmbLanguage.OnChange := @Changed;
  Row(T, Y, Tr('Idioma'), CmbLanguage, S96(200));
end;

procedure TOptionsForm.BuildNotify;
var
  T: TTabSheet;
  Y: Integer;
begin
  T := NewPage(Tr('Avisos e historial'));
  Y := S96(10);
  SpLowSoc := MakeSpin(T, 1, 99);
  SpLowSoc.SetBounds(S96(320), Y - S96(2), S96(70), S96(24));
  CbLowSoc := MakeCheck(T, Y, Tr('Avisar cuando la carga baje de (%)'));
  CbFull := MakeCheck(T, Y, Tr('Avisar cuando la batería se llene'));
  CbOffline := MakeCheck(T, Y, Tr('Avisar cuando una batería deje de responder'));
  CbMode := MakeCheck(T, Y, Tr('Avisar de los cambios de modo'));
  Inc(Y, S96(12));
  CbHistory := MakeCheck(T, Y, Tr('Guardar historial (una fila por minuto y batería)'));
  SpHistDays := TSpinEdit(Row(T, Y, Tr('Días de historial (0 = sin límite)'), MakeSpin(T, 0, 36500), S96(90)));
  CbLowSoc.Width := S96(300);
  CbFull.Width := S96(500);
  CbOffline.Width := S96(500);
  CbMode.Width := S96(500);
  CbHistory.Width := S96(500);
end;

procedure TOptionsForm.Changed(Sender: TObject);
begin
  if FLoading then
    Exit;
  BtnApply.Enabled := True;
end;

procedure TOptionsForm.BatFieldChanged(Sender: TObject);
begin
  if FLoading then
    Exit;
  SaveBat;
  if (Sender = EdName) or (Sender = EdHost) then
    RefreshList;
  Changed(Sender);
end;

procedure TOptionsForm.RefreshList;
var
  I, Idx: Integer;
begin
  Idx := LstBat.ItemIndex;
  LstBat.Items.BeginUpdate;
  try
    while LstBat.Items.Count > FWork.Count do
      LstBat.Items.Delete(LstBat.Items.Count - 1);
    for I := 0 to FWork.Count - 1 do
      if I < LstBat.Items.Count then
      begin
        if LstBat.Items[I] <> FWork[I].DisplayName then
          LstBat.Items[I] := FWork[I].DisplayName;
      end
      else
        LstBat.Items.Add(FWork[I].DisplayName);
  finally
    LstBat.Items.EndUpdate;
  end;
  if Idx >= LstBat.Items.Count then
    Idx := LstBat.Items.Count - 1;
  LstBat.ItemIndex := Idx;
end;

procedure TOptionsForm.LstBatClick(Sender: TObject);
begin
  if LstBat.ItemIndex >= 0 then
    FCur := FWork[LstBat.ItemIndex]
  else
    FCur := nil;
  LoadBat;
end;

procedure TOptionsForm.LoadBat;
var
  Old, En: Boolean;
  I: Integer;
begin
  Old := FLoading;
  FLoading := True;
  try
    En := FCur <> nil;
    for I := 0 to PnlBatEdit.ControlCount - 1 do
      PnlBatEdit.Controls[I].Enabled := En;
    FsMaxPower.Enabled := En;
    FsMeterRange.Enabled := En;
    FsMinSoc.Enabled := En;
    FsScale.Enabled := En;
    BtnDel.Enabled := En;
    BtnTest.Enabled := En;
    if not En then
    begin
      LblParBat.Caption := Tr('No hay ninguna batería seleccionada');
      Exit;
    end;
    LblParBat.Caption := Format(Tr('Batería: %s'), [FCur.DisplayName]);
    EdName.Text := FCur.Name;
    EdHost.Text := FCur.Host;
    SpPort.Value := FCur.Port;
    SpPoll.Value := FCur.PollInterval;
    CbEnabled.Checked := FCur.Enabled;
    FsMaxPower.Value := FCur.MaxPowerW;
    FsMeterRange.Value := FCur.MeterRangeW;
    FsMinSoc.Value := FCur.MinSoc;
    FsScale.Value := FCur.EnergyScale;
  finally
    FLoading := Old;
  end;
end;

procedure TOptionsForm.SaveBat;
begin
  if FCur = nil then
    Exit;
  FCur.Name := Trim(EdName.Text);
  FCur.Host := Trim(EdHost.Text);
  FCur.Port := SpPort.Value;
  FCur.PollInterval := Max(MinPollInterval, SpPoll.Value);
  FCur.Enabled := CbEnabled.Checked;
  FCur.MaxPowerW := FsMaxPower.Value;
  FCur.MeterRangeW := FsMeterRange.Value;
  FCur.MinSoc := FsMinSoc.Value;
  if FsScale.Value > 0 then
    FCur.EnergyScale := FsScale.Value;
  LblParBat.Caption := Format(Tr('Batería: %s'), [FCur.DisplayName]);
end;

procedure TOptionsForm.LoadGlobal;
var
  Lc: TLangCode;
begin
  CbMinTray.Checked := FWork.MinimizeToTray;
  CbStartMin.Checked := FWork.StartMinimized;
  CbCloseTray.Checked := FWork.CloseToTray;
  CbStartSession.Checked := FWork.StartWithSession;
  CbLogFile.Checked := FWork.LogToFile;
  CmbLogLevel.ItemIndex := Ord(FWork.LogLevel);
  if LangFromCode(FWork.Language, Lc) then
    CmbLanguage.ItemIndex := Ord(Lc) + 1
  else
    CmbLanguage.ItemIndex := 0;
  CbLowSoc.Checked := FWork.NotifyLowSoc;
  SpLowSoc.Value := FWork.LowSocPct;
  CbFull.Checked := FWork.NotifyFull;
  CbOffline.Checked := FWork.NotifyOffline;
  CbMode.Checked := FWork.NotifyMode;
  CbHistory.Checked := FWork.HistoryEnabled;
  SpHistDays.Value := FWork.HistoryDays;
end;

procedure TOptionsForm.SaveGlobal;
begin
  FWork.MinimizeToTray := CbMinTray.Checked;
  FWork.StartMinimized := CbStartMin.Checked;
  FWork.CloseToTray := CbCloseTray.Checked;
  FWork.StartWithSession := CbStartSession.Checked;
  FWork.LogToFile := CbLogFile.Checked;
  FWork.LogLevel := TLogLevel(Max(0, CmbLogLevel.ItemIndex));
  if CmbLanguage.ItemIndex <= 0 then
    FWork.Language := ''
  else
    FWork.Language := LangCodes[TLangCode(CmbLanguage.ItemIndex - 1)];
  FWork.NotifyLowSoc := CbLowSoc.Checked;
  FWork.LowSocPct := SpLowSoc.Value;
  FWork.NotifyFull := CbFull.Checked;
  FWork.NotifyOffline := CbOffline.Checked;
  FWork.NotifyMode := CbMode.Checked;
  FWork.HistoryEnabled := CbHistory.Checked;
  FWork.HistoryDays := SpHistDays.Value;
end;

procedure TOptionsForm.BtnAddClick(Sender: TObject);
var
  C: TBatteryConfig;
begin
  SaveBat;
  C := TBatteryConfig.Create;
  if FCur <> nil then
  begin
    { hereda los parámetros de la actual por comodidad }
    C.Assign(FCur);
    C.Id := NewId;
    C.Name := '';
    C.Host := '';
  end;
  FWork.Add(C);
  RefreshList;
  LstBat.ItemIndex := FWork.Count - 1;
  LstBatClick(nil);
  Pages.ActivePageIndex := 0;
  if EdHost.CanFocus then
    EdHost.SetFocus;
  Changed(Sender);
end;

procedure TOptionsForm.BtnDelClick(Sender: TObject);
var
  I: Integer;
begin
  I := LstBat.ItemIndex;
  if I < 0 then
    Exit;
  if MessageDlg(Tr('Eliminar'), Format(Tr('¿Eliminar la batería "%s"? (el historial guardado no se borra)'),
    [FWork[I].DisplayName]), mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
    Exit;
  FCur := nil;
  FWork.Delete(I);
  RefreshList;
  if I >= FWork.Count then
    I := FWork.Count - 1;
  LstBat.ItemIndex := I;
  LstBatClick(nil);
  Changed(Sender);
end;

procedure TOptionsForm.BtnTestClick(Sender: TObject);
var
  R: TJSONObject;
  Raw: string;
begin
  if FCur = nil then
    Exit;
  SaveBat;
  if FCur.Host = '' then
    Exit;
  Screen.Cursor := crHourGlass;
  try
    try
      R := MarstekCall(FCur.Host, FCur.Port, 'ES.GetStatus', '{"id":0}', 2, Raw);
    except
      on E: Exception do
      begin
        Screen.Cursor := crDefault;
        MessageDlg(Tr('Probar conexión'), Format(Tr('La batería no responde: %s'), [E.Message]) +
          LineEnding + LineEnding + Tr('Compruebe la IP y que la API local está activada en la app de Marstek.'),
          mtError, [mbOK], 0);
        Exit;
      end;
    end;
    try
      Screen.Cursor := crDefault;
      MessageDlg(Tr('Probar conexión'), Format(Tr('Conexión correcta.%sEquipo: %s%sCarga: %s %%%sCapacidad: %s Wh'),
        [LineEnding + LineEnding, R.Get('src', '?'), LineEnding, FloatToStr(R.Get('bat_soc', 0.0)),
        LineEnding, FloatToStr(R.Get('bat_cap', 0.0))]), mtInformation, [mbOK], 0);
      if FCur.Name = '' then
      begin
        EdName.Text := R.Get('src', '');
        SaveBat;
        RefreshList;
      end;
    finally
      R.Free;
    end;
  finally
    Screen.Cursor := crDefault;
  end;
end;

procedure TOptionsForm.BtnViewLogClick(Sender: TObject);
begin
  ShowLogViewer(True);
end;

procedure TOptionsForm.BtnFolderClick(Sender: TObject);
begin
  ForceDirectories(LogDir);
  OpenDocument(LogDir);
end;

function TOptionsForm.Commit: Boolean;
var
  I: Integer;
begin
  SaveBat;
  SaveGlobal;
  for I := 0 to FWork.Count - 1 do
    if FWork[I].Host = '' then
    begin
      Pages.ActivePageIndex := 0;
      LstBat.ItemIndex := I;
      LstBatClick(nil);
      MessageDlg(Tr('Opciones'), Format(Tr('La batería "%s" necesita una dirección IP.'), [FWork[I].DisplayName]),
        mtError, [mbOK], 0);
      Exit(False);
    end;
  if Assigned(FOnApply) then
    FOnApply(Self);
  BtnApply.Enabled := False;
  Result := True;
end;

procedure TOptionsForm.BtnOkClick(Sender: TObject);
begin
  if Commit then
    ModalResult := mrOk;
end;

procedure TOptionsForm.BtnApplyClick(Sender: TObject);
begin
  Commit;
end;

end.
