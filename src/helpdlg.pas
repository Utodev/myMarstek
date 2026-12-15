unit HelpDlg;

{ Ayuda > Cómo activar la API local: pasos para activar la Open API en la app de
  Marstek y añadir la batería en myMarstek. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, Graphics, Lang;

procedure ShowApiHelp(AOwner: TComponent);

implementation

uses
  BatteryView;

procedure ShowApiHelp(AOwner: TComponent);
var
  F: TForm;
  M: TMemo;
  P: TPanel;
  B: TButton;
  S: TStringList;
begin
  S := TStringList.Create;
  F := TForm.CreateNew(AOwner, 0);
  try
    S.Add(Tr('myMarstek habla con la batería directamente por la red de casa (UDP), sin pasar por la nube. Para ello hay que activar en la batería la API local (Open API):'));
    S.Add('');
    S.Add('1. ' + Tr('Abra la app de Marstek en el móvil con la cuenta a la que está vinculada la batería.'));
    S.Add('2. ' + Tr('Entre en la batería y abra su configuración (icono de engranaje o «...», según la versión de la app).'));
    S.Add('3. ' + Tr('Busque la opción «Open API» (puede llamarse también «API local») y actívela.'));
    S.Add('4. ' + Tr('Deje el puerto UDP en 30000 (o anote el que aparezca) y guarde.'));
    S.Add('5. ' + Tr('Averigüe la IP de la batería en el router (o en la app). Conviene reservarle una IP fija en el router para que no cambie.'));
    S.Add('6. ' + Tr('En myMarstek, Configuración > Opciones > Baterías: pulse Añadir, escriba la IP y el puerto y pulse «Probar conexión».'));
    S.Add('');
    S.Add(Tr('Si la opción no aparece:'));
    S.Add('- ' + Tr('Actualice la app de Marstek y el firmware de la batería: la Open API solo existe en firmwares recientes.'));
    S.Add('- ' + Tr('En algunos modelos o firmwares hay que pedir al soporte de Marstek que la habilite.'));
    S.Add('');
    S.Add(Tr('Si la batería no responde:'));
    S.Add('- ' + Tr('El ordenador y la batería deben estar en la misma red. Algunos routers aíslan los dispositivos Wi-Fi entre sí (aislamiento de clientes o red de invitados).'));
    S.Add('- ' + Tr('Compruebe que el cortafuegos del ordenador permite a myMarstek usar la red.'));
    S.Add('- ' + Tr('La batería responde despacio y a veces pierde la primera petición; myMarstek vuelve a intentarlo solo. No baje el intervalo de consulta de 30 s: si se le pregunta muy a menudo, se satura.'));
    S.Add('- ' + Tr('Si sigue sin responder, desactive y vuelva a activar la Open API en la app de Marstek.'));

    F.Caption := Tr('Cómo activar la API local');
    F.BorderStyle := bsSizeable;
    F.Position := poMainFormCenter;
    F.ClientWidth := S96(560);
    F.ClientHeight := S96(470);

    P := TPanel.Create(F);
    P.Parent := F;
    P.Align := alBottom;
    P.Height := S96(44);
    P.BevelOuter := bvNone;
    P.Caption := '';
    B := TButton.Create(F);
    B.Parent := P;
    B.Caption := Tr('Cerrar');
    B.Cancel := True;
    B.Default := True;
    B.ModalResult := mrOk;
    B.Width := S96(90);
    B.Align := alRight;
    B.BorderSpacing.Around := S96(8);

    M := TMemo.Create(F);
    M.Parent := F;
    M.Align := alClient;
    M.BorderSpacing.Around := S96(8);
    M.ReadOnly := True;
    M.WordWrap := True;
    M.ScrollBars := ssAutoVertical;
    M.Color := clWindow;
    M.Lines.Assign(S);
    M.SelStart := 0;

    F.ActiveControl := B;
    F.ShowModal;
  finally
    F.Free;
    S.Free;
  end;
end;

end.
