unit HistoryForm;

{ Ventana de historial: gráfico del día (potencia de la batería, red y SOC) y
  barras de energía cargada/descargada de los últimos 30 días. Los gráficos se
  dibujan con el Canvas de LCL (sin paquetes extra). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, DateUtils, Forms, Controls, StdCtrls, ExtCtrls, Graphics,
  Clipbrd, LCLIntf, LCLType, AppSettings, History, Lang, BatteryView;

type
  { THistoryForm }

  THistoryForm = class(TForm)
  private
    CmbBattery, CmbDay: TComboBox;
    BtnPrev, BtnNext: TButton;
    LblSummary: TLabel;
    PbDay, PbBars: TPaintBox;
    FPnlTop: TPanel;
    FTopGroup: Integer;
    Timer: TTimer;
    FIds: TStringList;
    FDays: TStringList;          { 'yyyy-mm-dd', más reciente primero }
    FSamples: THistSamples;
    FBars: TDaySummaries;
    FDay: TDateTime;
    FBarRects: array of TRect;
    function CurrentId: string;
    procedure LoadBatteries(Settings: TSettings; const SelectId: string);
    procedure ScanDays;
    procedure LoadDayData;
    procedure UpdateSummary;
    procedure CmbBatteryChange(Sender: TObject);
    procedure CmbDayChange(Sender: TObject);
    procedure BtnPrevClick(Sender: TObject);
    procedure BtnNextClick(Sender: TObject);
    procedure BtnRefreshClick(Sender: TObject);
    procedure BtnCopyClick(Sender: TObject);
    procedure BtnFolderClick(Sender: TObject);
    procedure PbDayPaint(Sender: TObject);
    procedure PbBarsPaint(Sender: TObject);
    procedure PbBarsMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure TimerTick(Sender: TObject);
    procedure FormCloseHandler(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormKeyDownHandler(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure SelectDay(D: TDateTime);
    procedure PnlTopResize(Sender: TObject);
  public
    constructor CreateHistory(AOwner: TComponent; Settings: TSettings; const SelectId: string);
    destructor Destroy; override;
  end;

procedure ShowHistory(Settings: TSettings; const SelectId: string);

implementation

const
  BarDays = 30;
  ColCharge = TColor($32A028);
  ColDischarge = TColor($1E8CF0);
  ColGrid = TColor($C8781E);
  ColSoc = TColor($303030);
  ColGridLines = TColor($E6E6E6);

var
  Instance: THistoryForm = nil;

procedure ShowHistory(Settings: TSettings; const SelectId: string);
begin
  if Instance = nil then
    Instance := THistoryForm.CreateHistory(Application, Settings, SelectId)
  else
  begin
    Instance.LoadBatteries(Settings, SelectId);
    Instance.CmbBatteryChange(nil);
  end;
  Instance.Show;
  if Instance.WindowState = wsMinimized then
    Instance.WindowState := wsNormal;
  Instance.BringToFront;
end;

{ paso "redondo" para un eje de 0 a Max con unas N divisiones }
function NiceStep(MaxV: Double; N: Integer): Double;
var
  Raw, Mag, F: Double;
begin
  if MaxV <= 0 then
    Exit(1);
  Raw := MaxV / N;
  Mag := Power(10, Floor(Log10(Raw)));
  F := Raw / Mag;
  if F <= 1 then F := 1
  else if F <= 2 then F := 2
  else if F <= 2.5 then F := 2.5
  else if F <= 5 then F := 5
  else F := 10;
  Result := F * Mag;
end;

{ THistoryForm }

{ coloca los grupos de la barra superior de izquierda a derecha y, si alguno no
  cabe, lo pasa entero a la fila siguiente }
procedure THistoryForm.PnlTopResize(Sender: TObject);
var
  I, J, K, G, GW, X, Y, RowH, Gap, Off: Integer;
  C: TControl;
begin
  if FPnlTop.ControlCount = 0 then
    Exit;
  Gap := S96(8);
  RowH := S96(31);
  X := Gap;
  Y := 0;
  I := 0;
  while I < FPnlTop.ControlCount do
  begin
    G := FPnlTop.Controls[I].Tag;
    J := I;
    while (J < FPnlTop.ControlCount) and (FPnlTop.Controls[J].Tag = G) do
      Inc(J);
    { ancho del grupo según las posiciones relativas con las que se creó }
    C := FPnlTop.Controls[J - 1];
    GW := C.Left + C.Width - FPnlTop.Controls[I].Left;
    if (X > Gap) and (X + GW > FPnlTop.ClientWidth - Gap) then
    begin
      X := Gap;
      Inc(Y, RowH);
    end;
    Off := X - FPnlTop.Controls[I].Left;
    for K := I to J - 1 do
    begin
      C := FPnlTop.Controls[K];
      C.Left := C.Left + Off;
      if C is TLabel then
        C.Top := Y + S96(10)
      else
        C.Top := Y + S96(6);
    end;
    Inc(X, GW + Gap);
    I := J;
  end;
  if FPnlTop.Height <> Y + S96(37) then
    FPnlTop.Height := Y + S96(37);
end;

constructor THistoryForm.CreateHistory(AOwner: TComponent; Settings: TSettings; const SelectId: string);
var
  PnlBottom: TPanel;
  L: TLabel;
  X: Integer;

  function AddButton(const ACaption: string; W: Integer; Handler: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := FPnlTop;
    Result.Tag := FTopGroup;
    Result.Caption := ACaption;
    Result.SetBounds(X, S96(6), S96(W), S96(25));
    Result.OnClick := Handler;
    Inc(X, S96(W) + S96(4));
  end;

  function AddLabel(const ACaption: string): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.Parent := FPnlTop;
    Result.Tag := FTopGroup;
    Result.Caption := ACaption;
    Result.Left := X;
    Result.Top := S96(10);
    Inc(X, Result.Canvas.TextWidth(ACaption) + S96(6));
  end;

begin
  inherited CreateNew(AOwner, 0);
  Caption := 'myMarstek - ' + Tr('Historial');
  Position := poScreenCenter;
  Width := S96(675);
  Height := S96(480);
  Constraints.MinWidth := S96(480);
  Constraints.MinHeight := S96(360);
  OnClose := @FormCloseHandler;
  KeyPreview := True;
  OnKeyDown := @FormKeyDownHandler;
  FIds := TStringList.Create;
  FDays := TStringList.Create;

  { la barra superior se reparte en grupos (Tag) que pasan a otra fila si no caben }
  FPnlTop := TPanel.Create(Self);
  FPnlTop.Parent := Self;
  FPnlTop.Align := alTop;
  FPnlTop.Height := S96(37);
  FPnlTop.BevelOuter := bvNone;

  X := S96(8);
  FTopGroup := 0;
  L := AddLabel(Tr('Batería:'));
  CmbBattery := TComboBox.Create(Self);
  CmbBattery.Parent := FPnlTop;
  CmbBattery.Tag := FTopGroup;
  CmbBattery.Style := csDropDownList;
  CmbBattery.SetBounds(X, S96(6), S96(140), S96(25));
  CmbBattery.OnChange := @CmbBatteryChange;
  Inc(X, S96(150));
  FTopGroup := 1;
  L := AddLabel(Tr('Día:'));
  BtnPrev := AddButton('<', 28, @BtnPrevClick);
  BtnPrev.Hint := Tr('Día anterior');
  CmbDay := TComboBox.Create(Self);
  CmbDay.Parent := FPnlTop;
  CmbDay.Tag := FTopGroup;
  CmbDay.Style := csDropDownList;
  CmbDay.DropDownCount := 20;
  CmbDay.SetBounds(X, S96(6), S96(150), S96(25));
  CmbDay.OnChange := @CmbDayChange;
  Inc(X, S96(154));
  BtnNext := AddButton('>', 28, @BtnNextClick);
  BtnNext.Hint := Tr('Día siguiente');
  Inc(X, S96(8));
  FTopGroup := 2;
  AddButton(Tr('Actualizar'), 84, @BtnRefreshClick);
  AddButton(Tr('Copiar'), 70, @BtnCopyClick).Hint := Tr('Copia los datos del día (CSV) al portapapeles');
  AddButton(Tr('Abrir carpeta'), 100, @BtnFolderClick);
  FPnlTop.OnResize := @PnlTopResize;
  ShowHint := True;
  if L = nil then ;

  LblSummary := TLabel.Create(Self);
  LblSummary.Parent := Self;
  LblSummary.Align := alTop;
  LblSummary.Top := 100;
  LblSummary.BorderSpacing.Around := S96(6);
  LblSummary.Font.Style := [fsBold];
  LblSummary.WordWrap := True;
  LblSummary.Caption := ' ';

  PnlBottom := TPanel.Create(Self);
  PnlBottom.Parent := Self;
  PnlBottom.Align := alBottom;
  PnlBottom.Height := S96(158);
  PnlBottom.BevelOuter := bvNone;
  PnlBottom.BorderSpacing.Around := S96(4);

  PbBars := TPaintBox.Create(Self);
  PbBars.Parent := PnlBottom;
  PbBars.Align := alClient;
  PbBars.OnPaint := @PbBarsPaint;
  PbBars.OnMouseUp := @PbBarsMouseUp;
  PbBars.Cursor := crHandPoint;
  PbBars.Hint := Tr('Pulse en un día para verlo arriba');
  PbBars.ShowHint := True;

  PbDay := TPaintBox.Create(Self);
  PbDay.Parent := Self;
  PbDay.Align := alClient;
  PbDay.BorderSpacing.Around := S96(4);
  PbDay.OnPaint := @PbDayPaint;

  Timer := TTimer.Create(Self);
  Timer.Interval := 60000;
  Timer.OnTimer := @TimerTick;

  LoadBatteries(Settings, SelectId);
  CmbBatteryChange(nil);
end;

destructor THistoryForm.Destroy;
begin
  if Instance = Self then
    Instance := nil;
  FIds.Free;
  FDays.Free;
  inherited Destroy;
end;

procedure THistoryForm.FormCloseHandler(Sender: TObject; var CloseAction: TCloseAction);
begin
  CloseAction := caFree;
end;

procedure THistoryForm.FormKeyDownHandler(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  case Key of
    VK_ESCAPE: Close;
    VK_F5: BtnRefreshClick(nil);
    VK_PRIOR: BtnPrevClick(nil);
    VK_NEXT: BtnNextClick(nil);
  else
    Exit;
  end;
  Key := 0;
end;

procedure THistoryForm.LoadBatteries(Settings: TSettings; const SelectId: string);
var
  I, Sel: Integer;
begin
  FIds.Clear;
  CmbBattery.Items.Clear;
  Sel := 0;
  for I := 0 to Settings.Count - 1 do
  begin
    FIds.Add(Settings[I].Id);
    CmbBattery.Items.Add(Settings[I].DisplayName);
    if Settings[I].Id = SelectId then
      Sel := I;
  end;
  if CmbBattery.Items.Count > 0 then
    CmbBattery.ItemIndex := Sel;
end;

function THistoryForm.CurrentId: string;
begin
  if (CmbBattery.ItemIndex >= 0) and (CmbBattery.ItemIndex < FIds.Count) then
    Result := FIds[CmbBattery.ItemIndex]
  else
    Result := '';
end;

procedure THistoryForm.ScanDays;
var
  L: TStringList;
  I: Integer;
  Today: string;
begin
  L := TStringList.Create;
  try
    if CurrentId <> '' then
      ListDays(CurrentId, L);
    FDays.Clear;
    CmbDay.Items.Clear;
    Today := FormatDateTime('yyyy-mm-dd', Date);
    if L.IndexOf(Today) < 0 then
      L.Add(Today);   { hoy siempre, aunque aún no haya datos }
    for I := L.Count - 1 downto 0 do
    begin
      FDays.Add(L[I]);
      if L[I] = Today then
        CmbDay.Items.Add(Format(Tr('%s (hoy)'), [Copy(L[I], 9, 2) + '/' + Copy(L[I], 6, 2) + '/' + Copy(L[I], 1, 4)]))
      else
        CmbDay.Items.Add(Copy(L[I], 9, 2) + '/' + Copy(L[I], 6, 2) + '/' + Copy(L[I], 1, 4));
    end;
  finally
    L.Free;
  end;
end;

procedure THistoryForm.SelectDay(D: TDateTime);
var
  I: Integer;
begin
  I := FDays.IndexOf(FormatDateTime('yyyy-mm-dd', D));
  if I < 0 then
    Exit;
  CmbDay.ItemIndex := I;
  CmbDayChange(nil);
end;

procedure THistoryForm.CmbBatteryChange(Sender: TObject);
begin
  ScanDays;
  if CmbDay.Items.Count > 0 then
    CmbDay.ItemIndex := 0;
  if CurrentId <> '' then
    FBars := LastDaysSummary(CurrentId, BarDays)
  else
    FBars := nil;
  CmbDayChange(nil);
end;

procedure THistoryForm.CmbDayChange(Sender: TObject);
begin
  LoadDayData;
  BtnPrev.Enabled := CmbDay.ItemIndex < CmbDay.Items.Count - 1;
  BtnNext.Enabled := CmbDay.ItemIndex > 0;
  PbDay.Invalidate;
  PbBars.Invalidate;
end;

procedure THistoryForm.LoadDayData;
var
  Y, M, D: Integer;
  S: string;
begin
  FSamples := nil;
  FDay := Date;
  if (CmbDay.ItemIndex >= 0) and (CurrentId <> '') then
  begin
    S := FDays[CmbDay.ItemIndex];
    Y := StrToIntDef(Copy(S, 1, 4), 0);
    M := StrToIntDef(Copy(S, 6, 2), 0);
    D := StrToIntDef(Copy(S, 9, 2), 0);
    if TryEncodeDate(Y, M, D, FDay) then
      FSamples := LoadDay(CurrentId, FDay);
  end;
  UpdateSummary;
end;

procedure THistoryForm.UpdateSummary;
var
  Sm: TDaySummary;
begin
  Sm := SummarizeDay(FSamples, FDay);
  if Sm.Samples = 0 then
  begin
    LblSummary.Caption := Tr('Sin datos para este día.');
    Exit;
  end;
  LblSummary.Caption := Format(Tr('Cargada %s · Descargada %s · SOC %s–%s %% · Red: importada %s, exportada %s'),
    [FormatKWh(Sm.ChargedWh), FormatKWh(Sm.DischargedWh), FormatFloat('0', Sm.SocMin),
    FormatFloat('0', Sm.SocMax), FormatKWh(Sm.ImportWh), FormatKWh(Sm.ExportWh)]);
end;

procedure THistoryForm.BtnPrevClick(Sender: TObject);
begin
  if CmbDay.ItemIndex < CmbDay.Items.Count - 1 then
  begin
    CmbDay.ItemIndex := CmbDay.ItemIndex + 1;
    CmbDayChange(nil);
  end;
end;

procedure THistoryForm.BtnNextClick(Sender: TObject);
begin
  if CmbDay.ItemIndex > 0 then
  begin
    CmbDay.ItemIndex := CmbDay.ItemIndex - 1;
    CmbDayChange(nil);
  end;
end;

procedure THistoryForm.BtnRefreshClick(Sender: TObject);
var
  Cur: TDateTime;
begin
  Cur := FDay;
  ScanDays;
  if CurrentId <> '' then
    FBars := LastDaysSummary(CurrentId, BarDays);
  CmbDay.ItemIndex := Max(0, FDays.IndexOf(FormatDateTime('yyyy-mm-dd', Cur)));
  CmbDayChange(nil);
end;

procedure THistoryForm.TimerTick(Sender: TObject);
begin
  { refrescar si se está viendo el día de hoy }
  if Visible and (FDay = Date) then
    BtnRefreshClick(nil);
end;

procedure THistoryForm.BtnCopyClick(Sender: TObject);
var
  L: TStringList;
  FS: TFileStream;
  FN: string;
begin
  FN := DayFileName(CurrentId, FDay);
  if not FileExists(FN) then
    Exit;
  L := TStringList.Create;
  try
    FS := TFileStream.Create(FN, fmOpenRead or fmShareDenyNone);
    try
      L.LoadFromStream(FS);
    finally
      FS.Free;
    end;
    Clipboard.AsText := L.Text;
  finally
    L.Free;
  end;
end;

procedure THistoryForm.BtnFolderClick(Sender: TObject);
var
  D: string;
begin
  D := BatteryHistoryDir(CurrentId);
  ForceDirectories(D);
  OpenDocument(D);
end;

{ ---- gráfico del día ---- }

procedure THistoryForm.PbDayPaint(Sender: TObject);
var
  C: TCanvas;
  R, Plot: TRect;
  I, X, Y, Y0, H, LX, TH: Integer;
  MaxW, Step, V: Double;
  First: Boolean;
  PrevT: TDateTime;
  S: string;

  function XOf(T: TDateTime): Integer;
  begin
    Result := Plot.Left + Round((T - Trunc(FDay)) * (Plot.Right - Plot.Left));
  end;

  function YW(W: Double): Integer;
  begin
    Result := Y0 - Round(W / MaxW * (Plot.Bottom - Plot.Top) / 2);
  end;

  function YSoc(P: Double): Integer;
  begin
    Result := Plot.Bottom - Round(EnsureRange(P, 0, 100) / 100 * (Plot.Bottom - Plot.Top));
  end;

  procedure Legend(Col: TColor; const Txt: string; Line: Boolean);
  begin
    C.Brush.Style := bsSolid;
    C.Brush.Color := Col;
    C.Pen.Color := Col;
    if Line then
      C.FillRect(LX, Plot.Top + 2 + TH div 2 - 1, LX + S96(16), Plot.Top + 2 + TH div 2 + 2)
    else
      C.FillRect(LX, Plot.Top + 4, LX + S96(12), Plot.Top + TH);
    Inc(LX, S96(20));
    C.Brush.Style := bsClear;
    C.Font.Color := clWindowText;
    C.TextOut(LX, Plot.Top + 2, Txt);
    Inc(LX, C.TextWidth(Txt) + S96(14));
  end;

begin
  C := PbDay.Canvas;
  R := PbDay.ClientRect;
  C.Brush.Color := clWindow;
  C.Brush.Style := bsSolid;
  C.FillRect(R);
  C.Font.Assign(Self.Font);
  C.Font.Height := -S96(11);
  TH := C.TextHeight('0');
  Plot := Rect(R.Left + S96(56), R.Top + TH + S96(10), R.Right - S96(44), R.Bottom - TH - S96(8));
  if (Plot.Right - Plot.Left < 50) or (Plot.Bottom - Plot.Top < 40) then
    Exit;

  { escala de potencia simétrica }
  MaxW := 500;
  for I := 0 to High(FSamples) do
  begin
    if not IsNan(FSamples[I].BatW) then MaxW := Max(MaxW, Abs(FSamples[I].BatW));
    if not IsNan(FSamples[I].GridW) then MaxW := Max(MaxW, Abs(FSamples[I].GridW));
  end;
  Step := NiceStep(MaxW, 3);
  MaxW := Ceil(MaxW / Step) * Step;
  Y0 := (Plot.Top + Plot.Bottom) div 2;

  { rejilla y ejes }
  C.Pen.Width := 1;
  C.Pen.Color := ColGridLines;
  C.Brush.Style := bsClear;
  C.Font.Color := clGrayText;
  for I := 0 to 8 do
  begin
    X := Plot.Left + Round(I / 8 * (Plot.Right - Plot.Left));
    C.Line(X, Plot.Top, X, Plot.Bottom);
    S := Format('%.2d:00', [I * 3]);
    C.TextOut(X - C.TextWidth(S) div 2, Plot.Bottom + S96(3), S);
  end;
  V := -MaxW;
  while V <= MaxW + 0.001 do
  begin
    Y := YW(V);
    C.Line(Plot.Left, Y, Plot.Right, Y);
    S := FormatFloat('0', V);
    C.TextOut(Plot.Left - C.TextWidth(S) - S96(4), Y - TH div 2, S);
    V := V + Step;
  end;
  C.TextOut(Plot.Left - C.TextWidth('W') - S96(4), Plot.Top - TH - S96(2), 'W');
  for I := 0 to 4 do
  begin
    Y := YSoc(I * 25);
    S := IntToStr(I * 25) + '%';
    C.TextOut(Plot.Right + S96(4), Y - TH div 2, S);
  end;
  C.Pen.Color := clGray;
  C.Line(Plot.Left, Y0, Plot.Right, Y0);
  C.Frame(Plot);

  { potencia de la batería: barras desde cero (verde carga, naranja descarga) }
  for I := 0 to High(FSamples) do
    if not IsNan(FSamples[I].BatW) then
    begin
      X := XOf(FSamples[I].T);
      H := YW(FSamples[I].BatW);
      if FSamples[I].BatW >= 0 then
        C.Pen.Color := ColCharge
      else
        C.Pen.Color := ColDischarge;
      C.Line(X, Y0, X, H);
      if (I < High(FSamples)) and (FSamples[I + 1].T - FSamples[I].T <= 3 / MinsPerDay) then
        C.Line(X + 1, Y0, X + 1, H);   { relleno entre minutos si hay hueco de píxel }
    end;

  { red: línea azul }
  C.Pen.Color := ColGrid;
  C.Pen.Width := Max(1, S96(1));
  First := True;
  PrevT := 0;
  for I := 0 to High(FSamples) do
  begin
    if IsNan(FSamples[I].GridW) then
    begin
      First := True;
      Continue;
    end;
    X := XOf(FSamples[I].T);
    Y := YW(FSamples[I].GridW);
    if First or (FSamples[I].T - PrevT > 5 / MinsPerDay) then
      C.MoveTo(X, Y)
    else
      C.LineTo(X, Y);
    First := False;
    PrevT := FSamples[I].T;
  end;

  { SOC: línea oscura gruesa, eje derecho }
  C.Pen.Color := ColSoc;
  C.Pen.Width := Max(2, S96(2));
  First := True;
  for I := 0 to High(FSamples) do
  begin
    if IsNan(FSamples[I].Soc) then
    begin
      First := True;
      Continue;
    end;
    X := XOf(FSamples[I].T);
    Y := YSoc(FSamples[I].Soc);
    if First or (FSamples[I].T - PrevT > 5 / MinsPerDay) then
      C.MoveTo(X, Y)
    else
      C.LineTo(X, Y);
    First := False;
    PrevT := FSamples[I].T;
  end;
  C.Pen.Width := 1;

  { leyenda }
  LX := Plot.Left;
  Dec(Plot.Top, TH + S96(8));
  Legend(ColCharge, Tr('Carga'), False);
  Legend(ColDischarge, Tr('Descarga'), False);
  Legend(ColGrid, Tr('Red (medidor)'), True);
  Legend(ColSoc, 'SOC', True);
  if Length(FSamples) = 0 then
  begin
    C.Font.Color := clGrayText;
    C.Font.Height := -S96(14);
    S := Tr('Sin datos para este día.');
    C.TextOut((R.Left + R.Right - C.TextWidth(S)) div 2, (R.Top + R.Bottom) div 2 - S96(30), S);
  end;
end;

{ ---- barras de los últimos días ---- }

procedure THistoryForm.PbBarsPaint(Sender: TObject);
var
  C: TCanvas;
  R, Plot: TRect;
  I, X, Y, W, BW, TH, Slot: Integer;
  MaxKWh, Step, V: Double;
  S: string;
begin
  C := PbBars.Canvas;
  R := PbBars.ClientRect;
  C.Brush.Color := clWindow;
  C.Brush.Style := bsSolid;
  C.FillRect(R);
  C.Font.Assign(Self.Font);
  C.Font.Height := -S96(11);
  TH := C.TextHeight('0');
  Plot := Rect(R.Left + S96(56), R.Top + TH + S96(8), R.Right - S96(44), R.Bottom - TH - S96(6));
  SetLength(FBarRects, Length(FBars));
  if (Length(FBars) = 0) or (Plot.Right - Plot.Left < 50) or (Plot.Bottom - Plot.Top < 30) then
    Exit;

  MaxKWh := 1;
  for I := 0 to High(FBars) do
  begin
    if not IsNan(FBars[I].ChargedWh) then MaxKWh := Max(MaxKWh, FBars[I].ChargedWh / 1000);
    if not IsNan(FBars[I].DischargedWh) then MaxKWh := Max(MaxKWh, FBars[I].DischargedWh / 1000);
  end;
  Step := NiceStep(MaxKWh, 4);
  MaxKWh := Ceil(MaxKWh / Step) * Step;

  C.Brush.Style := bsClear;
  C.Font.Color := clGrayText;
  C.Pen.Color := ColGridLines;
  V := 0;
  while V <= MaxKWh + 0.0001 do
  begin
    Y := Plot.Bottom - Round(V / MaxKWh * (Plot.Bottom - Plot.Top));
    C.Line(Plot.Left, Y, Plot.Right, Y);
    S := FormatFloat('0.##', V);
    C.TextOut(Plot.Left - C.TextWidth(S) - S96(4), Y - TH div 2, S);
    V := V + Step;
  end;
  C.TextOut(Plot.Left - C.TextWidth('kWh') - S96(4), R.Top + S96(2), 'kWh');
  C.Font.Color := clWindowText;
  C.TextOut(Plot.Left, R.Top + S96(2), Format(Tr('Energía cargada y descargada por día (últimos %d días)'), [BarDays]));

  Slot := (Plot.Right - Plot.Left) div Length(FBars);
  BW := Max(2, Slot * 2 div 5);
  for I := 0 to High(FBars) do
  begin
    X := Plot.Left + I * Slot;
    FBarRects[I] := Rect(X, Plot.Top, X + Slot, R.Bottom);
    if FBars[I].Day = Trunc(FDay) then
    begin
      C.Brush.Style := bsSolid;
      C.Brush.Color := TColor($F5E6D7);
      C.FillRect(X, Plot.Top, X + Slot, Plot.Bottom);
    end;
    C.Brush.Style := bsSolid;
    if (FBars[I].Samples > 0) and not IsNan(FBars[I].ChargedWh) then
    begin
      C.Brush.Color := ColCharge;
      W := Round(FBars[I].ChargedWh / 1000 / MaxKWh * (Plot.Bottom - Plot.Top));
      C.FillRect(X + Slot div 2 - BW, Plot.Bottom - W, X + Slot div 2, Plot.Bottom);
    end;
    if (FBars[I].Samples > 0) and not IsNan(FBars[I].DischargedWh) then
    begin
      C.Brush.Color := ColDischarge;
      W := Round(FBars[I].DischargedWh / 1000 / MaxKWh * (Plot.Bottom - Plot.Top));
      C.FillRect(X + Slot div 2, Plot.Bottom - W, X + Slot div 2 + BW, Plot.Bottom);
    end;
    { etiqueta del día cada pocos días (según el ancho) }
    C.Brush.Style := bsClear;
    C.Font.Color := clGrayText;
    S := FormatDateTime('dd"/"mm', FBars[I].Day);
    { una etiqueta cada pocos días, contando desde hoy hacia atrás para que hoy siempre la tenga }
    if (High(FBars) - I) mod Max(1, (C.TextWidth(S) + S96(8)) div Max(1, Slot) + 1) = 0 then
      C.TextOut(X + (Slot - C.TextWidth(S)) div 2, Plot.Bottom + S96(2), S);
  end;
  C.Pen.Color := clGray;
  C.Line(Plot.Left, Plot.Bottom, Plot.Right, Plot.Bottom);
end;

procedure THistoryForm.PbBarsMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  I: Integer;
begin
  for I := 0 to High(FBarRects) do
    if (I <= High(FBars)) and PtInRect(FBarRects[I], Point(X, Y)) then
    begin
      if FBars[I].Samples > 0 then
        SelectDay(FBars[I].Day);
      Exit;
    end;
end;

end.
