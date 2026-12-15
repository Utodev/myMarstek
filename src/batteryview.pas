unit BatteryView;

{ Vista de una batería: indicadores, estado, energía (puntual y acumulada), datos
  del equipo, barra de cambio de modo y cuatro relojes en 2 × 2 de tamaño fijo. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, Graphics, Controls, ExtCtrls, StdCtrls, Forms, Buttons,
  MkGauge, MarstekApi, AppSettings, History, Lang;

type
  TFlowState = (fsUnknown, fsIdle, fsCharging, fsDischarging);

  TBatteryView = class;
  { orden ES.SetMode pedida desde la barra de modo }
  TModeCommandEvent = procedure(Sender: TBatteryView; const ParamsJson, OrderLabel: string) of object;

  { TBatteryView }

  TBatteryView = class(TPanel)
  private
    FConfig: TBatteryConfig;
    FState: TMkState;
    FData: TMarstekData;
    FHasData: Boolean;
    FRecorder: THistoryRecorder;
    FLeft: TScrollBox;
    FGaugeBox: TPanel;
    FRight, FModeBar: TPanel;
    FBtnAuto, FBtnAI, FBtnMore: TSpeedButton;
    FOnCommand: TModeCommandEvent;
    FOnMoreModes: TNotifyEvent;
    FSyncing: Boolean;
    FGauges: array[0..3] of TMkGauge;
    FInd: array[0..3] of TShape;
    FLblStatus, FLblMode, FLblUpdated, FLblRemain: TLabel;
    FLblStored, FLblAvail, FLblTodayIn, FLblTodayOut, FLblTotIn, FLblTotOut, FLblEff: TLabel;
    FLblModel, FLblIp, FLblComm: TLabel;
    FTopSeq: Integer;
    procedure BuildModeBar;
    procedure ModeBarResize(Sender: TObject);
    procedure UpdateModeButtons;
    procedure ModeButtonClick(Sender: TObject);
    procedure GaugeBoxResize(Sender: TObject);
    procedure BuildLeft;
    procedure IndRowResize(Sender: TObject);
    function MakeIndRow: TPanel;
    function AddTop(C: TControl): TControl;
    function AddGroup(const ACaption: string): TGroupBox;
    function AddIndicator(AParent: TWinControl; const ACaption: string): TShape;
    function AddRow(AParent: TWinControl; const ACaption: string): TLabel;
    procedure ApplyRanges;
    procedure Refresh;
  public
    constructor CreateView(AOwner: TComponent; AConfig: TBatteryConfig);
    destructor Destroy; override;
    procedure SetConfig(AConfig: TBatteryConfig);
    procedure FitDelta(out DW, DH: Integer);
    procedure SetState(S: TMkState);
    procedure UpdateData(const D: TMarstekData);
    { > 0 cargando, < 0 descargando (W) }
    function BatteryPowerW: Double;
    function StoredWh: Double;
    function CapacityWh: Double;
    function Flow: TFlowState;
    function Summary: string;
    property Config: TBatteryConfig read FConfig;
    property State: TMkState read FState;
    property HasData: Boolean read FHasData;
    property Data: TMarstekData read FData;
    property Recorder: THistoryRecorder read FRecorder;
    property OnCommand: TModeCommandEvent read FOnCommand write FOnCommand;
    property OnMoreModes: TNotifyEvent read FOnMoreModes write FOnMoreModes;
  end;

function S96(X: Integer): Integer;
function FormatKWh(Wh: Double): string;
function FormatW(W: Double): string;
function FormatHoursMin(Sec: Double): string;
function ModeName(const Mode: string): string;

implementation

const
  { tamaño fijo de los relojes, en píxeles a 96 ppp }
  GaugeWidth96 = 184;
  GaugeHeight96 = 190;
  GaugeMargin96 = 6;
  IDLE_W = 15;   { por debajo de esta potencia se considera en reposo }

  ColCharge = TColor($32A028);     { verde }
  ColDischarge = TColor($1E8CF0);  { naranja }

function S96(X: Integer): Integer;
begin
  Result := (X * Screen.PixelsPerInch + 48) div 96;
end;

{ ancho del panel izquierdo: pensado para Segoe UI 9 pt; en Linux/macOS se ensancha
  según la fuente del sistema }
function LeftPanelWidth: Integer;
{$IFDEF WINDOWS}
begin
  Result := S96(232);
end;
{$ELSE}
const
  RefText = 'Abcdefghijklmnopqrstuvwxyz 0123456789';
  RefWidth96 = 224;
var
  B: TBitmap;
  F: Double;
begin
  B := TBitmap.Create;
  try
    B.SetSize(8, 8);
    F := B.Canvas.TextWidth(RefText) / S96(RefWidth96);
  finally
    B.Free;
  end;
  Result := Round(S96(232) * EnsureRange(F, 1.0, 1.6));
end;
{$ENDIF}

function FormatKWh(Wh: Double): string;
begin
  if IsNan(Wh) then
    Result := '--'
  else if Abs(Wh) >= 100000 then
    Result := FormatFloat('0.0', Wh / 1000) + ' kWh'
  else
    Result := FormatFloat('0.00', Wh / 1000) + ' kWh';
end;

function FormatW(W: Double): string;
begin
  if IsNan(W) then
    Result := '--'
  else
    Result := FormatFloat('0', W) + ' W';
end;

function FormatHoursMin(Sec: Double): string;
var
  M: Int64;
begin
  if IsNan(Sec) or (Sec < 0) or (Sec > 99 * 3600) then
    Exit('-:--');
  M := Round(Sec / 60);
  Result := Format('%d:%.2d', [M div 60, M mod 60]);
end;

function ModeName(const Mode: string): string;
begin
  case LowerCase(Mode) of
    'auto': Result := Tr('Automático');
    'ai': Result := Tr('IA');
    'manual': Result := Tr('Manual');
    'passive': Result := Tr('Pasivo');
    '': Result := '--';
  else
    Result := Mode;
  end;
end;

{ TBatteryView }

constructor TBatteryView.CreateView(AOwner: TComponent; AConfig: TBatteryConfig);
const
  { 2 × 2: arriba carga y potencia de la batería, abajo red y energía disponible }
  Titles: array[0..3] of string = ('Carga (SOC)', 'Potencia batería', 'Red (medidor)',
    'Energía disponible');
  UnitsA: array[0..3] of string = ('%', 'W', 'W', 'kWh');
  Modes: array[0..3] of TGaugeMode = (gmAscending, gmBipolar, gmBipolar, gmAscending);
  Fmts: array[0..3] of string = ('0', '0', '0', '0.00');
var
  I: Integer;
begin
  inherited Create(AOwner);
  FConfig := AConfig;
  FData := EmptyMarstekData;
  FState := msStopped;
  FRecorder := THistoryRecorder.Create(AConfig.Id);
  BevelOuter := bvNone;
  Caption := '';

  FLeft := TScrollBox.Create(Self);
  FLeft.Parent := Self;
  FLeft.Align := alLeft;
  FLeft.Width := LeftPanelWidth;
  FLeft.BorderStyle := bsSingle;
  FLeft.HorzScrollBar.Visible := False;
  FLeft.VertScrollBar.Tracking := True;
  FLeft.ChildSizing.LeftRightSpacing := S96(5);
  FLeft.ChildSizing.TopBottomSpacing := S96(3);
  FLeft.Color := clWindow;

  { a la derecha del panel izquierdo: barra de modo arriba y relojes debajo }
  FRight := TPanel.Create(Self);
  FRight.Parent := Self;
  FRight.Align := alClient;
  FRight.BevelOuter := bvNone;
  BuildModeBar;

  FGaugeBox := TPanel.Create(Self);
  FGaugeBox.Parent := FRight;
  FGaugeBox.Align := alClient;
  FGaugeBox.BevelOuter := bvNone;
  FGaugeBox.OnResize := @GaugeBoxResize;

  for I := 0 to High(FGauges) do
  begin
    FGauges[I] := TMkGauge.Create(Self);
    FGauges[I].Parent := FGaugeBox;
    FGauges[I].Title := Tr(Titles[I]);
    FGauges[I].Units := UnitsA[I];
    FGauges[I].Mode := Modes[I];
    FGauges[I].ValueFormat := Fmts[I];
  end;
  FGauges[0].Style := gsBattery;
  FGauges[0].SetRange(0, 100);
  { batería: + carga (verde), - descarga (naranja) }
  FGauges[1].NegColor := ColDischarge;
  FGauges[1].PosColor := ColCharge;
  { red: - exportación (verde), + importación (naranja) }
  FGauges[2].NegColor := ColCharge;
  FGauges[2].PosColor := ColDischarge;

  BuildLeft;
  ApplyRanges;
  Refresh;
end;

destructor TBatteryView.Destroy;
begin
  FRecorder.Free;
  inherited Destroy;
end;

function TBatteryView.AddTop(C: TControl): TControl;
begin
  C.Parent := FLeft;
  Inc(FTopSeq);
  C.Top := FTopSeq;
  C.Align := alTop;
  Result := C;
end;

function TBatteryView.AddGroup(const ACaption: string): TGroupBox;
begin
  Result := TGroupBox.Create(Self);
  Result.Caption := ACaption;
  Result.AutoSize := True;
  Result.BorderSpacing.Top := S96(4);
  Result.ChildSizing.LeftRightSpacing := S96(5);
  Result.ChildSizing.TopBottomSpacing := S96(2);
  AddTop(Result);
end;

function TBatteryView.AddIndicator(AParent: TWinControl; const ACaption: string): TShape;
var
  P: TPanel;
  L: TLabel;
begin
  P := TPanel.Create(Self);
  P.Parent := AParent;
  P.BevelOuter := bvNone;
  P.Caption := '';
  P.ParentColor := True;
  if AParent.ControlCount = 1 then
  begin
    P.Width := AParent.ClientWidth div 2;
    P.Align := alLeft;
  end
  else
    P.Align := alClient;
  L := TLabel.Create(Self);
  L.Parent := P;
  L.Caption := ACaption;
  L.Align := alClient;
  L.Layout := tlCenter;
  Result := TShape.Create(Self);
  Result.Parent := P;
  Result.Align := alRight;
  Result.Width := S96(16);
  Result.BorderSpacing.Around := S96(3);
  Result.BorderSpacing.Right := S96(8);
  Result.Brush.Color := clWhite;
  Result.Pen.Color := clGray;
end;

function TBatteryView.AddRow(AParent: TWinControl; const ACaption: string): TLabel;
var
  P: TPanel;
  L: TLabel;
begin
  P := TPanel.Create(Self);
  P.Parent := AParent;
  P.BevelOuter := bvNone;
  P.Caption := '';
  P.Height := S96(18);
  Inc(FTopSeq);
  P.Top := FTopSeq;
  P.Align := alTop;
  P.ParentColor := True;
  L := TLabel.Create(Self);
  L.Parent := P;
  L.Caption := ACaption;
  L.Align := alLeft;
  L.Layout := tlCenter;
  L.BorderSpacing.Right := S96(6);
  Result := TLabel.Create(Self);
  Result.Parent := P;
  Result.Align := alClient;
  Result.Alignment := taRightJustify;
  Result.Layout := tlCenter;
  Result.Font.Style := [fsBold];
  Result.Caption := '--';
  Result.ShowHint := True;
end;

procedure TBatteryView.IndRowResize(Sender: TObject);
var
  P: TPanel;
begin
  P := TPanel(Sender);
  if P.ControlCount > 0 then
    P.Controls[0].Width := P.ClientWidth div 2;
end;

function TBatteryView.MakeIndRow: TPanel;
begin
  Result := TPanel.Create(Self);
  Result.BevelOuter := bvNone;
  Result.Caption := '';
  Result.ParentColor := True;
  Result.Height := S96(22);
  Result.OnResize := @IndRowResize;
  AddTop(Result);
end;

procedure TBatteryView.BuildLeft;
var
  G: TGroupBox;
  P: TPanel;
begin
  P := MakeIndRow;
  FInd[0] := AddIndicator(P, Tr('Cargando'));
  FInd[1] := AddIndicator(P, Tr('Descargando'));
  P := MakeIndRow;
  FInd[2] := AddIndicator(P, Tr('Medidor'));
  FInd[3] := AddIndicator(P, Tr('Batería baja'));

  G := AddGroup(Tr('Estado'));
  FLblStatus := AddRow(G, Tr('Estado'));
  FLblMode := AddRow(G, Tr('Modo'));
  FLblRemain := AddRow(G, Tr('Tiempo restante'));
  FLblUpdated := AddRow(G, Tr('Última lectura'));

  G := AddGroup(Tr('Energía'));
  FLblStored := AddRow(G, Tr('Almacenada'));
  FLblAvail := AddRow(G, Tr('Disponible'));
  FLblTodayIn := AddRow(G, Tr('Cargada hoy'));
  FLblTodayOut := AddRow(G, Tr('Descargada hoy'));
  FLblTotIn := AddRow(G, Tr('Cargada (total)'));
  FLblTotOut := AddRow(G, Tr('Descargada (total)'));
  FLblEff := AddRow(G, Tr('Rendimiento'));

  G := AddGroup(Tr('Equipo'));
  FLblModel := AddRow(G, Tr('Modelo'));
  FLblIp := AddRow(G, 'IP');
  FLblComm := AddRow(G, Tr('Comunicación'));
end;

{ barra encima de los relojes: Automático / IA / Manual y pasivo... en una fila.
  El botón del modo actual queda pulsado. }
procedure TBatteryView.BuildModeBar;

  function Btn(const ACaption, AHint: string): TSpeedButton;
  begin
    Result := TSpeedButton.Create(Self);
    Result.Parent := FModeBar;
    Result.Caption := ACaption;
    Result.Hint := AHint;
    Result.ShowHint := True;
    Result.GroupIndex := 1;
    Result.AllowAllUp := True;
    Result.OnClick := @ModeButtonClick;
  end;

begin
  FModeBar := TPanel.Create(Self);
  FModeBar.Parent := FRight;
  FModeBar.Align := alTop;
  FModeBar.BevelOuter := bvNone;
  FModeBar.Height := S96(GaugeMargin96) + S96(27);
  FModeBar.OnResize := @ModeBarResize;

  FBtnAuto := Btn(Tr('Automático'), Tr('La batería decide sola según el medidor de red (modo Automático)'));
  FBtnAI := Btn(Tr('IA'), Tr('Modo IA de la batería'));
  FBtnMore := Btn(Tr('Manual / Pasivo...'),
    Tr('Abre el diálogo con todas las opciones: franjas horarias, potencia y duración'));
end;

procedure TBatteryView.ModeBarResize(Sender: TObject);
var
  M, W, X, Y, BW, H, G: Integer;
begin
  M := S96(GaugeMargin96);
  G := S96(4);
  H := S96(27);
  { mismo ancho que la cuadrícula de relojes }
  W := 2 * S96(GaugeWidth96) + M;
  X := M;
  Y := M;
  BW := (W - 2 * G) div 3;
  FBtnAuto.SetBounds(X, Y, BW, H);
  FBtnAI.SetBounds(X + BW + G, Y, BW, H);
  FBtnMore.SetBounds(X + 2 * (BW + G), Y, W - 2 * (BW + G), H);
end;

procedure TBatteryView.ModeButtonClick(Sender: TObject);
begin
  if FSyncing then
    Exit;
  { el botón pulsado solo debe reflejar el modo real: se recoloca al leerlo }
  UpdateModeButtons;
  if Sender = FBtnMore then
  begin
    if Assigned(FOnMoreModes) then
      FOnMoreModes(Self);
    Exit;
  end;
  if not Assigned(FOnCommand) then
    Exit;
  if Sender = FBtnAuto then
    FOnCommand(Self, SetModeAuto, Tr('modo Automático'))
  else if Sender = FBtnAI then
    FOnCommand(Self, SetModeAI, Tr('modo IA'));
end;

procedure TBatteryView.UpdateModeButtons;
var
  M: string;
  En: Boolean;
begin
  FSyncing := True;
  try
    M := LowerCase(FData.Mode);
    if not FHasData then
      M := '';
    FBtnAuto.Down := M = 'auto';
    FBtnAI.Down := M = 'ai';
    FBtnMore.Down := (M = 'manual') or (M = 'passive');
    { con la consulta detenida no hay hilo que envíe la orden }
    En := FState <> msStopped;
    FBtnAuto.Enabled := En;
    FBtnAI.Enabled := En;
    FBtnMore.Enabled := En;
  finally
    FSyncing := False;
  end;
end;

procedure TBatteryView.GaugeBoxResize(Sender: TObject);
var
  I, W, H, M: Integer;
begin
  { tamaño FIJO de cada gráfico (no depende del tamaño de la ventana) }
  M := S96(GaugeMargin96);
  W := S96(GaugeWidth96);
  H := S96(GaugeHeight96);
  for I := 0 to High(FGauges) do
    FGauges[I].SetBounds(M + (I mod 2) * (W + M), M + (I div 2) * (H + M), W, H);
end;

procedure TBatteryView.FitDelta(out DW, DH: Integer);
var
  I, M, NeedW, NeedH, LeftH: Integer;
begin
  M := S96(GaugeMargin96);
  NeedW := 2 * S96(GaugeWidth96) + 3 * M;
  NeedH := 2 * S96(GaugeHeight96) + 3 * M;
  LeftH := 0;
  for I := 0 to FLeft.ControlCount - 1 do
    if FLeft.Controls[I].Visible then
      LeftH := Max(LeftH, FLeft.Controls[I].Top + FLeft.Controls[I].Height);
  LeftH := LeftH + FLeft.ChildSizing.TopBottomSpacing + (FLeft.Height - FLeft.ClientHeight);
  { se calcula sobre la vista entera (panel izquierdo + barra de modo + relojes) y
  no sobre los paneles interiores: en Windows su tamaño aún no está recalculado
  cuando se ajusta la ventana }
  NeedW := FLeft.Width + NeedW;
  NeedH := Max(FModeBar.Height + NeedH, LeftH);
  DW := NeedW - ClientWidth;
  DH := NeedH - ClientHeight;
end;

procedure TBatteryView.SetConfig(AConfig: TBatteryConfig);
begin
  FConfig := AConfig;
  ApplyRanges;
  Refresh;
end;

procedure TBatteryView.ApplyRanges;
var
  P, Cap: Double;
begin
  P := Max(100, FConfig.MaxPowerW);
  FGauges[1].SetRange(-P, P);
  FGauges[1].AutoDivisions;
  P := Max(100, FConfig.MeterRangeW);
  FGauges[2].SetRange(-P, P);
  FGauges[2].AutoDivisions;
  Cap := CapacityWh;
  if IsNan(Cap) or (Cap <= 0) then
    Cap := 5120;
  { escala en kWh enteros: 5,12 kWh -> 0..6 }
  FGauges[3].SetRange(0, Max(1, Ceil(Cap / 1000 - 0.05)));
  FGauges[3].Divisions := Max(1, Ceil(Cap / 1000 - 0.05));
end;

procedure TBatteryView.SetState(S: TMkState);
begin
  FState := S;
  Refresh;
end;

function TBatteryView.BatteryPowerW: Double;
begin
  { la batería informa ongrid_power > 0 cuando entrega a la casa }
  if IsNan(FData.OngridPower) then
    Result := NaN
  else
    Result := -FData.OngridPower;
end;

function TBatteryView.CapacityWh: Double;
begin
  Result := FData.CapacityWh;
  if IsNan(Result) or (Result <= 0) then
    Result := FData.RatedWh;
end;

function TBatteryView.StoredWh: Double;
begin
  { bat_capacity (Bat.GetStatus) si es reciente; si no, capacidad × SOC }
  if not IsNan(FData.BatEnergyWh) and (FData.BatTime > 0) and
    (Now - FData.BatTime < 10 / MinsPerDay) then
    Result := FData.BatEnergyWh
  else if not IsNan(CapacityWh) and not IsNan(FData.Soc) then
    Result := CapacityWh * FData.Soc / 100
  else
    Result := NaN;
end;

function TBatteryView.Flow: TFlowState;
var
  P: Double;
begin
  P := BatteryPowerW;
  if not FHasData or (FState <> msConnected) or IsNan(P) then
    Result := fsUnknown
  else if P > IDLE_W then
    Result := fsCharging
  else if P < -IDLE_W then
    Result := fsDischarging
  else
    Result := fsIdle;
end;

procedure TBatteryView.UpdateData(const D: TMarstekData);
var
  Sc: Double;
begin
  FData := D;
  FHasData := True;
  FState := msConnected;
  Sc := FConfig.EnergyScale;
  { la temperatura que da la batería no es fiable: no se guarda }
  FRecorder.AddSample(Now, D.Soc, BatteryPowerW, D.MeterPower, NaN,
    D.TotalGridIn * Sc, D.TotalGridOut * Sc, D.Mode);
  ApplyRanges;
  Refresh;
end;

procedure TBatteryView.Refresh;
const
  ColOff = clWhite;
var
  Live: Boolean;
  P, Cap, Stored, Avail, Rem, Sc, Tin, Tout: Double;
  S: string;
begin
  Live := FHasData and (FState = msConnected);
  UpdateModeButtons;
  P := BatteryPowerW;
  if Live and (Flow = fsCharging) then FInd[0].Brush.Color := ColCharge else FInd[0].Brush.Color := ColOff;
  if Live and (Flow = fsDischarging) then FInd[1].Brush.Color := ColDischarge else FInd[1].Brush.Color := ColOff;
  if Live and (FData.CtState = 1) then FInd[2].Brush.Color := TColor($00A000) else FInd[2].Brush.Color := ColOff;
  if Live and not IsNan(FData.Soc) and (FData.Soc <= FConfig.MinSoc + 1) then
    FInd[3].Brush.Color := clRed
  else
    FInd[3].Brush.Color := ColOff;
  FInd[2].Hint := Tr('Medidor de red (pinza CT) conectado a la batería');
  FInd[2].ShowHint := True;

  Sc := FConfig.EnergyScale;
  if FHasData then
    FLblUpdated.Caption := FormatDateTime('hh:nn:ss', FData.StatusTime)
  else
    FLblUpdated.Caption := '--';
  if FHasData and (Trunc(FData.StatusTime) <> Date) then
    FLblUpdated.Caption := FormatDateTime('dd"/"mm hh:nn', FData.StatusTime);

  if not Live then
  begin
    FLblStatus.Caption := Tr(MkStateNames[FState]);
    if FState in [msDisconnected] then
      FLblStatus.Font.Color := clRed
    else
      FLblStatus.Font.Color := clWindowText;
    FLblRemain.Caption := '-:--';
    FGauges[0].Value := NaN;
    FGauges[1].Value := NaN;
    FGauges[2].Value := NaN;
    FGauges[3].Value := NaN;
    FGauges[0].SubText := '';
    FGauges[1].SubText := '';
    FGauges[2].SubText := '';
    FGauges[3].SubText := '';
    if not FHasData then
      Exit;
  end
  else
    FLblStatus.Font.Color := clWindowText;

  Cap := CapacityWh;
  Stored := StoredWh;
  Avail := NaN;
  if not IsNan(Cap) and not IsNan(FData.Soc) then
    Avail := Max(0, Cap * (FData.Soc - FConfig.MinSoc) / 100);
  Rem := NaN;
  case Flow of
    fsCharging:
      begin
        S := Format(Tr('Cargando a %s'), [FormatW(P)]);
        if not IsNan(Cap) and not IsNan(FData.Soc) then
          Rem := Cap * (100 - FData.Soc) / 100 / P * 3600;
      end;
    fsDischarging:
      begin
        S := Format(Tr('Descargando a %s'), [FormatW(-P)]);
        if not IsNan(Avail) then
          Rem := Avail / -P * 3600;
      end;
    fsIdle: S := Tr('En reposo');
  else
    S := Tr(MkStateNames[FState]);
  end;
  if Live then
    FLblStatus.Caption := S;
  FLblStatus.Hint := Format('ongrid_power = %s', [FormatW(FData.OngridPower)]);

  FLblMode.Caption := ModeName(FData.Mode);
  FLblMode.Hint := Tr('Modo de trabajo de la batería (Batería > Cambiar modo...)');
  if Live then
  begin
    FLblRemain.Caption := FormatHoursMin(Rem);
    case Flow of
      fsCharging: FLblRemain.Hint := Tr('Hasta el 100 % a la potencia actual');
      fsDischarging: FLblRemain.Hint := Format(Tr('Hasta el %.0f %% (SOC mínimo) a la potencia actual'), [FConfig.MinSoc]);
    else
      FLblRemain.Hint := '';
    end;
  end;

  FLblStored.Caption := FormatKWh(Stored);
  FLblStored.Hint := Format(Tr('Capacidad: %s'), [FormatKWh(Cap)]);
  FLblAvail.Caption := FormatKWh(Avail);
  FLblAvail.Hint := Format(Tr('Energía por encima del SOC mínimo (%.0f %%)'), [FConfig.MinSoc]);
  Tin := FRecorder.TodayChargedWh;
  Tout := FRecorder.TodayDischargedWh;
  FLblTodayIn.Caption := FormatKWh(Tin);
  FLblTodayOut.Caption := FormatKWh(Tout);
  FLblTodayIn.Hint := Tr('Según los contadores de la batería desde la primera lectura de hoy');
  FLblTodayOut.Hint := FLblTodayIn.Hint;
  FLblTotIn.Caption := FormatKWh(FData.TotalGridIn * Sc);
  FLblTotOut.Caption := FormatKWh(FData.TotalGridOut * Sc);
  FLblTotIn.Hint := Tr('Contador de la batería (total_grid_input_energy)');
  FLblTotOut.Hint := Tr('Contador de la batería (total_grid_output_energy)');
  if not IsNan(FData.TotalGridIn) and (FData.TotalGridIn > 0) and not IsNan(FData.TotalGridOut) then
    FLblEff.Caption := FormatFloat('0.0', FData.TotalGridOut / FData.TotalGridIn * 100) + ' %'
  else
    FLblEff.Caption := '--';
  FLblEff.Hint := Tr('Energía descargada / cargada desde que se instaló la batería');

  FLblModel.Caption := FData.Device;
  if FLblModel.Caption = '' then
    FLblModel.Caption := '--';
  FLblModel.Hint := FData.Device;
  FLblIp.Caption := FConfig.Host;
  FLblIp.Hint := Format('%s:%d · BLE %s', [FConfig.Host, FConfig.Port, FData.BleMac]);
  if FData.Requests > 0 then
    FLblComm.Caption := FormatFloat('0', 100 * (FData.Requests - FData.Failed) / FData.Requests) + ' %'
  else
    FLblComm.Caption := '--';
  FLblComm.Hint := Format(Tr('Peticiones: %d; respondidas al primer intento: %d; sin respuesta: %d'),
    [FData.Requests, FData.FirstTry, FData.Failed]);

  if not Live then
    Exit;

  { relojes }
  FGauges[0].Value := FData.Soc;
  FGauges[0].SubText := FormatKWh(Stored);
  FGauges[1].Value := P;
  case Flow of
    fsCharging: FGauges[1].SubText := Tr('cargando');
    fsDischarging: FGauges[1].SubText := Tr('descargando');
    fsIdle: FGauges[1].SubText := Tr('en reposo');
  else
    FGauges[1].SubText := '';
  end;
  if (FData.MeterTime > 0) and (FData.CtState <> 0) then
  begin
    FGauges[2].Value := FData.MeterPower;
    if FData.MeterPower > IDLE_W then
      FGauges[2].SubText := Tr('importando')
    else if FData.MeterPower < -IDLE_W then
      FGauges[2].SubText := Tr('exportando')
    else
      FGauges[2].SubText := '';
  end
  else
  begin
    FGauges[2].Value := NaN;
    if FData.CtState = 0 then
      FGauges[2].SubText := Tr('medidor no conectado')
    else
      FGauges[2].SubText := '';
  end;
  if not IsNan(Avail) then
    FGauges[3].Value := Avail / 1000
  else
    FGauges[3].Value := NaN;
  if not IsNan(Rem) then
    FGauges[3].SubText := Format(Tr('Tiempo: %s'), [FormatHoursMin(Rem)])
  else
    FGauges[3].SubText := Format(Tr('SOC mínimo %.0f %%'), [FConfig.MinSoc]);
end;

function TBatteryView.Summary: string;
var
  P: Double;
begin
  Result := FConfig.DisplayName + ': ';
  if not FHasData or (FState <> msConnected) then
    Exit(Result + Tr(MkStateNames[FState]));
  if not IsNan(FData.Soc) then
    Result := Result + FormatFloat('0', FData.Soc) + '%';
  P := BatteryPowerW;
  case Flow of
    fsCharging: Result := Result + ', ' + Format(Tr('cargando %s'), [FormatW(P)]);
    fsDischarging: Result := Result + ', ' + Format(Tr('descargando %s'), [FormatW(-P)]);
  end;
end;

end.
