unit MkGauge;

{ Indicador analógico tipo reloj (arco de 240º) o pila, dibujado con el Canvas de LCL }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, Graphics, Controls, Types;

type
  { gmSymmetric: rojo en los extremos, verde en el centro (tensiones, frecuencia)
    gmAscending: rojo abajo, verde arriba (carga de batería)
    gmDescending: verde abajo, rojo arriba (temperatura)
    gmBipolar: cero en el centro (gris); NegColor a la izquierda y PosColor a la
      derecha: potencia de la batería y de la red }
  TGaugeMode = (gmSymmetric, gmAscending, gmDescending, gmBipolar);

  { gsDial: reloj de aguja; gsBattery: barra vertical con forma de pila }
  TGaugeStyle = (gsDial, gsBattery);

  { TMkGauge }

  TMkGauge = class(TCustomControl)
  private
    FTitle: string;
    FUnits: string;
    FSubText: string;
    FMin, FMax, FValue: Double;
    FMode: TGaugeMode;
    FDivisions: Integer;
    FValueFormat: string;
    FStyle: TGaugeStyle;
    FNegColor, FPosColor: TColor;
    { SubText partido en líneas (separador: LineEnding) }
    SubTextLines: TStringList;
    procedure SetValue(V: Double);
    procedure SetUnits(const S: string);
    procedure PaintFrameAndTitle(out TitleH: Integer);
    procedure PaintDial;
    procedure PaintBattery;
    procedure SetSubText(const S: string);
    function ZoneColor(F: Double): TColor;
  protected
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetRange(AMin, AMax: Double);
    property Title: string read FTitle write FTitle;
    property Units: string read FUnits write SetUnits;
    property Style: TGaugeStyle read FStyle write FStyle;
    { elige un número de divisiones que dé marcas redondas }
    procedure AutoDivisions;
    property SubText: string read FSubText write SetSubText;
    property Value: Double read FValue write SetValue;  { NaN = sin dato }
    property Mode: TGaugeMode read FMode write FMode;
    property NegColor: TColor read FNegColor write FNegColor;
    property PosColor: TColor read FPosColor write FPosColor;
    property Divisions: Integer read FDivisions write FDivisions;
    property ValueFormat: string read FValueFormat write FValueFormat;
    property RangeMin: Double read FMin;
    property RangeMax: Double read FMax;
  end;

implementation

const
  START_ANGLE = 210.0;
  SWEEP = 240.0;

function Blend(C1, C2: TColor; T: Double): TColor;
var
  R1, G1, B1, R2, G2, B2: Byte;
begin
  T := EnsureRange(T, 0, 1);
  RedGreenBlue(ColorToRGB(C1), R1, G1, B1);
  RedGreenBlue(ColorToRGB(C2), R2, G2, B2);
  Result := RGBToColor(Round(R1 + (R2 - R1) * T), Round(G1 + (G2 - G1) * T),
    Round(B1 + (B2 - B1) * T));
end;

{ TMkGauge }

constructor TMkGauge.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  DoubleBuffered := True;
  FMin := 0;
  FMax := 100;
  FValue := NaN;
  FDivisions := 5;
  FValueFormat := '0';
  FNegColor := TColor($C8781E);
  FPosColor := TColor($1E8CF0);
  Color := clWindow;
  ParentColor := False;
  SubTextLines := TStringList.Create;
end;

destructor TMkGauge.Destroy;
begin
  SubTextLines.Free;
  inherited Destroy;
end;

procedure TMkGauge.SetRange(AMin, AMax: Double);
begin
  if AMax <= AMin then
    AMax := AMin + 1;
  if (AMin <> FMin) or (AMax <> FMax) then
  begin
    FMin := AMin;
    FMax := AMax;
    Invalidate;
  end;
end;

procedure TMkGauge.SetValue(V: Double);
begin
  if (IsNan(V) and IsNan(FValue)) or (V = FValue) then
    Exit;
  FValue := V;
  Invalidate;
end;

procedure TMkGauge.SetUnits(const S: string);
begin
  if S <> FUnits then
  begin
    FUnits := S;
    Invalidate;
  end;
end;

procedure TMkGauge.AutoDivisions;
const
  Cand: array[0..4] of Integer = (6, 5, 4, 8, 3);
  Nice: array[0..6] of Double = (1, 2, 2.5, 5, 10, 20, 25);
