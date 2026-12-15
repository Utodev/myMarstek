unit Lang;

{ Traducción de la interfaz. El texto en español es la clave: Tr(texto) devuelve
  la traducción al idioma activo. Las tablas se generan desde lang/translations.tsv
  con lang/gen_lang.py (crea src/langdata.inc). El idioma se fija al arrancar. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

type
  TLangCode = (lcEN, lcES, lcFR, lcIT, lcDE, lcNL, lcRO, lcPT, lcGL, lcCA, lcEU);

const
  LangCodes: array[TLangCode] of string = ('en', 'es', 'fr', 'it', 'de', 'nl', 'ro', 'pt',
    'gl', 'ca', 'eu');
  LangNativeNames: array[TLangCode] of string = ('English', 'Español', 'Français', 'Italiano',
    'Deutsch', 'Nederlands', 'Română', 'Português', 'Galego', 'Català', 'Euskara');

function Tr(const S: string): string;
{ Code: '' o 'auto' = idioma del sistema; si no, uno de LangCodes }
procedure SetLanguage(const Code: string);
function DetectLanguage: TLangCode;
function CurrentLanguage: TLangCode;
function LangFromCode(const Code: string; out L: TLangCode): Boolean;
{ traduce los botones estándar de los diálogos de LCL (Sí/No/Aceptar/Cancelar) }
procedure TranslateLCLDialogs;

implementation

uses
  Contnrs, SysPlatform;

{$I langdata.inc}

var
  Map: TFPStringHashTable = nil;
  Cur: TLangCode = lcES;

function LangFromCode(const Code: string; out L: TLangCode): Boolean;
var
  C: TLangCode;
begin
  for C := Low(TLangCode) to High(TLangCode) do
    if SameText(Code, LangCodes[C]) then
    begin
      L := C;
      Exit(True);
    end;
  Result := False;
end;

function DetectLanguage: TLangCode;
begin
  { idioma de la interfaz del sistema; si no es uno de los soportados, inglés }
  if not LangFromCode(SystemLanguageCode, Result) then
    Result := lcEN;
end;

procedure SetLanguage(const Code: string);
var
  L: TLangCode;
  I: Integer;
begin
  if (Code = '') or SameText(Code, 'auto') or not LangFromCode(Code, L) then
    L := DetectLanguage;
  Cur := L;
  FreeAndNil(Map);
  if L = lcES then
    Exit;
  Map := TFPStringHashTable.CreateWith(1024, @RSHash);
  for I := Low(LangTable) to High(LangTable) do
    if LangTable[I][L] <> '' then
      Map.Add(LangTable[I][lcES], LangTable[I][L]);
end;

function TranslateLCLStr(Name, Value: AnsiString; Hash: Longint; Arg: Pointer): AnsiString;
var
  N: string;
begin
  Result := Value;
  N := LowerCase(Name);
  if N = 'lclstrconsts.rsmbyes' then
    Result := '&' + Tr('Sí')
  else if N = 'lclstrconsts.rsmbno' then
    Result := '&' + Tr('No')
  else if N = 'lclstrconsts.rsmbok' then
    Result := '&' + Tr('Aceptar')
  else if N = 'lclstrconsts.rsmbcancel' then
    Result := Tr('Cancelar');
end;

procedure TranslateLCLDialogs;
begin
  SetUnitResourceStrings('lclstrconsts', @TranslateLCLStr, nil);
end;

function CurrentLanguage: TLangCode;
begin
  Result := Cur;
end;

function Tr(const S: string): string;
begin
  Result := S;
  if Map <> nil then
  begin
    Result := Map.Items[S];
    if Result = '' then
      Result := S;
  end;
end;

finalization
  FreeAndNil(Map);

end.
