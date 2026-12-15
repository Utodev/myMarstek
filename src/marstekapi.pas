unit MarstekApi;

{ API local (Open API) de las baterías Marstek Venus: JSON-RPC sobre UDP, puerto 30000.

  La batería responde mal: a menudo ignora el primer paquete, contesta "Parse error"
  o no contesta. Por eso cada petición se reenvía cada 1,5 s dentro de un intento de
  5 s, y se repite el intento varias veces. La respuesta se reconoce por su contenido
  (el "id" de la respuesta es un contador de la batería, no el de la petición).

  TUdpClient: socket UDP (Winsock en Windows, sockets BSD en Linux/macOS).
  TMarstekThread: hilo por batería. La batería se satura con muchas peticiones y se
  duerme enseguida (el primer paquete tras un rato suele perderse), así que en cada
  ciclo solo se pide ES.GetStatus y, como mucho, UNA consulta secundaria por turnos
  (EM.GetStatus, ES.GetMode, Bat.GetStatus, BLE.GetStatus), cada una
  con su periodo. Sin respuesta, el intervalo crece hasta 5 min. También envía las
  órdenes ES.SetMode que pida la interfaz. Comunica con el hilo principal
  mediante una cola de eventos (FetchEvents). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs, Math, DateUtils, fpjson, jsonparser,
  {$IFDEF WINDOWS}WinSock2,{$ELSE}BaseUnix, Sockets,{$ENDIF}
  Logger, Lang;

type
  EMarstekError = class(Exception);

  TMkState = (msDisconnected, msConnecting, msConnected, msStopped);

  { Últimos datos conocidos de una batería. NaN / '' / -1 = sin dato.
    Las marcas de tiempo (…Time) son 0 mientras no se haya leído ese grupo. }
  TMarstekData = record
    { ES.GetStatus }
    Device: string;            { campo "src": modelo y MAC, p. ej. "VenusE 3.0-18cedff57bec" }
    Soc: Double;               { % }
    CapacityWh: Double;        { bat_cap: capacidad nominal }
    PvPower: Double;           { W }
    OngridPower: Double;       { W; > 0 la batería entrega a la casa, < 0 carga }
    OffgridPower: Double;      { W, salida de emergencia }
    TotalPv, TotalGridOut, TotalGridIn, TotalLoad: Double;  { contadores, unidades del equipo }
    StatusTime: TDateTime;
    { ES.GetMode }
    Mode: string;
    ModeTime: TDateTime;
    { Bat.GetStatus }
    BatTemp: Double;           { ºC }
    BatEnergyWh: Double;       { bat_capacity: energía almacenada ahora }
    RatedWh: Double;           { rated_capacity }
    ChargeFlag, DischargeFlag: Integer;  { -1 desconocido, 0 no permitido, 1 permitido }
    BatTime: TDateTime;
    { EM.GetStatus (medidor de red / pinza CT) }
    CtState: Integer;          { -1 desconocido, 0 no conectado, 1 conectado }
    PhaseA, PhaseB, PhaseC, MeterPower: Double;  { W; > 0 importando de la red }
    MeterTime: TDateTime;
    { BLE.GetStatus }
    BleMac: string;
    { estadística de comunicación (peticiones, respondidas al primer intento, fallidas) }
    Requests, FirstTry, Failed: Integer;
  end;

  TMkEventKind = (ekLog, ekState, ekData, ekCommand);

  TMkEvent = record
    Kind: TMkEventKind;
    Level: TLogLevel;
    State: TMkState;
    Ok: Boolean;
    Text: string;
    Data: TMarstekData;
  end;
  TMkEventArray = array of TMkEvent;

  TMkConnParams = record
    Host: string;
    Port: Word;
    PollMs: Integer;
  end;

  TStopCheck = function: Boolean of object;

  { TUdpClient }

  TUdpClient = class
  private
    FSock: {$IFDEF WINDOWS}TSocket{$ELSE}cint{$ENDIF};
    FAddr: {$IFDEF WINDOWS}TSockAddrIn{$ELSE}TInetSockAddr{$ENDIF};
  public
    constructor Create(const Host: string; Port: Word);
    destructor Destroy; override;
    procedure Send(const S: string);
    { espera hasta TimeoutMs una respuesta; False si no llega }
    function Receive(TimeoutMs: Integer; out S: string): Boolean;
  end;

  { TMarstekThread }

  TMarstekThread = class(TThread)
  private
    FParams: TMkConnParams;
    FLock: TCriticalSection;
    FEvents: TMkEventArray;
    FCount: Integer;
    FWake: PRTLEvent;
    FData: TMarstekData;
    FRaw: TStringList;          { método=última respuesta (para "ver datos en bruto") }
    FCmdMethod, FCmdParams, FCmdLabel: string;
    FKick: LongInt;
    FNoMeter, FNoBat, FNoMode, FNoBle: Boolean;
    procedure Push(const E: TMkEvent);
    procedure Log(Level: TLogLevel; const Msg: string);
    procedure SetState(S: TMkState);
    procedure SendData;
    function WaitMs(Ms: Int64): Boolean;
    function StopRequested: Boolean;
    function HasCommand: Boolean;
    function Query(Udp: TUdpClient; const Method: string; Attempts: Integer;
      out Res: TJSONObject; out Unsupported: Boolean): Boolean;
    function RunCommand(Udp: TUdpClient): Boolean;
    procedure PollSecondary(Udp: TUdpClient; var NextMeter, NextMode, NextBat: TDateTime);
  protected
    procedure Execute; override;
  public
    constructor Create(const P: TMkConnParams);
    destructor Destroy; override;
    procedure RequestStop;
    { consultar ya, sin esperar al intervalo }
    procedure Kick;
    { encola una orden (p. ej. ES.SetMode); el resultado llega como evento ekCommand }
    procedure PostCommand(const Method, ParamsJson, ALabel: string);
    function FetchEvents(out Events: TMkEventArray): Boolean;
    { texto de las últimas respuestas recibidas (copia, segura entre hilos) }
    function RawText: string;
  end;

const
  MkStateNames: array[TMkState] of string =
    ('Sin respuesta', 'Conectando', 'Conectado', 'Detenido');
  DefaultMarstekPort = 30000;

function EmptyMarstekData: TMarstekData;

{ Envía una petición y espera la respuesta (con reintentos). Devuelve el objeto
  "result" con el campo "src" añadido (el llamador lo libera) o lanza EMarstekError.
  Para usar fuera del hilo (prueba de conexión en Opciones). }
function MarstekCall(const Host: string; Port: Word; const Method, ParamsJson: string;
  Attempts: Integer; out RawResp: string): TJSONObject;

{ JSON de "params" de ES.SetMode }
function SetModeAuto: string;
function SetModeAI: string;
function SetModePassive(PowerW, DurationSec: Integer): string;
function SetModeManual(Slot: Integer; const StartHHMM, EndHHMM: string; WeekMask, PowerW: Integer): string;

implementation

const
  ATTEMPT_MS = 5000;     { espera máxima por intento }
  RESEND_MS = 1500;      { reenvío dentro del intento: la batería suele ignorar el primer paquete }
  SLICE_MS = 250;        { comprobar la petición de parada cada 250 ms }
  OFFLINE_AFTER = 3;     { ciclos seguidos sin ES.GetStatus para pasar a "sin respuesta" }
  GAP_MS = 500;          { pausa entre las dos peticiones de un ciclo }
  MIN_POLL_MS = 15000;   { intervalo mínimo entre ciclos }
  MAX_BACKOFF_MS = 300000;  { sin respuesta: el intervalo crece hasta 5 min }
  { periodos de las consultas secundarias (s) }
  METER_EVERY = 60;
  MODE_EVERY = 300;
  BAT_EVERY = 300;
  RETRY_SECONDARY = 120; { si una secundaria falla, no repetirla hasta pasados 2 min }

var
  ReqId: LongInt = 0;

{$IFDEF WINDOWS}
var
  WsaData: TWSAData;
  WsaOk: Boolean = False;
{$ELSE}
const
  INVALID_SOCKET = -1;

type
  PAddrInfo = ^TAddrInfo;
  TAddrInfo = record
    ai_flags, ai_family, ai_socktype, ai_protocol: cint;
    ai_addrlen: TSocklen;
    {$IF DEFINED(DARWIN) or DEFINED(BSD)}
    ai_canonname: PChar;
    ai_addr: PSockAddr;
    {$ELSE}
    ai_addr: PSockAddr;
    ai_canonname: PChar;
    {$ENDIF}
    ai_next: PAddrInfo;
  end;

function getaddrinfo(Node, Service: PChar; Hints: PAddrInfo; var Res: PAddrInfo): cint;
  cdecl; external 'c' name 'getaddrinfo';
procedure freeaddrinfo(Res: PAddrInfo); cdecl; external 'c' name 'freeaddrinfo';
{$ENDIF}

function EmptyMarstekData: TMarstekData;
begin
  Result := Default(TMarstekData);
  Result.Soc := NaN;
  Result.CapacityWh := NaN;
  Result.PvPower := NaN;
  Result.OngridPower := NaN;
  Result.OffgridPower := NaN;
  Result.TotalPv := NaN;
  Result.TotalGridOut := NaN;
  Result.TotalGridIn := NaN;
  Result.TotalLoad := NaN;
  Result.BatTemp := NaN;
  Result.BatEnergyWh := NaN;
  Result.RatedWh := NaN;
  Result.ChargeFlag := -1;
  Result.DischargeFlag := -1;
  Result.CtState := -1;
  Result.PhaseA := NaN;
  Result.PhaseB := NaN;
  Result.PhaseC := NaN;
  Result.MeterPower := NaN;
end;

{ ---- JSON ---- }

function JNum(O: TJSONObject; const Key: string): Double;
var
  D: TJSONData;
begin
  Result := NaN;
  if O = nil then
    Exit;
  D := O.Find(Key);
  if (D <> nil) and (D.JSONType = jtNumber) then
    Result := D.AsFloat;
end;

function JStr(O: TJSONObject; const Key: string): string;
var
  D: TJSONData;
begin
  Result := '';
  if O = nil then
    Exit;
  D := O.Find(Key);
  if (D <> nil) and not (D.JSONType in [jtNull, jtObject, jtArray]) then
    Result := D.AsString;
end;

function JFlag(O: TJSONObject; const Key: string): Integer;
var
  D: TJSONData;
begin
  Result := -1;
  if O = nil then
    Exit;
  D := O.Find(Key);
  if D = nil then
    Exit;
  case D.JSONType of
    jtBoolean: Result := Ord(D.AsBoolean);
    jtNumber: Result := Ord(D.AsFloat <> 0);
  end;
end;

{ campo que identifica la respuesta de cada método: al reenviar puede llegar la
  respuesta tardía de otra petición }
function ReplyKey(const Method: string): string;
begin
  case Method of
    'ES.GetStatus': Result := 'total_grid_input_energy';
    'ES.GetMode': Result := '"mode"';
    'Bat.GetStatus': Result := 'rated_capacity';
    'EM.GetStatus': Result := 'ct_state';
    'BLE.GetStatus': Result := 'ble_mac';
    'ES.SetMode': Result := 'set_result';
  else
    Result := '';
  end;
end;

function ReplyMatches(const Method, Txt: string): Boolean;
var
  K: string;
begin
  K := ReplyKey(Method);
  Result := (K = '') or (Pos('Parse', Txt) > 0) or (Pos('"error"', Txt) > 0) or (Pos(K, Txt) > 0);
end;

function BuildRequest(const Method, ParamsJson: string): string;
var
  Id: LongInt;
begin
  Id := InterLockedIncrement(ReqId) mod 100000;
  Result := Format('{"id":%d,"method":"%s","params":%s}', [Id, Method, ParamsJson]);
end;

function SetModeAuto: string;
begin
  Result := '{"id":0,"config":{"mode":"Auto","auto_cfg":{"enable":1}}}';
end;

function SetModeAI: string;
begin
  Result := '{"id":0,"config":{"mode":"AI","ai_cfg":{"enable":1}}}';
end;

function SetModePassive(PowerW, DurationSec: Integer): string;
begin
  Result := Format('{"id":0,"config":{"mode":"Passive","passive_cfg":{"power":%d,"cd_time":%d}}}',
    [PowerW, DurationSec]);
end;

function SetModeManual(Slot: Integer; const StartHHMM, EndHHMM: string; WeekMask, PowerW: Integer): string;
begin
  Result := Format('{"id":0,"config":{"mode":"Manual","manual_cfg":{"time_num":%d,"start_time":"%s",' +
    '"end_time":"%s","week_set":%d,"power":%d,"enable":1}}}',
    [Slot, StartHHMM, EndHHMM, WeekMask, PowerW]);
end;

{ ---- UDP ---- }

constructor TUdpClient.Create(const Host: string; Port: Word);
{$IFDEF WINDOWS}
var
  HE: PHostEnt;
begin
  inherited Create;
  FSock := INVALID_SOCKET;
  FillChar(FAddr, SizeOf(FAddr), 0);
  FAddr.sin_family := AF_INET;
  FAddr.sin_port := htons(Port);
  FAddr.sin_addr.S_addr := inet_addr(PChar(Host));
  if (Host = '') or (FAddr.sin_addr.S_addr = u_long(INADDR_NONE)) then
  begin
    HE := gethostbyname(PChar(Host));
    if (HE = nil) or (HE^.h_addr_list = nil) or (HE^.h_addr_list^ = nil) then
      raise EMarstekError.CreateFmt(Tr('No se puede resolver el host "%s"'), [Host]);
    FAddr.sin_addr := PInAddr(HE^.h_addr_list^)^;
  end;
  FSock := socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
  if FSock = INVALID_SOCKET then
    raise EMarstekError.CreateFmt(Tr('Error de socket %d'), [WSAGetLastError]);
end;
{$ELSE}
var
  Hints: TAddrInfo;
  Res: PAddrInfo;
begin
  inherited Create;
  FSock := INVALID_SOCKET;
  FillChar(Hints, SizeOf(Hints), 0);
  Hints.ai_family := AF_INET;
  Hints.ai_socktype := SOCK_DGRAM;
  Res := nil;
  if (Host = '') or (getaddrinfo(PChar(Host), nil, @Hints, Res) <> 0) or (Res = nil) or
    (Res^.ai_addr = nil) then
  begin
    if Res <> nil then
      freeaddrinfo(Res);
    raise EMarstekError.CreateFmt(Tr('No se puede resolver el host "%s"'), [Host]);
  end;
  FillChar(FAddr, SizeOf(FAddr), 0);
  Move(Res^.ai_addr^, FAddr, SizeOf(FAddr));
  freeaddrinfo(Res);
  FAddr.sin_family := AF_INET;
  FAddr.sin_port := htons(Port);
  FSock := fpSocket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
  if FSock < 0 then
  begin
    FSock := INVALID_SOCKET;
    raise EMarstekError.CreateFmt(Tr('Error de socket %d'), [fpgeterrno]);
  end;
end;
{$ENDIF}

destructor TUdpClient.Destroy;
begin
  if FSock <> INVALID_SOCKET then
    {$IFDEF WINDOWS}closesocket(FSock){$ELSE}fpClose(FSock){$ENDIF};
  FSock := INVALID_SOCKET;
  inherited Destroy;
end;

procedure TUdpClient.Send(const S: string);
var
  R: Integer;
begin
  {$IFDEF WINDOWS}
  R := sendto(FSock, PChar(S), Length(S), 0, PSockAddr(@FAddr), SizeOf(FAddr));
  if R = SOCKET_ERROR then
    raise EMarstekError.CreateFmt(Tr('Error de socket %d'), [WSAGetLastError]);
  {$ELSE}
  R := fpSendTo(FSock, PChar(S), Length(S), 0, PSockAddr(@FAddr), SizeOf(FAddr));
  if R < 0 then
    raise EMarstekError.CreateFmt(Tr('Error de socket %d'), [fpgeterrno]);
  {$ENDIF}
end;

function TUdpClient.Receive(TimeoutMs: Integer; out S: string): Boolean;
var
  Buf: array[0..8191] of Char;
  R: Integer;
  TV: TTimeVal;
  RS: TFDSet;
begin
  S := '';
  Result := False;
  TV.tv_sec := TimeoutMs div 1000;
  TV.tv_usec := (TimeoutMs mod 1000) * 1000;
  {$IFDEF WINDOWS}
  FD_ZERO(RS);
  FD_SET(FSock, RS);
  R := select(0, @RS, nil, nil, @TV);
  if R <= 0 then
    Exit;
  { WSAECONNRESET (ICMP "puerto inalcanzable") se trata como "sin respuesta" }
  R := recvfrom(FSock, Buf, SizeOf(Buf), 0, nil, nil);
  {$ELSE}
  fpFD_ZERO(RS);
  fpFD_SET(FSock, RS);
  R := fpSelect(FSock + 1, @RS, nil, nil, @TV);
  if R <= 0 then
    Exit;
  R := fpRecvFrom(FSock, @Buf[0], SizeOf(Buf), 0, nil, nil);
  {$ENDIF}
  if R <= 0 then
    Exit;
  SetString(S, PChar(@Buf[0]), R);
  Result := True;
end;

{ Una petición con reintentos. True y el texto de la respuesta, o False con el
  motivo en Err. Unsupported: la batería contestó "Method not found". }
function DoRequest(Udp: TUdpClient; const Method, ParamsJson: string; Attempts: Integer;
  StopCheck: TStopCheck; out Txt, Err: string; out Unsupported: Boolean; out Tries: Integer): Boolean;
var
  Payload, Got, R: string;
  A: Integer;
  Deadline, SliceEnd, T: QWord;
  J, E: TJSONData;
begin
  Result := False;
  Unsupported := False;
  Txt := '';
  Err := '';
  Tries := 0;
  Payload := BuildRequest(Method, ParamsJson);
  for A := 0 to Attempts - 1 do
  begin
    if Assigned(StopCheck) and StopCheck() then
      Exit;
    if A > 0 then
    begin
      T := GetTickCount64 + QWord(A * 500);
      while GetTickCount64 < T do
      begin
        if Assigned(StopCheck) and StopCheck() then
          Exit;
        Sleep(50);
      end;
    end;
    Tries := A + 1;
    Got := '';
    Deadline := GetTickCount64 + ATTEMPT_MS;
    repeat
      Udp.Send(Payload);
      SliceEnd := Min(GetTickCount64 + RESEND_MS, Deadline);
      while (Got = '') and (GetTickCount64 < SliceEnd) do
      begin
        if Assigned(StopCheck) and StopCheck() then
          Exit;
        if Udp.Receive(Min(SLICE_MS, Max(1, Integer(SliceEnd - GetTickCount64))), R) then
          if ReplyMatches(Method, R) then
            Got := R;
      end;
    until (Got <> '') or (GetTickCount64 >= Deadline);
    if Got = '' then
    begin
      Err := Tr('tiempo de espera agotado');
      Continue;
    end;
    if Pos('Parse', Got) > 0 then
    begin
      Err := 'parse error';
      Continue;
    end;
    try
      J := GetJSON(Got);
    except
      on Ex: Exception do
      begin
        Err := Format(Tr('respuesta no válida: %s'), [Ex.Message]);
        Continue;
      end;
    end;
    try
      if not (J is TJSONObject) then
      begin
        Err := Tr('respuesta no válida');
        Continue;
      end;
      E := TJSONObject(J).Find('error');
      if E <> nil then
      begin
        if E is TJSONObject then
        begin
          Err := JStr(TJSONObject(E), 'message');
          if JNum(TJSONObject(E), 'code') = -32601 then
          begin
            Unsupported := True;
            Exit;
          end;
        end
        else
          Err := E.AsJSON;
        Continue;
      end;
      if not (TJSONObject(J).Find('result') is TJSONObject) then
      begin
        Err := Tr('respuesta no válida');
        Continue;
      end;
      Txt := Got;
      Exit(True);
    finally
      J.Free;
    end;
  end;
end;

{ objeto "result" de una respuesta ya validada por DoRequest (el llamador lo libera) }
function ParseResult(const Txt: string; out Src: string): TJSONObject;
var
  J: TJSONData;
begin
  J := GetJSON(Txt);
  try
    Src := JStr(TJSONObject(J), 'src');
    Result := TJSONObject(TJSONObject(J).Extract('result'));
  finally
    J.Free;
  end;
end;

function MarstekCall(const Host: string; Port: Word; const Method, ParamsJson: string;
  Attempts: Integer; out RawResp: string): TJSONObject;
var
  Udp: TUdpClient;
  Err, Src: string;
  Uns: Boolean;
  Tries: Integer;
begin
  Udp := TUdpClient.Create(Host, Port);
  try
    if not DoRequest(Udp, Method, ParamsJson, Attempts, nil, RawResp, Err, Uns, Tries) then
    begin
      if Uns then
        raise EMarstekError.CreateFmt(Tr('%s: método no admitido por la batería'), [Method]);
      raise EMarstekError.CreateFmt('%s: %s', [Method, Err]);
    end;
    Result := ParseResult(RawResp, Src);
    Result.Add('src', Src);
  finally
    Udp.Free;
  end;
end;

{ TMarstekThread }

constructor TMarstekThread.Create(const P: TMkConnParams);
begin
  FParams := P;
  if FParams.PollMs < MIN_POLL_MS then
    FParams.PollMs := MIN_POLL_MS;
  FLock := TCriticalSection.Create;
  FWake := RTLEventCreate;
  FRaw := TStringList.Create;
  FData := EmptyMarstekData;
  inherited Create(False);
end;

destructor TMarstekThread.Destroy;
begin
  inherited Destroy;
  FRaw.Free;
  RTLEventDestroy(FWake);
  FLock.Free;
end;

procedure TMarstekThread.RequestStop;
begin
  Terminate;
  RTLEventSetEvent(FWake);
end;

procedure TMarstekThread.Kick;
begin
  InterLockedExchange(FKick, 1);
  RTLEventSetEvent(FWake);
end;

procedure TMarstekThread.PostCommand(const Method, ParamsJson, ALabel: string);
begin
  FLock.Enter;
  try
    FCmdMethod := Method;
    FCmdParams := ParamsJson;
    FCmdLabel := ALabel;
  finally
    FLock.Leave;
  end;
  RTLEventSetEvent(FWake);
end;

function TMarstekThread.StopRequested: Boolean;
begin
  Result := Terminated;
end;

function TMarstekThread.HasCommand: Boolean;
begin
  FLock.Enter;
  try
    Result := FCmdMethod <> '';
  finally
    FLock.Leave;
  end;
end;

procedure TMarstekThread.Push(const E: TMkEvent);
begin
  FLock.Enter;
  try
    if FCount >= 500 then
      Exit;
    if FCount >= Length(FEvents) then
      SetLength(FEvents, FCount * 2 + 16);
    FEvents[FCount] := E;
    Inc(FCount);
  finally
    FLock.Leave;
  end;
end;

function TMarstekThread.FetchEvents(out Events: TMkEventArray): Boolean;
begin
  FLock.Enter;
  try
    Events := Copy(FEvents, 0, FCount);
    FCount := 0;
  finally
    FLock.Leave;
  end;
  Result := Length(Events) > 0;
end;

function TMarstekThread.RawText: string;
var
  I: Integer;
begin
  Result := '';
  FLock.Enter;
  try
    for I := 0 to FRaw.Count - 1 do
      Result := Result + '== ' + FRaw.Names[I] + ' ==' + LineEnding +
        StringReplace(FRaw.ValueFromIndex[I], #1, LineEnding, [rfReplaceAll]) + LineEnding + LineEnding;
  finally
    FLock.Leave;
  end;
end;

procedure TMarstekThread.Log(Level: TLogLevel; const Msg: string);
var
  E: TMkEvent;
begin
  E := Default(TMkEvent);
  E.Kind := ekLog;
  E.Level := Level;
  E.Text := Msg;
  Push(E);
end;

procedure TMarstekThread.SetState(S: TMkState);
var
  E: TMkEvent;
begin
  E := Default(TMkEvent);
  E.Kind := ekState;
  E.State := S;
  Push(E);
end;

procedure TMarstekThread.SendData;
var
  E: TMkEvent;
  I: Integer;
begin
  { solo se conserva el dato más reciente pendiente }
  FLock.Enter;
  try
    for I := FCount - 1 downto 0 do
      if FEvents[I].Kind = ekData then
      begin
        FEvents[I].Data := FData;
        Exit;
      end;
  finally
    FLock.Leave;
  end;
  E := Default(TMkEvent);
  E.Kind := ekData;
  E.Data := FData;
  Push(E);
end;

function TMarstekThread.WaitMs(Ms: Int64): Boolean;
begin
  if not Terminated then
    RTLEventWaitFor(FWake, Ms);
  RTLEventResetEvent(FWake);
  Result := not Terminated;
end;

function TMarstekThread.Query(Udp: TUdpClient; const Method: string; Attempts: Integer;
  out Res: TJSONObject; out Unsupported: Boolean): Boolean;
var
  Txt, Err, Src: string;
  Tries: Integer;
begin
  Res := nil;
  Inc(FData.Requests);
  Result := DoRequest(Udp, Method, '{"id":0}', Attempts, @StopRequested, Txt, Err, Unsupported, Tries);
  if Terminated then
    Exit(False);
  if not Result then
  begin
    Inc(FData.Failed);
    if Unsupported then
      Log(llDebug, Format(Tr('%s: método no admitido por la batería'), [Method]))
    else
      Log(llDebug, Format(Tr('%s sin respuesta tras %d intentos (%s)'), [Method, Tries, Err]));
    Exit;
  end;
  if Tries <= 1 then
    Inc(FData.FirstTry)
  else
    Log(llDebug, Format(Tr('%s: respuesta en el intento %d'), [Method, Tries]));
  FLock.Enter;
  try
    FRaw.Values[Method] := StringReplace(StringReplace(Txt, #13, '', [rfReplaceAll]), #10, #1, [rfReplaceAll]);
  finally
    FLock.Leave;
  end;
  Res := ParseResult(Txt, Src);
  if Src <> '' then
    FData.Device := Src;
end;

function TMarstekThread.RunCommand(Udp: TUdpClient): Boolean;
var
  M, P, L, Txt, Err, Src: string;
  Uns, Ok: Boolean;
  Tries: Integer;
  E: TMkEvent;
  R: TJSONObject;
begin
  FLock.Enter;
  try
    M := FCmdMethod;
    P := FCmdParams;
    L := FCmdLabel;
    FCmdMethod := '';
  finally
    FLock.Leave;
  end;
  Result := M <> '';
  if not Result then
    Exit;
  Log(llNotice, Format(Tr('Enviando orden: %s'), [L]));
  Log(llDebug, M + ' ' + P);
  Ok := DoRequest(Udp, M, P, 5, @StopRequested, Txt, Err, Uns, Tries);
  if Terminated then
    Exit;
  if Ok then
  begin
    R := ParseResult(Txt, Src);
    try
      Ok := JFlag(R, 'set_result') = 1;
      if not Ok then
        Err := Txt;
    finally
      R.Free;
    end;
  end
  else if Uns then
    Err := Tr('método no admitido por la batería');
  E := Default(TMkEvent);
  E.Kind := ekCommand;
  E.Ok := Ok;
  E.Text := L;
  if Ok then
    Log(llNotice, Format(Tr('Orden aceptada por la batería: %s (intento %d)'), [L, Tries]))
  else
  begin
    Log(llError, Format(Tr('La batería no confirmó la orden %s: %s'), [L, Err]));
    E.Text := L + ': ' + Err;
  end;
  Push(E);
end;

{ Como mucho UNA consulta secundaria por ciclo, la más prioritaria de las que
  tocan: modo (cada 5 min o tras una orden), medidor de red (cada minuto), batería
  (cada 5 min) y BLE (una vez). Un solo intento: si falla se
  deja para más tarde, sin insistir. }
procedure TMarstekThread.PollSecondary(Udp: TUdpClient; var NextMeter, NextMode, NextBat: TDateTime);
var
  R: TJSONObject;
  Uns: Boolean;
  N: TDateTime;
begin
  N := Now;
  if Terminated then
    Exit;
  if not FNoMode and (N >= NextMode) then
  begin
    Sleep(GAP_MS);
    if Query(Udp, 'ES.GetMode', 1, R, Uns) then
    try
      FData.Mode := JStr(R, 'mode');
      FData.ModeTime := Now;
      NextMode := IncSecond(Now, MODE_EVERY);
    finally
      R.Free;
    end
    else
    begin
      FNoMode := Uns;
      NextMode := IncSecond(Now, RETRY_SECONDARY);
    end;
  end
  else if not FNoMeter and (N >= NextMeter) then
  begin
    Sleep(GAP_MS);
    if Query(Udp, 'EM.GetStatus', 1, R, Uns) then
    try
      FData.CtState := Round(JNum(R, 'ct_state'));
      FData.PhaseA := JNum(R, 'a_power');
      FData.PhaseB := JNum(R, 'b_power');
      FData.PhaseC := JNum(R, 'c_power');
      FData.MeterPower := JNum(R, 'total_power');
      FData.MeterTime := Now;
      NextMeter := IncSecond(Now, METER_EVERY);
    finally
      R.Free;
    end
    else
    begin
      FNoMeter := Uns;
      NextMeter := IncSecond(Now, RETRY_SECONDARY);
    end;
  end
  else if not FNoBat and (N >= NextBat) then
  begin
    Sleep(GAP_MS);
    if Query(Udp, 'Bat.GetStatus', 1, R, Uns) then
    try
      FData.BatTemp := JNum(R, 'bat_temp');
      FData.BatEnergyWh := JNum(R, 'bat_capacity');
      FData.RatedWh := JNum(R, 'rated_capacity');
      FData.ChargeFlag := JFlag(R, 'charg_flag');
      FData.DischargeFlag := JFlag(R, 'dischrg_flag');
      FData.BatTime := Now;
      NextBat := IncSecond(Now, BAT_EVERY);
    finally
      R.Free;
    end
    else
    begin
      FNoBat := Uns;
      NextBat := IncSecond(Now, RETRY_SECONDARY);
    end;
  end
  else if not FNoBle and (FData.BleMac = '') then
  begin
    Sleep(GAP_MS);
    if Query(Udp, 'BLE.GetStatus', 1, R, Uns) then
    try
      FData.BleMac := JStr(R, 'ble_mac');
    finally
      R.Free;
    end
    else
      FNoBle := True;   { dato accesorio: no se vuelve a pedir }
  end;
end;

procedure TMarstekThread.Execute;
const
  SUMMARY_INTERVAL = 10 / (24 * 60);   { resumen de una caída larga cada 10 min }
var
  Udp: TUdpClient;
  R: TJSONObject;
  Uns, Online, Ok: Boolean;
  Fails, FailTotal: Integer;
  NextMeter, NextMode, NextBat, DownSince, LastSummary: TDateTime;
  Interval: Int64;
  Endpoint: string;
  T0: QWord;
  Wait: Int64;
begin
  Endpoint := Format('%s:%d', [FParams.Host, FParams.Port]);
  Online := False;
  Fails := 0;
  FailTotal := 0;
  NextMeter := 0;
  NextMode := 0;
  NextBat := 0;
  DownSince := 0;
  Interval := FParams.PollMs;
  LastSummary := 0;
  Udp := nil;
  SetState(msConnecting);
  try
    while not Terminated do
    begin
      T0 := GetTickCount64;
      try
        if Udp = nil then
          Udp := TUdpClient.Create(FParams.Host, FParams.Port);
        if RunCommand(Udp) then
          NextMode := 0;   { comprobar el modo nuevo en este mismo ciclo }
        if Terminated then
          Break;

        Ok := Query(Udp, 'ES.GetStatus', 2, R, Uns);
        if Terminated then
          Break;
        if Ok then
        begin
          try
            FData.Soc := JNum(R, 'bat_soc');
            FData.CapacityWh := JNum(R, 'bat_cap');
            FData.PvPower := JNum(R, 'pv_power');
            FData.OngridPower := JNum(R, 'ongrid_power');
            FData.OffgridPower := JNum(R, 'offgrid_power');
            FData.TotalPv := JNum(R, 'total_pv_energy');
            FData.TotalGridOut := JNum(R, 'total_grid_output_energy');
            FData.TotalGridIn := JNum(R, 'total_grid_input_energy');
            FData.TotalLoad := JNum(R, 'total_load_energy');
            FData.StatusTime := Now;
          finally
            R.Free;
          end;
          Fails := 0;
          Interval := FParams.PollMs;
          if not Online then
          begin
            Online := True;
            DownSince := 0;
            SetState(msConnected);
            Log(llNotice, Format(Tr('Batería %s respondiendo (%s)'), [Endpoint, FData.Device]));
          end;
          PollSecondary(Udp, NextMeter, NextMode, NextBat);
          if not Terminated then
            SendData;
        end
        else
        begin
          Inc(Fails);
          Inc(FailTotal);
          { sin respuesta: espaciar las consultas para no saturarla }
          if Fails >= 2 then
            Interval := Min(MAX_BACKOFF_MS, Interval * 2);
          if Fails = OFFLINE_AFTER then
          begin
            DownSince := Now;
            LastSummary := Now;
            FailTotal := Fails;
            SetState(msDisconnected);
            if Online then
              Log(llWarning, Format(Tr('La batería %s ha dejado de responder'), [Endpoint]))
            else
              Log(llError, Format(Tr('La batería %s no responde'), [Endpoint]));
            Online := False;
          end
          else if (DownSince > 0) and (Now - LastSummary >= SUMMARY_INTERVAL) then
          begin
            { no saturar el registro mientras siga sin responder }
            LastSummary := Now;
            Log(llNotice, Format(Tr('La batería %s sigue sin responder desde %s (%d consultas fallidas)'),
              [Endpoint, FormatDateTime('dd"/"mm"/"yyyy hh:nn:ss', DownSince), FailTotal]));
          end;
        end;
      except
        on E: Exception do
        begin
          { error de socket o de resolución de nombre: se reintenta con un socket nuevo }
          FreeAndNil(Udp);
          Log(llError, Format(Tr('Error de comunicación con %s: %s'), [Endpoint, E.Message]));
          if Online then
          begin
            Online := False;
            SetState(msDisconnected);
          end;
          if not WaitMs(10000) then
            Break;
          Continue;
        end;
      end;
      if InterLockedExchange(FKick, 0) <> 0 then
      begin
        { "actualizar ahora": solo ES.GetStatus + la secundaria que toque }
        Interval := FParams.PollMs;
        Continue;
      end;
      if HasCommand then
        Continue;   { una orden pendiente se atiende enseguida }
      Wait := Interval - Int64(GetTickCount64 - T0);
      if Wait < 2000 then
        Wait := 2000;
      if not WaitMs(Wait) then
        Break;
    end;
  finally
    Udp.Free;
    SetState(msStopped);
  end;
end;

{$IFDEF WINDOWS}
initialization
  WsaOk := WSAStartup($0202, WsaData) = 0;

finalization
  if WsaOk then
    WSACleanup;
{$ENDIF}

end.
