unit ControlDlg;

{ Diálogo para cambiar el modo de trabajo de una batería (ES.SetMode):
  Automático, IA, Manual (franja horaria y días) o Pasivo (potencia fija durante un
  tiempo). Devuelve el JSON de la orden; el envío lo hace el hilo de la batería. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, Spin, Dialogs, Graphics,
  AppSettings, MarstekApi, Lang;

type
  { TControlForm }

  TControlForm = class(TForm)
  private
    FConfig: TBatteryConfig;
    RgMode: TRadioGroup;
    PnlManual, PnlPassive: TGroupBox;
    EdStart, EdEnd: TEdit;
    SpSlot, SpManPower, SpPasPower, SpDuration: TSpinEdit;
    CmbManDir, CmbPasDir: TComboBox;
    CbDays: array[0..6] of TCheckBox;
    procedure ModeClick(Sender: TObject);
    procedure BtnSendClick(Sender: TObject);
    function ValidTime(const S: string): Boolean;
  public
    Method, ParamsJson, OrderLabel: string;
    { Preselect: 0 Automático, 1 IA, 2 Manual, 3 Pasivo; -1 = el modo actual }
    constructor CreateControl(AOwner: TComponent; AConfig: TBatteryConfig; const CurrentMode: string;
      Preselect: Integer = -1);
  end;

implementation

uses
  BatteryView;

const
  DayNames: array[0..6] of string = ('L', 'M', 'X', 'J', 'V', 'S', 'D');

constructor TControlForm.CreateControl(AOwner: TComponent; AConfig: TBatteryConfig; const CurrentMode: string;
  Preselect: Integer);
var
  P: TPanel;
  L: TLabel;
  B: TButton;
  I, Y: Integer;

  function Lbl(AParent: TWinControl; const ACaption: string; X, AY: Integer): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.Parent := AParent;
    Result.Caption := ACaption;
    Result.Left := X;
    Result.Top := AY + S96(4);
  end;

  function Spin(AParent: TWinControl; X, AY, W, AMin, AMax, AValue: Integer): TSpinEdit;
  begin
    Result := TSpinEdit.Create(Self);
    Result.Parent := AParent;
    Result.SetBounds(X, AY, S96(W), S96(24));
    Result.MinValue := AMin;
    Result.MaxValue := AMax;
    Result.Value := AValue;
  end;

  function DirCombo(AParent: TWinControl; X, AY: Integer): TComboBox;
  begin
    Result := TComboBox.Create(Self);
    Result.Parent := AParent;
    Result.Style := csDropDownList;
    Result.Items.Add(Tr('Cargar la batería'));
    Result.Items.Add(Tr('Descargar a la casa'));
    Result.ItemIndex := 0;
    Result.SetBounds(X, AY, S96(170), S96(24));
  end;

begin
  inherited CreateNew(AOwner, 0);
  FConfig := AConfig;
  Caption := Format(Tr('Cambiar modo - %s'), [AConfig.DisplayName]);
  BorderStyle := bsDialog;
  Position := poMainFormCenter;
  ClientWidth := S96(520);
  ClientHeight := S96(410);

  RgMode := TRadioGroup.Create(Self);
  RgMode.Parent := Self;
  RgMode.Caption := Format(Tr('Modo (actual: %s)'), [ModeName(CurrentMode)]);
  RgMode.SetBounds(S96(8), S96(8), ClientWidth - S96(16), S96(70));
  RgMode.Columns := 4;
  RgMode.Items.Add(Tr('Automático'));
  RgMode.Items.Add(Tr('IA'));
  RgMode.Items.Add(Tr('Manual'));
  RgMode.Items.Add(Tr('Pasivo'));
  case LowerCase(CurrentMode) of
    'ai': RgMode.ItemIndex := 1;
    'manual': RgMode.ItemIndex := 2;
    'passive': RgMode.ItemIndex := 3;
  else
    RgMode.ItemIndex := 0;
  end;
  if (Preselect >= 0) and (Preselect <= 3) then
    RgMode.ItemIndex := Preselect;
  RgMode.OnClick := @ModeClick;

  { manual }
  PnlManual := TGroupBox.Create(Self);
  PnlManual.Parent := Self;
  PnlManual.Caption := Tr('Manual: franja horaria');
  PnlManual.SetBounds(S96(8), S96(86), ClientWidth - S96(16), S96(150));
  Y := S96(4);
  Lbl(PnlManual, Tr('Desde'), S96(10), Y);
  EdStart := TEdit.Create(Self);
  EdStart.Parent := PnlManual;
  EdStart.SetBounds(S96(70), Y, S96(60), S96(24));
  EdStart.Text := '00:00';
  Lbl(PnlManual, Tr('hasta'), S96(142), Y);
  EdEnd := TEdit.Create(Self);
  EdEnd.Parent := PnlManual;
  EdEnd.SetBounds(S96(195), Y, S96(60), S96(24));
  EdEnd.Text := '23:59';
  Lbl(PnlManual, Tr('Franja'), S96(275), Y);
  SpSlot := Spin(PnlManual, S96(335), Y, 60, 0, 9, 1);
  SpSlot.Hint := Tr('Número de franja de la programación manual (0–9)');
  Inc(Y, S96(32));
  Lbl(PnlManual, Tr('Días'), S96(10), Y);
  for I := 0 to 6 do
  begin
    CbDays[I] := TCheckBox.Create(Self);
    CbDays[I].Parent := PnlManual;
    CbDays[I].Caption := Tr(DayNames[I]);
    CbDays[I].Left := S96(70) + I * S96(48);
    CbDays[I].Top := Y + S96(2);
    CbDays[I].Checked := True;
  end;
  Inc(Y, S96(32));
  CmbManDir := DirCombo(PnlManual, S96(10), Y);
  SpManPower := Spin(PnlManual, S96(190), Y, 80, 0, 10000, 0);
  Lbl(PnlManual, 'W', S96(276), Y);
  L := Lbl(PnlManual, Tr('0 W = en espera'), S96(300), Y);
  L.Font.Color := clGrayText;

  { pasivo }
  PnlPassive := TGroupBox.Create(Self);
  PnlPassive.Parent := Self;
  PnlPassive.Caption := Tr('Pasivo: potencia fija durante un tiempo');
  PnlPassive.SetBounds(S96(8), S96(244), ClientWidth - S96(16), S96(110));
  Y := S96(4);
  CmbPasDir := DirCombo(PnlPassive, S96(10), Y);
  SpPasPower := Spin(PnlPassive, S96(190), Y, 80, 0, 10000, 800);
  Lbl(PnlPassive, 'W', S96(276), Y);
  Inc(Y, S96(34));
  Lbl(PnlPassive, Tr('Duración (s)'), S96(10), Y);
  SpDuration := Spin(PnlPassive, S96(190), Y, 80, 60, 86400, 3600);
  L := Lbl(PnlPassive, Tr('al terminar vuelve sola al modo anterior'), S96(280), Y);
  L.Font.Color := clGrayText;

  P := TPanel.Create(Self);
  P.Parent := Self;
  P.Align := alBottom;
  P.Height := S96(44);
  P.BevelOuter := bvNone;
  P.Caption := '';
  B := TButton.Create(Self);
  B.Parent := P;
  B.Caption := Tr('Cancelar');
  B.Cancel := True;
  B.ModalResult := mrCancel;
  B.SetBounds(ClientWidth - S96(100), S96(9), S96(90), S96(27));
  B := TButton.Create(Self);
  B.Parent := P;
  B.Caption := Tr('Enviar');
  B.Default := True;
  B.OnClick := @BtnSendClick;
  B.SetBounds(ClientWidth - S96(196), S96(9), S96(90), S96(27));
  ShowHint := True;
  ModeClick(nil);
end;

procedure TControlForm.ModeClick(Sender: TObject);
var
  I: Integer;
begin
  for I := 0 to PnlManual.ControlCount - 1 do
    PnlManual.Controls[I].Enabled := RgMode.ItemIndex = 2;
  for I := 0 to PnlPassive.ControlCount - 1 do
    PnlPassive.Controls[I].Enabled := RgMode.ItemIndex = 3;
end;

function TControlForm.ValidTime(const S: string): Boolean;
var
  H, M: Integer;
begin
  Result := (Length(S) = 5) and (S[3] = ':') and TryStrToInt(Copy(S, 1, 2), H) and
    TryStrToInt(Copy(S, 4, 2), M) and (H >= 0) and (H <= 23) and (M >= 0) and (M <= 59);
end;

procedure TControlForm.BtnSendClick(Sender: TObject);
var
  Mask, I, P: Integer;
  Dir: string;
begin
  Method := 'ES.SetMode';
  case RgMode.ItemIndex of
    0:
      begin
        ParamsJson := SetModeAuto;
        OrderLabel := Tr('modo Automático');
      end;
    1:
      begin
        ParamsJson := SetModeAI;
        OrderLabel := Tr('modo IA');
      end;
    2:
      begin
        if not ValidTime(Trim(EdStart.Text)) or not ValidTime(Trim(EdEnd.Text)) then
        begin
          MessageDlg(Caption, Tr('Las horas deben tener el formato HH:MM.'), mtError, [mbOK], 0);
          Exit;
        end;
        Mask := 0;
        for I := 0 to 6 do
          if CbDays[I].Checked then
            Mask := Mask or (1 shl I);
        if Mask = 0 then
        begin
          MessageDlg(Caption, Tr('Elija al menos un día.'), mtError, [mbOK], 0);
          Exit;
        end;
        { la API usa potencia negativa para cargar y positiva para descargar }
        P := SpManPower.Value;
        if CmbManDir.ItemIndex = 0 then
        begin
          P := -P;
          Dir := Tr('carga');
        end
        else
          Dir := Tr('descarga');
        ParamsJson := SetModeManual(SpSlot.Value, Trim(EdStart.Text), Trim(EdEnd.Text), Mask, P);
        OrderLabel := Format(Tr('modo Manual %s–%s, %s %d W'), [Trim(EdStart.Text), Trim(EdEnd.Text),
          Dir, SpManPower.Value]);
      end;
    3:
      begin
        P := SpPasPower.Value;
        if CmbPasDir.ItemIndex = 0 then
        begin
          P := -P;
          Dir := Tr('carga');
        end
        else
          Dir := Tr('descarga');
        ParamsJson := SetModePassive(P, SpDuration.Value);
        OrderLabel := Format(Tr('modo Pasivo, %s %d W durante %d s'), [Dir, SpPasPower.Value, SpDuration.Value]);
      end;
  else
    Exit;
  end;
  if MessageDlg(Caption, Format(Tr('¿Enviar a %s la orden: %s?'), [FConfig.DisplayName, OrderLabel]),
    mtConfirmation, [mbYes, mbNo], 0) = mrYes then
    ModalResult := mrOk;
end;

end.