var
  I, J: Integer;
  Step, Mag: Double;
begin
  for I := Low(Cand) to High(Cand) do
  begin
    Step := (FMax - FMin) / Cand[I];
    if Step <= 0 then
      Break;
    Mag := Power(10, Floor(Log10(Step)));
    { paso redondo: múltiplo entero de su potencia de 10 (90, 100, 250...) o valor "bonito" }
    J := 0;
    if SameValue(Frac(Step / Mag + 1E-9), 0, 1E-6) then
      J := -1
    else
      for J := Low(Nice) to High(Nice) do
        if SameValue(Step, Nice[J] * Mag, Step * 1E-6) then
          Break;
    if (J = -1) or ((J <= High(Nice)) and SameValue(Step, Nice[Min(J, High(Nice))] * Mag, Step * 1E-6)) then
      begin
        if FDivisions <> Cand[I] then
        begin
          FDivisions := Cand[I];
          Invalidate;
        end;
        Exit;
      end;
  end;
  FDivisions := 5;
end;

procedure TMkGauge.SetSubText(const S: string);
begin
  if S <> FSubText then
  begin
    FSubText := S;
    SubTextLines.Text := S;
    Invalidate;
  end;
end;

function TMkGauge.ZoneColor(F: Double): TColor;
const
  CRed = TColor($2828C8);     { BGR }
  COlive = TColor($1E8C96);
  CGreen = TColor($32A028);
  CNeutral = TColor($B4B4B4);
var
  D: Double;
begin
  if FMode = gmBipolar then
  begin
    { cero (centro del rango) en gris; se intensifica hacia los extremos }
    if FMax > FMin then
      D := (F * (FMax - FMin) + FMin) / Max(Abs(FMin), Abs(FMax))
    else
      D := 0;
    if D < 0 then
      Exit(Blend(CNeutral, FNegColor, Min(1, -D * 1.6)))
    else
      Exit(Blend(CNeutral, FPosColor, Min(1, D * 1.6)));
  end;
  case FMode of
    gmSymmetric: D := Abs(F - 0.5) * 2;   { 0 centro, 1 extremos }
    gmAscending: D := 1 - F;
  else
    D := F;
  end;
  if D <= 0.45 then
    Result := CGreen
  else if D <= 0.75 then
    Result := Blend(CGreen, COlive, (D - 0.45) / 0.30)
  else
    Result := Blend(COlive, CRed, (D - 0.75) / 0.25);
end;

procedure TMkGauge.Paint;
begin
  if FStyle = gsBattery then
    PaintBattery
  else
    PaintDial;
end;

procedure TMkGauge.PaintFrameAndTitle(out TitleH: Integer);
var
  R: TRect;
  TW: Integer;
begin
  R := ClientRect;
  with Canvas do
  begin
    Brush.Color := Color;
    Brush.Style := bsSolid;
    Pen.Color := clBtnShadow;
    Pen.Width := 1;
    Rectangle(R);
    Font.Assign(Self.Font);
    Font.Style := [];
    Font.Height := -EnsureRange(Min(R.Width div 16, R.Height div 13), 11, 26);
    Font.Color := clWindowText;
    TitleH := TextHeight('Ag');
    Brush.Style := bsClear;
    TW := TextWidth(FTitle);
    TextOut((R.Width - TW) div 2, TitleH div 3, FTitle);
  end;
end;

procedure TMkGauge.PaintBattery;
var
  R: TRect;
  TitleH, Top0, Bot0, AvailH, BodyW, BodyH, BX, BY, TermW, TermH, FillTop, I, Y, TW, TH,
    ValH, SubH, LblX: Integer;
  F: Double;
  HasVal: Boolean;
  S: string;
