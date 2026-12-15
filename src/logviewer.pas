unit LogViewer;

{ Visor de los archivos de registro diarios: desplegable con las fechas disponibles
  (la más reciente primero), texto de solo lectura y copia al portapapeles. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, Graphics, Menus, LCLType,
  Clipbrd, LCLIntf, Logger, AppSettings, Lang, SysPlatform;

type
  TLogViewerForm = class(TForm)
  private
    CmbDate: TComboBox;
    Memo: TMemo;
    FFiles: TStringList;   { nombres de archivo, en el mismo orden que CmbDate }
    procedure ScanFiles;
    procedure LoadSelected;
    procedure CmbDateChange(Sender: TObject);
    procedure BtnRefreshClick(Sender: TObject);
    procedure BtnCopyClick(Sender: TObject);
    procedure BtnCopyAllClick(Sender: TObject);
    procedure BtnFolderClick(Sender: TObject);
    procedure MnuSelectAllClick(Sender: TObject);
    procedure MemoKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormCloseHandler(Sender: TObject; var CloseAction: TCloseAction);
  public
    constructor CreateViewer(AOwner: TComponent);
    destructor Destroy; override;
  end;

{ abre el visor (o lo trae al frente si ya está abierto); Modal para abrirlo desde un diálogo modal }
procedure ShowLogViewer(Modal: Boolean = False);

implementation

var
  Viewer: TLogViewerForm = nil;

function S96(X: Integer): Integer;
begin
  Result := (X * Screen.PixelsPerInch + 48) div 96;
end;

procedure ShowLogViewer(Modal: Boolean);
var
  F: TLogViewerForm;
begin
  if Modal then
  begin
    F := TLogViewerForm.CreateViewer(nil);
    try
      F.OnClose := nil;
      F.ShowModal;
    finally
      F.Free;
    end;
    Exit;
  end;
  if Viewer = nil then
    Viewer := TLogViewerForm.CreateViewer(Application);
  Viewer.Show;
  if Viewer.WindowState = wsMinimized then
    Viewer.WindowState := wsNormal;
  Viewer.BringToFront;
end;

{ TLogViewerForm }

constructor TLogViewerForm.CreateViewer(AOwner: TComponent);
var
  PnlTop: TPanel;
  L: TLabel;
  X: Integer;
  PM: TPopupMenu;
  MI: TMenuItem;

  function AddButton(const ACaption: string; W: Integer; Handler: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := PnlTop;
    Result.Caption := ACaption;
    Result.SetBounds(X, S96(6), S96(W), S96(25));
    Result.OnClick := Handler;
    Inc(X, S96(W) + S96(6));
  end;

begin
  inherited CreateNew(AOwner, 0);
  Caption := 'myMarstek - ' + Tr('Visor del registro');
  Position := poScreenCenter;
  Width := S96(760);
  Height := S96(480);
  Constraints.MinWidth := S96(560);
  Constraints.MinHeight := S96(240);
  OnClose := @FormCloseHandler;
  FFiles := TStringList.Create;

  PnlTop := TPanel.Create(Self);
  PnlTop.Parent := Self;
  PnlTop.Align := alTop;
  PnlTop.Height := S96(37);
  PnlTop.BevelOuter := bvNone;

  L := TLabel.Create(Self);
  L.Parent := PnlTop;
  L.Caption := Tr('Fecha:');
  L.Left := S96(8);
  L.Top := S96(10);

  CmbDate := TComboBox.Create(Self);
  CmbDate.Parent := PnlTop;
  CmbDate.Style := csDropDownList;
  CmbDate.DropDownCount := 20;
  CmbDate.SetBounds(L.Left + L.Canvas.TextWidth(L.Caption) + S96(8), S96(6), S96(170), S96(25));
  CmbDate.OnChange := @CmbDateChange;

  X := CmbDate.Left + CmbDate.Width + S96(10);
  AddButton(Tr('Actualizar'), 90, @BtnRefreshClick);
  AddButton(Tr('Copiar'), 80, @BtnCopyClick);
  AddButton(Tr('Copiar todo'), 100, @BtnCopyAllClick);
  AddButton(Tr('Abrir carpeta'), 110, @BtnFolderClick);

  Memo := TMemo.Create(Self);
  Memo.Parent := Self;
  Memo.Align := alClient;
  Memo.BorderSpacing.Around := S96(4);
  Memo.ReadOnly := True;
  Memo.ScrollBars := ssBoth;
  Memo.WordWrap := False;
  Memo.Font.Name := MonoFontName;
  Memo.Font.Height := -S96(13);
  Memo.Color := clWindow;
  Memo.OnKeyDown := @MemoKeyDown;

  PM := TPopupMenu.Create(Self);
  MI := TMenuItem.Create(PM);
  MI.Caption := Tr('Copiar');
  MI.ShortCut := ShortCut(VK_C, [ssCtrl]);
  MI.OnClick := @BtnCopyClick;
  PM.Items.Add(MI);
  MI := TMenuItem.Create(PM);
  MI.Caption := Tr('Copiar todo');
  MI.OnClick := @BtnCopyAllClick;
  PM.Items.Add(MI);
  MI := TMenuItem.Create(PM);
  MI.Caption := '-';
  PM.Items.Add(MI);
  MI := TMenuItem.Create(PM);
  MI.Caption := Tr('Seleccionar todo');
  MI.ShortCut := ShortCut(VK_A, [ssCtrl]);
  MI.OnClick := @MnuSelectAllClick;
  PM.Items.Add(MI);
  Memo.PopupMenu := PM;

  ScanFiles;
  if CmbDate.Items.Count > 0 then
    CmbDate.ItemIndex := 0;
  LoadSelected;
  ActiveControl := Memo;
end;

destructor TLogViewerForm.Destroy;
begin
  if Viewer = Self then
    Viewer := nil;
  FFiles.Free;
  inherited Destroy;
end;

procedure TLogViewerForm.FormCloseHandler(Sender: TObject; var CloseAction: TCloseAction);
begin
  CloseAction := caFree;
end;

procedure TLogViewerForm.ScanFiles;
var
  SR: TSearchRec;
  Names: TStringList;
  I, Y, M, D: Integer;
  DayStr, Txt: string;
begin
  Names := TStringList.Create;
  try
    if FindFirst(LogDir + LogFilePrefix + '*.log', faAnyFile, SR) = 0 then
    try
      repeat
        Names.Add(SR.Name);
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
    Names.Sort;   { AAAA-MM-DD ordena por fecha }
    FFiles.Clear;
    CmbDate.Items.Clear;
    for I := Names.Count - 1 downto 0 do
    begin
      DayStr := Copy(Names[I], Length(LogFilePrefix) + 1, 10);
      Y := StrToIntDef(Copy(DayStr, 1, 4), 0);
      M := StrToIntDef(Copy(DayStr, 6, 2), 0);
      D := StrToIntDef(Copy(DayStr, 9, 2), 0);
      if (Y < 2000) or (M < 1) or (M > 12) or (D < 1) or (D > 31) then
        Continue;
      Txt := FormatDateTime('dd"/"mm"/"yyyy', EncodeDate(Y, M, D));
      if EncodeDate(Y, M, D) = Date then
        Txt := Format(Tr('%s (hoy)'), [Txt]);
      FFiles.Add(LogDir + Names[I]);
      CmbDate.Items.Add(Txt);
    end;
  finally
    Names.Free;
  end;
end;

procedure TLogViewerForm.LoadSelected;
var
  FS: TFileStream;
  SL: TStringList;
begin
  Memo.Lines.BeginUpdate;
  try
    Memo.Clear;
    if CmbDate.ItemIndex < 0 then
    begin
      Memo.Lines.Add(Tr('No hay archivos de registro'));
      Exit;
    end;
    SL := TStringList.Create;
    try
      try
        { compartido: el registro puede estar escribiéndose a la vez }
        FS := TFileStream.Create(FFiles[CmbDate.ItemIndex], fmOpenRead or fmShareDenyNone);
        try
          SL.LoadFromStream(FS);
        finally
          FS.Free;
        end;
      except
        on E: Exception do
          SL.Text := E.Message;
      end;
      Memo.Lines.Assign(SL);
    finally
      SL.Free;
    end;
  finally
    Memo.Lines.EndUpdate;
  end;
  { ir al final (lo más reciente) }
  Memo.SelStart := Length(Memo.Text);
end;

procedure TLogViewerForm.CmbDateChange(Sender: TObject);
begin
  LoadSelected;
end;

procedure TLogViewerForm.BtnRefreshClick(Sender: TObject);
var
  Cur: string;
begin
  if CmbDate.ItemIndex >= 0 then
    Cur := FFiles[CmbDate.ItemIndex]
  else
    Cur := '';
  ScanFiles;
  CmbDate.ItemIndex := FFiles.IndexOf(Cur);
  if (CmbDate.ItemIndex < 0) and (CmbDate.Items.Count > 0) then
    CmbDate.ItemIndex := 0;
  LoadSelected;
end;

procedure TLogViewerForm.BtnCopyClick(Sender: TObject);
begin
  { la selección, o todo si no hay nada seleccionado }
  if Memo.SelLength > 0 then
    Clipboard.AsText := Memo.SelText
  else
    Clipboard.AsText := Memo.Text;
end;

procedure TLogViewerForm.BtnCopyAllClick(Sender: TObject);
begin
  Clipboard.AsText := Memo.Text;
end;

procedure TLogViewerForm.BtnFolderClick(Sender: TObject);
begin
  ForceDirectories(LogDir);
  OpenDocument(LogDir);
end;

procedure TLogViewerForm.MnuSelectAllClick(Sender: TObject);
begin
  Memo.SelectAll;
end;

procedure TLogViewerForm.MemoKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Shift = [ssCtrl]) and (Key = VK_A) then
  begin
    Memo.SelectAll;
    Key := 0;
  end
  else if (Shift = [ssCtrl]) and (Key = VK_C) then
  begin
    BtnCopyClick(nil);
    Key := 0;
  end
  else if Key = VK_F5 then
  begin
    BtnRefreshClick(nil);
    Key := 0;
  end
  else if Key = VK_ESCAPE then
    Close;
end;

end.
