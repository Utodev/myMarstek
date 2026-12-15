# myMarstek — monitor y control de baterías Marstek Venus (Lazarus / Free Pascal)

Aplicación para **Windows, Linux y macOS** que consulta una o varias baterías Marstek Venus por su
**API local** (Open API: JSON sobre UDP, puerto 30000), muestra el estado puntual y acumulado, guarda un
historial con gráficos y permite cambiar el modo de trabajo. Se minimiza a la bandeja del sistema y puede
arrancar con la sesión.

La API local (Open API) debe estar activada en la app de Marstek: los pasos están en
*Ayuda → Cómo activar la API local*.

## Compilar

Requiere Lazarus 2.2+ con FPC 3.2.2. Solo usa LCL y FCL, sin paquetes extra.

| Plataforma | Orden | Resultado |
|---|---|---|
| Windows (Lazarus 2.2.6 win32) | `C:\lazarus\lazbuild.exe myMarstek.lpi` (desde WSL: `/mnt/c/lazarus/lazbuild.exe myMarstek.lpi`) | `bin\myMarstek.exe` |
| Linux (GTK2; probado en WSL con Lazarus 3.0) | `./build-linux.sh` (requiere `sudo apt install lazarus libgtk2.0-dev`) | `bin/linux/myMarstek` |
| macOS (Cocoa; en un Mac con Lazarus 3+ y Xcode CLT) | `./build-macos.sh` | `bin/macos/myMarstek.app` |

Parámetros opcionales: `--options[=N]` abre Opciones (N = pestaña), `--history` abre el historial,
`--log` abre el visor del registro, `--snapshot=archivo.png` guarda a los 40 s una imagen de cada ventana
abierta (para pruebas).

## Qué muestra

Una pestaña por batería (el icono de la pestaña: verde cargando, naranja descargando, azul en reposo,
rojo sin respuesta):

* **Relojes (2 × 2)**: carga (SOC) con la energía almacenada, potencia de la batería (+ carga, − descarga),
  medidor de red (pinza CT; + importa, − exporta) y energía disponible por encima del SOC mínimo con el
  tiempo restante.
* **Estado**: cargando/descargando/en reposo, modo (Automático, IA, Manual, Pasivo), tiempo hasta lleno o
  hasta el SOC mínimo, última lectura.
* **Energía**: almacenada, disponible, cargada y descargada hoy, totales de los contadores de la batería y
  rendimiento (descargada / cargada).
* **Equipo**: modelo y MAC (`src`), IP y porcentaje de peticiones respondidas.

La temperatura y la señal Wi-Fi que da la batería no son fiables y no se muestran.

El icono de la bandeja es una pila con la carga conjunta de todas las baterías; el texto emergente resume
cada una. Avisos (globo de la bandeja): carga baja, batería llena, batería sin respuesta y cambios de modo.

## Historial

*Archivo → Historial...* (Ctrl+H). Un CSV por batería y día en `history/<id>/AAAA-MM-DD.csv` dentro del
directorio de datos, con una fila por minuto: `time;soc;bat_w;grid_w;temp;in_wh;out_wh;mode`. La ventana
muestra el día (potencia de la batería, red y SOC) y las barras de energía cargada/descargada de los
últimos 30 días (pulsar una barra abre ese día). Se conservan 730 días (configurable; 0 = sin límite).

## Cambiar el modo

Cada pestaña tiene encima de los relojes una barra de modo (el botón del modo actual aparece pulsado):

* **Automático** e **IA**: un clic (y confirmar).
* **Manual / Pasivo...** (pulsado también en modo Pasivo): abre el diálogo completo (también en *Batería → Cambiar modo...*, Ctrl+M), con
  franjas horarias, días y potencia.

Todo envía `ES.SetMode` y pide confirmación.

## Peticiones a la batería

La batería se satura si se le pregunta mucho y se duerme enseguida (el primer paquete suele perderse). Por
eso, en cada ciclo (30 s por defecto, mínimo 15 s) solo se pide `ES.GetStatus` y como mucho **una**
consulta más, por turnos: `ES.GetMode` cada 5 min (o justo después de una orden), `EM.GetStatus` cada
minuto, `Bat.GetStatus` cada 5 min y `BLE.GetStatus` una vez. Cada petición se reenvía a los 1,5 s dentro
de un intento de 5 s. Si no responde, el intervalo se duplica hasta 5 min.

## Estructura

| Archivo | Contenido |
|---|---|
| `src/marstekapi.pas` | UDP (Winsock / sockets BSD), JSON, reintentos y hilo de consulta por batería |
| `src/batteryview.pas` | Vista de una batería: indicadores, datos y relojes |
| `src/mkgauge.pas` | Reloj analógico (con modo bipolar) y pila |
| `src/history.pas` | Grabación del historial por minuto, lectura y resúmenes diarios |
| `src/historyform.pas` | Ventana de historial con los gráficos |
| `src/controldlg.pas` | Diálogo de cambio de modo |
| `src/optionsdlg.pas` | Opciones: Baterías, Parámetros, Varios, Avisos e historial |
| `src/appsettings.pas` | Configuración (`myMarstek.ini`) |
| `src/mainunit.pas` | Ventana principal, bandeja, avisos |
| `src/sysplatform.pas` | Código dependiente del sistema: directorio de datos, inicio con la sesión, instancia única |
| `src/lang.pas`, `src/langdata.inc` | Traducción de la interfaz |
| `src/logger.pas`, `src/logviewer.pas` | Registro diario y su visor |
| `src/helpdlg.pas` | Ayuda para activar la API local |

## Directorio de datos

| | Windows | Linux | macOS |
|---|---|---|---|
| INI, registro, historial, `crash.log` | `%LOCALAPPDATA%\myMarstek\` | `~/.config/myMarstek/` | `~/Library/Application Support/myMarstek/` |
| Iniciar con la sesión | registro `Run` | `~/.config/autostart/myMarstek.desktop` | `~/Library/LaunchAgents/com.mymarstek.app.plist` |

## Idiomas

Inglés, español, francés, italiano, alemán, neerlandés, rumano, portugués, gallego, catalán y euskera
(automático o elegido en *Opciones → Varios*). Traducciones: `lang/build_tsv.py` (+ `lang/tr_gl_ca_eu.py`)
→ `lang/translations.tsv` → `lang/gen_lang.py` → `src/langdata.inc`.