begin
  R := ClientRect;
  PaintFrameAndTitle(TitleH);
  with Canvas do
  begin
    { reservar abajo el valor y el subtítulo }
    Font.Style := [fsBold];
    Font.Height := -EnsureRange(R.Height div 11, 12, 30);
    ValH := TextHeight('0');
    Font.Style := [];
    Font.Height := -EnsureRange(R.Height div 17, 10, 20);
    SubH := TextHeight('0');

    Top0 := TitleH * 3 div 2 + 4;
    Bot0 := R.Height - ValH - SubH - 10;
    AvailH := Bot0 - Top0;
    if AvailH < 30 then
      Exit;
    TermH := Max(4, AvailH div 14);
    BodyH := AvailH - TermH;
    BodyW := Min(R.Width div 3, Round(BodyH * 0.55));
    BX := (R.Width - BodyW) div 2;
    BY := Top0 + TermH;
    TermW := BodyW * 2 div 5;

    HasVal := not IsNan(FValue);
    if HasVal then
      F := EnsureRange((FValue - FMin) / (FMax - FMin), 0, 1)
    else
      F := 0;

    { borne y carcasa }
    Brush.Style := bsSolid;
    Brush.Color := TColor($505050);
    Pen.Color := TColor($505050);
    Pen.Width := 1;
    RoundRect(BX + (BodyW - TermW) div 2, Top0, BX + (BodyW + TermW) div 2, BY + 3, 4, 4);
    Pen.Width := Max(2, BodyW div 22);
    Brush.Color := TColor($F4F4F4);
    RoundRect(BX, BY, BX + BodyW, BY + BodyH, BodyW div 6, BodyW div 6);

    { relleno según la carga }
    I := Pen.Width + 2;
    FillTop := BY + BodyH - I - Round((BodyH - 2 * I) * F);
    if HasVal and (F > 0) then
    begin
      Brush.Color := ZoneColor(F);
      Pen.Style := psClear;
      Rectangle(BX + I, FillTop, BX + BodyW - I + 1, BY + BodyH - I + 1);
      Pen.Style := psSolid;
    end;
    { separaciones cada 10 % }
    Pen.Width := 1;
    Pen.Color := TColor($F4F4F4);
    for I := 1 to 9 do
    begin
      Y := BY + BodyH - (Pen.Width + 2) - Round((BodyH - 2 * (Pen.Width + 2)) * I / 10);
      Line(BX + 4, Y, BX + BodyW - 4, Y);
    end;

    { escala a la izquierda: 0, 25, 50, 75, 100 }
    Font.Style := [];
    Font.Height := -EnsureRange(R.Height div 22, 9, 16);
    Font.Color := clWindowText;
    Brush.Style := bsClear;
    Pen.Color := clBlack;
    for I := 0 to 4 do
    begin
      Y := BY + BodyH - 4 - Round((BodyH - 8) * I / 4);
      Line(BX - 8, Y, BX - 2, Y);
      S := FormatFloat('0.#', FMin + (FMax - FMin) * I / 4);
      TW := TextWidth(S);
      TH := TextHeight(S);
      LblX := BX - 11 - TW;
      TextOut(LblX, Y - TH div 2, S);
    end;

    { valor y subtítulo }
    Font.Style := [fsBold];
    Font.Height := -EnsureRange(R.Height div 11, 12, 30);
    if HasVal then
      S := FormatFloat(FValueFormat, FValue) + ' ' + FUnits
    else
      S := '-- ' + FUnits;
    TW := TextWidth(S);
    TextOut((R.Width - TW) div 2, Bot0 + 4, S);
    if FSubText <> '' then
    begin
      Font.Style := [];
      Font.Height := -EnsureRange(R.Height div 17, 10, 20);
      Y := Bot0 + 4 + ValH;
      for I := 0 to SubTextLines.Count - 1 do
      begin
        S := SubTextLines[I];
        TW := TextWidth(S);
        TextOut((R.Width - TW) div 2, Y, S);
        Inc(Y, TextHeight('Ag'));  { también las líneas vacías ocupan su alto }
      end;
    end;
  end;
end;

procedure TMkGauge.PaintDial;
var
  R: TRect;
  CX, CY, Rad, RIn, ROut, I, Steps, TW, TH, LblR, PenW, Y, SubLines: Integer;
  A, F, Rd, Ca, Sa, TotF: Double;
  S: string;
  Pts: array[0..3] of TPoint;
  NeedleLen, NeedleW: Double;
  HasVal: Boolean;
  TitleH: Integer;
