Aplicacion para controlar bateria marstek y obtener información de estado, acumulada y puntual, también hitórico.

Aplicacion para Windows, Linux y MacOS que puede minimizarse al systray y arrancar con el OS. 

Añadir opciones para añadir varias baterias en varias IP.

---

# Notas de desarrollo (myMarstek, Lazarus / Free Pascal)

Ver `README.md`. Reglas:

- Solo LCL y FCL, sin paquetes extra. Usar solo API que exista en Lazarus 2.2.6 (Windows) y 3.0.
- Todo lo que dependa del sistema operativo va en `src/sysplatform.pas` o en bloques `{$IFDEF}`.
- Dentro de un `TPageControl` solo pestañas (`TTabSheet`), nunca otros controles.
- Los `.ico` deben llevar imágenes BMP (LCL 2.2 no lee las PNG).
- Una sola instancia por usuario; el INI se guarda de forma atómica; registro diario que se conserva 15 días.
- "Sin dato" se representa con NaN (excepciones de coma flotante enmascaradas).

- Compilar después de cada cambio **solo la versión Windows**: `/mnt/c/lazarus/lazbuild.exe myMarstek.lpi`.
  **No generar versiones Linux (ni macOS) salvo que el usuario lo pida expresamente.** Si `bin\myMarstek.exe`
  está abierto, la compilación falla: avisar al usuario (no cerrarlo).
- Textos visibles siempre con `Tr('...')` en español; añadir cada texto nuevo en los 11 idiomas
  (en, fr, it, de, nl, ro, pt en `lang/build_tsv.py`; gl, ca, eu en `lang/tr_gl_ca_eu.py`) y ejecutar `python3 lang/build_tsv.py && python3 lang/gen_lang.py` (0 errores).
- **Pocas peticiones a la batería**: se satura y se duerme enseguida (el primer paquete suele perderse).
  Por ciclo, solo `ES.GetStatus` + como mucho UNA consulta secundaria por turnos; intervalo mínimo 15 s
  (por defecto 30 s); sin respuesta, el intervalo crece hasta 5 min. Cualquier función nueva que hable con
  la batería debe respetar este presupuesto.
- Temperatura (`bat_temp`) y señal Wi-Fi no son fiables: no se muestran ni se piden (`Wifi.GetStatus`).
- Signos: `ongrid_power` > 0 = la batería entrega a la casa; en la interfaz la potencia de la batería es
  `-ongrid_power` (+ carga). `EM.GetStatus.total_power` > 0 = importando de la red. En `ES.SetMode`
  la potencia es negativa para cargar.
- Los contadores `total_grid_input/output_energy` se tratan como Wh (factor configurable en Parámetros).
- 4 relojes en 2 × 2, tamaño fijo 184 × 190 px a 96 ppp; la ventana se ajusta a ellos (`FitWindow`).
- Opciones de prueba: `--snapshot=/ruta/x.png` guarda la imagen de las ventanas a los 40 s; `--history` y
  `--apihelp` abren esas ventanas al arrancar.
- No mencionar en la app, su código ni su documentación otros proyectos o integraciones: solo myMarstek.