begin
  R := ClientRect;
  PaintFrameAndTitle(TitleH);
  with Canvas do
  begin
    Brush.Style := bsClear;
    { geometría del dial: arriba hacen falta ~1,28 radios (etiquetas) y abajo ~0,75 (textos) }
    { cada línea de subtítulo adicional necesita ~0,17 radios más abajo }
    SubLines := SubTextLines.Count;
    TotF := 1.88 + 0.17 * Max(1, SubLines);
    Rad := Round(Min(R.Width * 0.34, (R.Height - TitleH * 4 div 3 - 6) / TotF));
    if Rad < 20 then
      Exit;
    CX := R.Width div 2;
    CY := TitleH * 4 div 3 + Round(Rad * 1.3) +
      Max(0, (R.Height - TitleH * 4 div 3 - Round(Rad * TotF)) div 2);
    ROut := Rad;
    RIn := Rad - Max(6, Rad div 7);

    { escala de color: segmentos radiales }
    Steps := 60;
    PenW := Max(2, Round(Rad * 2 * Pi * SWEEP / 360 / Steps * 0.55));
    for I := 0 to Steps do
    begin
      F := I / Steps;
      A := DegToRad(START_ANGLE - SWEEP * F);
      SinCos(A, Sa, Ca);
      Pen.Color := ZoneColor(F);
      Pen.Width := PenW;
      Pen.EndCap := pecFlat;
      Line(CX + Round(RIn * Ca), CY - Round(RIn * Sa), CX + Round(ROut * Ca), CY - Round(ROut * Sa));
    end;

    { marcas principales y etiquetas }
    Font.Height := -Max(9, Rad div 7);
    Pen.Color := clBlack;
    Pen.Width := Max(2, Rad div 40);
    LblR := ROut + TextHeight('0') * 9 div 10;
    for I := 0 to FDivisions do
    begin
      F := I / FDivisions;
      A := DegToRad(START_ANGLE - SWEEP * F);
      SinCos(A, Sa, Ca);
      Line(CX + Round((RIn - Rad div 12) * Ca), CY - Round((RIn - Rad div 12) * Sa),
        CX + Round(ROut * Ca), CY - Round(ROut * Sa));
      S := FormatFloat('0.#', FMin + (FMax - FMin) * F);
      TW := TextWidth(S);
      TH := TextHeight(S);
      TextOut(CX + Round(LblR * Ca) - TW div 2, CY - Round(LblR * Sa) - TH div 2, S);
    end;

    { aguja }
    HasVal := not IsNan(FValue);
    if HasVal then
      F := EnsureRange((FValue - FMin) / (FMax - FMin), -0.03, 1.03)
    else
      F := 0;
    A := DegToRad(START_ANGLE - SWEEP * F);
    SinCos(A, Sa, Ca);
    NeedleLen := RIn - Rad / 10;
    NeedleW := Max(3, Rad / 14);
    Pts[0] := Point(CX + Round(NeedleLen * Ca), CY - Round(NeedleLen * Sa));
    Pts[1] := Point(CX + Round(NeedleW * Sa), CY + Round(NeedleW * Ca));
    Pts[2] := Point(CX - Round(NeedleLen * 0.12 * Ca), CY + Round(NeedleLen * 0.12 * Sa));
    Pts[3] := Point(CX - Round(NeedleW * Sa), CY - Round(NeedleW * Ca));
    Brush.Style := bsSolid;
    if HasVal then
      Brush.Color := TColor($707070)
    else
      Brush.Color := TColor($C8C8C8);
    Pen.Color := TColor($404040);
    Pen.Width := 1;
    Polygon(Pts);
    Brush.Color := TColor($909090);
    Rd := NeedleW * 1.6;
    Ellipse(CX - Round(Rd), CY - Round(Rd), CX + Round(Rd), CY + Round(Rd));

    { valor }
    Brush.Style := bsClear;
    Font.Style := [fsBold];
    Font.Height := -Max(11, Rad div 5);
    if HasVal then
      S := FormatFloat(FValueFormat, FValue) + ' ' + FUnits
    else
      S := '-- ' + FUnits;
    TW := TextWidth(S);
    TH := TextHeight(S);
    TextOut(CX - TW div 2, CY + Round(Rd) + Rad div 6, S);

    if FSubText <> '' then
    begin
      Font.Style := [];
      Font.Height := -Max(10, Rad div 7);
      Y := CY + Round(Rd) + Rad div 6 + TH;
      for I := 0 to SubLines - 1 do
      begin
        S := SubTextLines[I];
        TW := TextWidth(S);
        TextOut(CX - TW div 2, Y, S);
        Inc(Y, TextHeight('Ag'));  { también las líneas vacías ocupan su alto }
      end;
    end;
  end;
end;

end.
