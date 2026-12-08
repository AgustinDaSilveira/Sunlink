# Mouse absoluto y cursor local en iPadOS

## Uso

Abre **Settings → Mouse Input Mode**. Durante una sesión, desliza desde el borde derecho o usa **⌘⇧M**. Pulsa **Done** para continuar la misma sesión. En iPad, una instalación nueva o **Restore Defaults** selecciona **Native Desktop Mode**. Sunlink conserva los modos que ya se guardaron.

| Modo | Movimiento y cursor |
| --- | --- |
| **Native Desktop Mode** | Recomendado para escritorio. iPadOS controla velocidad, aceleración, posición y cursor nativo. Moonlight envía coordenadas absolutas. |
| **Raw Gaming Mode** | Movimiento relativo de `GCMouse` y solicitud de pointer lock. Sensibilidad general y por eje de 0,10× a 5,00×, con 1,00× de fábrica. La aceleración opcional empieza en cero. |
| **Legacy Mode** | Usa la captura relativa y el divisor originales con `GCMouse`, además del fallback de UIKit y Citrix X1. |

En escritorio, **Native iPadOS Cursor** usa el cursor del sistema. **Windows Cursor** usa la imagen y el punto activo del host cuando está disponible, con una flecha local de reserva. **Custom Cursor** permite ajustar forma, tamaño y color. En escritorio y gaming, la inversión se aplica a ambos ejes de la rueda. El diagnóstico muestra el modo, puntos locales, posición absoluta encolada o delta relativo, última frecuencia medida, pantalla lógica y física, vídeo y recorte efectivo, y el estado de pointer lock que publica iPadOS.

### Sunshine estándar

Selecciona **Native Desktop Mode** y **Native iPadOS Cursor**. Con **Hide Windows Cursor Automatically** activado (valor de fábrica), Sunlink envía el atajo de Sunshine **Control + Alt + Mayús + N** al iniciar el escritorio. Lo vuelve a enviar al salir del modo escritorio, al desactivar el cursor local o al terminar la sesión. El atajo es un toggle global de Sunshine que no informa su estado. Por eso Sunlink recuerda, por PC (identificada por su UUID, no por la dirección), el último estado que fijó. Si la conexión se corta, no envía nada y conserva ese estado, porque el host sigue igual. [Atajo de Sunshine](https://github.com/LizardByte/Sunshine/blob/master/docs/getting_started.md)

Si Sunshine se reinicia, vuelve a mostrar el cursor y Sunlink puede quedar desfasado. Lo mismo pasa la primera vez si el cursor ya estaba oculto a mano antes de esta versión. En ese caso, tocá **Toggle Windows Cursor** una vez en **Mouse Input Mode** o pulsá **Control + Opción + Mayús + N**. Cualquiera de los dos vuelve a ocultar el cursor y deja el host de acuerdo con el estado que recuerda Sunlink. El botón solo aparece con **Hide Windows Cursor Automatically** activado, porque corrige un desfase y no cambia la preferencia.

### Sunshine con la extensión

**Hide Remote Cursor** aplica la supresión por sesión. Al cambiar a gaming o Legacy, o cuando termina el canal de control, el host retira la solicitud y vuelve a su preferencia manual. Si varios clientes comparten la misma captura, cualquiera de sus solicitudes activas mantiene suprimida la composición. El diagnóstico indica el envío de la solicitud. El protocolo no devuelve confirmación de los píxeles capturados.

## Medidor de rendimiento

Activá **Performance Meter** en **Mouse Input Mode** o pulsá **⌘⇧P** durante la sesión. **Statistics Overlay** en **Settings** también lo muestra. Aparece arriba a la derecha y se actualiza cada 0,5 s con una ventana de un segundo. Verde, amarillo y rojo marcan valores buenos, aceptables y malos.

| Línea | Qué muestra |
| --- | --- |
| Encabezado | Ruta de vídeo: `immediate decode`, `display-link decode` o `frame pacing`. |
| Video | Resolución y códec del stream, y píxeles que ocupa en el panel. `1:1` indica que no hay escalado. Con H.264 en un iPad que decodifica HEVC por hardware agrega `(try HEVC)`: H.264 necesita un cuadro IDR completo para recuperarse de cada pérdida, mientras HEVC y AV1 invalidan solo las referencias dañadas. |
| Frames | FPS recibidos contra los pedidos, refresco real del panel medido por `CADisplayLink`, mayor hueco entre cuadros armados y, entre paréntesis, mayor hueco entre las capturas del host. Si el primero es grande y el segundo no, la pausa ocurrió después de la PC. |
| Bitrate | Mbps recibidos contra el límite configurado y cantidad de cuadros IDR. Más de un IDR por segundo indica pérdidas o errores del decodificador. |
| Network | RTT y varianza de ENet, porcentaje de cuadros perdidos y cuadros retrasados por la red: los que llegaron más de 40 ms tarde respecto del cuadro más rápido reciente, con el mayor retraso extra. |
| Latency | Estimación de captura a pantalla: proceso del host (captura y codificación que informa Sunshine), medio RTT, recepción del cuadro, cola del cliente, preparación del envío y espera de refresco. No incluye la decodificación dentro de `AVSampleBufferDisplayLayer`, que el sistema no expone. |
| Input | Modo, tipo de coordenadas, frecuencia del puntero en Hz (también en Legacy y Raw Gaming) y estado del cursor del host. |

**Immediate Video Decode** (desactivado de fábrica hasta probarlo en un iPad) desactiva la recolección en el `CADisplayLink`. `moonlight-common-c` entrega cada cuadro a su hilo decodificador apenas se arma, y ese hilo sube su prioridad a `USER_INTERACTIVE`. El `CADisplayLink` solo mantiene el panel al máximo refresco, por ejemplo 120 Hz en ProMotion, también con streams de 60 FPS. Así la espera del cuadro baja de hasta un refresco del stream a medio refresco del panel en promedio. El cambio se aplica en la próxima conexión y requiere **Frame Pacing** desactivado. Si se desactiva, Sunlink vuelve a la ruta anterior. La capa de vídeo y los metadatos HDR quedan protegidos con un lock, y el reemplazo de la capa tras un error ocurre en el hilo principal.

**Cuadros retrasados por la red.** Para cada cuadro, Sunlink resta a la llegada de su primer paquete la hora de envío en el host: la captura que indica la marca RTP más la latencia de proceso que informa Sunshine. Solo se miden los cuadros nuevos: los repetidos que Sunshine envía con la pantalla quieta no informan latencia y llevan la hora en que terminó de enviarse el cuadro anterior, así que parecerían retrasados por todo el intervalo. Con un host que no informa latencia no hay medición. El valor incluye una diferencia desconocida entre los relojes, así que solo se usa su variación: la base es el cuadro más rápido de cada ventana de un segundo y puede subir como máximo 1 ms por ventana, para que una ventana retrasada entera no se esconda. Un salto de más de 2 s reinicia la base. Como se descuenta la codificación, una pausa del codificador no cuenta como retraso de red.

**Warn About Unstable Wi-Fi** (activado de fábrica, en **Mouse Input Mode**) muestra un aviso abajo durante 8 s cuando la red retrasó al menos 5 cuadros en los últimos 10 s, como máximo cada 2 minutos. Las pruebas del 2026-12-08 mostraron que los tirones venían de pausas de 60 a 93 ms del Wi-Fi del iPad lejos del router, que desaparecieron al acercarlo.

Para la mejor imagen en el iPad Pro, elegí la resolución de pantalla completa (2752 × 2064 en el modelo de 13"), 120 FPS, HEVC o AV1 y un bitrate de 80 a 150 Mbps en una red local estable. **Settings** admite ahora hasta 300 Mbps. Subilo mientras **Network** siga sin pérdidas y **Frames** no muestre huecos.

## Telemetría en la PC

Con **Send Stats to PC** activado (valor de fábrica, en **Mouse Input Mode**), Sunlink envía a la PC del stream un datagrama JSON por cada ventana de estadísticas de un segundo, al puerto UDP 48100, aunque el medidor esté oculto. Si pasan dos segundos sin cuadros, envía registros `stall` cada segundo, y al cerrar la sesión envía `end` con el código de error (0 si terminó normalmente). Cada registro lleva sesión, número de secuencia, hora, versión de la app, modelo y versión de iPadOS, configuración del stream, estado térmico y modo de bajo consumo, píxeles del vídeo en el panel y la frecuencia del puntero. Los registros `window` agregan los valores del medidor: FPS, Mbps, cuadros, pérdidas, IDR, tiempos del host, RTT, recepción, cola, envío, hueco máximo, hueco máximo entre capturas del host (`host_gap_max_ms`), cuadros retrasados por la red (`late_frames`) y su mayor retraso extra (`extra_delay_max_ms`), refresco del panel y latencia estimada.

`tools/telemetry/sunlink_telemetry.py` usa solo la biblioteca estándar de Python:

| Comando | Qué hace |
| --- | --- |
| `python sunlink_telemetry.py listen` | Escucha el puerto UDP 48100, sirve el panel en vivo en el puerto TCP 48101 y guarda cada registro en `%LOCALAPPDATA%\Sunlink\telemetry\sunlink-AAAA-MM-DD.jsonl`. Mientras llegan datos, agrega la carga de GPU, NVENC y decodificador, relojes, temperatura y consumo de `nvidia-smi`, la CPU de Windows y un ping cada 20 ms al iPad y al router (mediana, peor valor, pérdidas y picos de más de 30 ms por segundo). `--no-ping` y `--http-port 0` los desactivan. |
| `python sunlink_telemetry.py report --days 7` | Resume en Markdown por configuración y por sesión, separando el arranque (cortes o pérdidas en los primeros 30 s): percentiles de latencia y de cada parte, FPS, tirones por minuto (huecos de más de 50 ms), cuadros retrasados por la red por minuto, pérdidas, cortes, ping al iPad y al router, RTT, bitrate, carga de la PC y estado térmico del iPad, con sugerencias. También admite `--all`, `--session ID` y `--out archivo.md`. |
| `python sunlink_telemetry.py simulate` | Envía registros sintéticos para comprobar el registrador. |

**Panel en vivo:** `http://<IP de la PC>:48101` desde el iPad o `http://localhost:48101` en la PC. Muestra cifras clave del intervalo elegido y gráficos alineados en el tiempo: latencia por partes, tirones junto al retraso extra de la red, FPS, red (RTT de Sunlink y ping al iPad y al router), bitrate y carga de la PC. Marca en rojo los cortes de video y tiene un cursor que muestra los valores de todos los gráficos en el mismo instante, además de una tabla. Guarda en memoria los últimos 7 días; el historial completo queda en los archivos `.jsonl`. El panel no tiene contraseña: cualquiera en la misma red puede verlo.

El firewall de Windows debe permitir la entrada UDP y TCP a `python.exe` en el perfil de la red que usa el iPad. Si el registrador no está en marcha, los datagramas se pierden sin afectar el stream. Los saltos en `seq` solo indican datagramas perdidos. Cada registro lleva la versión del formato en `v`. En la versión 1, `late_frames` y `extra_delay_max_ms` contaban también los cuadros repetidos, así que `report` y el panel los ignoran.

## Arquitectura

- **Entrada y presentación local.** `UIHoverGestureRecognizer` obtiene el hover en puntos. `UITouchTypeIndirectPointer` y `UIEvent.buttonMask` aportan posición y botón durante clics y arrastres. Se conserva el cursor del sistema en la opción nativa y UIKit recibe el movimiento sin solicitar pointer lock. `UIPointerInteraction` oculta el cursor en la zona de vídeo cuando se usa una capa alternativa o se desactiva **Local Cursor**. Las capas alternativas se actualizan desde el evento de entrada. [Apple, entrada de mouse y trackpad](https://developer.apple.com/videos/play/wwdc2020/10094/) · [API de puntero](https://developer.apple.com/documentation/uikit/integrating-pointer-interactions-into-your-ipad-app)
- **Posición y orden.** El vídeo y el puntero comparten la misma geometría de *aspect fit*. UIKit convierte el punto al espacio del vídeo, incluso con zoom o desplazamiento. El cliente usa las dimensiones del stream como referencia de `LiSendMousePositionEvent` y Sunshine ubica el punto en el monitor capturado. Un clic fuerza la posición del `UITouch` antes del botón. `moonlight-common-c` agrupa posiciones consecutivas y termina el lote en cada transición de botón. Sunshine estándar puede diferir 10 ms la liberación del botón izquierdo después de entrada absoluta para reconocer un clic derecho emulado por toque. La extensión distingue los botones físicos de escritorio y los aplica de inmediato. [Corrección upstream](https://github.com/moonlight-stream/moonlight-common-c/commit/421bd74e0184a5cfd760efbf84433134c6f6e00b) · [Entrada en Sunshine](https://github.com/LizardByte/Sunshine/blob/master/src/input.cpp)
- **Bordes y foco.** Hover y pulsaciones nuevas solo se transmiten dentro del vídeo visible. Un arrastre iniciado dentro continúa con coordenadas limitadas al borde visible y se libera aunque termine fuera. UIKit conserva sus gestos del sistema fuera del área de control. Cambiar de modo, perder el foco, cancelar la interacción o desconectar un dispositivo conocido libera los botones que Moonlight registró. Al cambiar las dimensiones de la ventana, se restablece el zoom para mostrar la imagen completa.
- **Gaming.** Los callbacks de `GCMouse` conservan las fracciones de cada eje. El multiplicador opcional de aceleración aumenta con la magnitud del delta de la muestra. La ruta UIKit de clics se ignora en este modo y los gestos de rueda siguen una sola ruta. iPadOS puede rechazar pointer lock en una ventana sin pantalla completa. [Restricciones de pointer lock](https://developer.apple.com/documentation/uikit/uiviewcontroller/preferspointerlocked)
- **Composición del host.** La extensión combina la preferencia manual de Sunshine y las solicitudes activas por sesión. DXGI aplica ese valor al componer su imagen de cursor separada y WGC lo aplica con `IsCursorCaptureEnabled`. El cursor lógico de Windows sigue activo. Si el cursor ya forma parte de la imagen entregada por el capturador o lo dibuja una aplicación, la exclusión de la capa de cursor no puede retirar esos píxeles. [DXGI](https://learn.microsoft.com/en-us/windows/win32/direct3ddxgi/desktop-dup-api) · [WGC](https://learn.microsoft.com/en-us/uwp/api/windows.graphics.capture.graphicscapturesession.iscursorcaptureenabled)
- **Forma del host.** Sunshine anuncia las extensiones mediante SDP. La solicitud explícita viaja por el canal cifrado de entrada existente. En **Windows Cursor**, Sunshine observa cambios de cursor en la captura y envía BGRA premultiplicado, dimensiones y punto activo en un mensaje cifrado de control. Usa una imagen por forma de hasta 64 × 64 y una representación fija para píxeles que Windows invierte contra el fondo. Moonlight posiciona esa capa con UIKit aunque aún esté esperando una forma. [GetCursorInfo](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getcursorinfo) · [DrawIconEx](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-drawiconex)

### Referencias upstream revisadas

- [Moonlight iOS #491](https://github.com/moonlight-stream/moonlight-ios/issues/491) y [#675](https://github.com/moonlight-stream/moonlight-ios/issues/675) documentan sensibilidad baja en trackpads. [#689](https://github.com/moonlight-stream/moonlight-ios/pull/689) propone ajustar la velocidad relativa. [#563](https://github.com/moonlight-stream/moonlight-ios/pull/563) aplica sensibilidad al trackpad táctil de Moonlight.
- [#711](https://github.com/moonlight-stream/moonlight-ios/issues/711) registra un caso de doble cursor. [#723](https://github.com/moonlight-stream/moonlight-ios/issues/723) solicita señales absolutas tras observar un problema en un juego.
- [Moonlight Qt, manejo de mouse](https://github.com/moonlight-stream/moonlight-qt/blob/master/app/streaming/input/mouse.cpp) usa coordenadas absolutas en escritorio, filtra pulsaciones fuera del vídeo y permite completar un arrastre al salir de esa zona. La visibilidad del cursor local también se decide en el cliente.

## Compilar con Xcode

Usa un Mac con una versión de Xcode que admita el iPadOS del dispositivo. Abre el directorio modificado `moonlight-ios`. El checkout de este workspace incluye los submódulos y el parche opcional de forma. Para reconstruir el estado en otro checkout que contenga los cambios del cliente:

```sh
git submodule update --init --recursive
git -C moonlight-common/moonlight-common-c switch --detach 421bd74e0184a5cfd760efbf84433134c6f6e00b
git -C moonlight-common/moonlight-common-c submodule update --init --recursive
```

Para **Windows Cursor** dinámico, aplica el parche si la copia del submódulo todavía no lo tiene. Los modos de entrada y el control de composición se compilan también con la revisión upstream sin ese parche.

```sh
git -C moonlight-common/moonlight-common-c apply ../../patches/moonlight-common-c-cursor-shape.patch
```

Abre `Moonlight.xcodeproj`, resuelve los paquetes Swift y selecciona el esquema **Moonlight**. Para comprobar una compilación de simulador:

```sh
xcodebuild -project Moonlight.xcodeproj -scheme Moonlight -configuration Debug \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

Para la extensión del host, usa el checkout modificado de `sunshine` en Windows. Sigue la guía upstream de dependencias MSYS2 UCRT64, inicializa sus submódulos y ejecuta sus pasos de configuración y compilación CMake. Sunshine estándar sigue siendo suficiente para usar el mouse absoluto con ocultación manual. [Compilación de Sunshine](https://github.com/LizardByte/Sunshine/blob/master/docs/building.md)

## Firma e instalación en iPadOS

1. Conecta y empareja el iPad con el Mac, y selecciónalo como destino del esquema **Moonlight**.
2. En **Signing & Capabilities** del target **Moonlight**, activa **Automatically manage signing**, elige tu equipo y usa un identificador de paquete único.
3. Cuando Xcode lo solicite, activa **Modo de desarrollador** en el iPad desde **Configuración → Privacidad y seguridad**, reinicia y confirma.
4. Pulsa **Run** en Xcode. Abre la app, permite el acceso a la red local y empareja Sunshine.

[Apple, ejecutar en un dispositivo](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) · [Modo de desarrollador](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)

## Compilar e instalar desde Windows

1. Sube este checkout de Moonlight iOS a un repositorio tuyo en GitHub. Incluye los archivos modificados, la referencia del submódulo `421bd74e` y el parche opcional guardado en `patches/`. El workflow debe estar en la rama predeterminada del repositorio para lanzarlo manualmente. [GitHub · Ejecutar un workflow](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow)
2. En Sunlink, la compilación arranca al subir cambios a `codex/moonlight-ipados`. También puedes abrir **Actions → Build iPadOS IPA → Run workflow**. Descarga **Sunlink-iPadOS** cuando termine y extrae `Sunlink.ipa`. El workflow usa el runner Intel `macos-26-intel` (Xcode 26.6, el mismo de `macos-latest`), aplica el parche de forma y compila para un iPad físico. En diciembre de 2026 los runners macOS arm64 dejaron varias veces el trabajo sin asignar durante 15 minutos ("job was not acquired by Runner"). [GitHub · Descargar artefactos](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/download-workflow-artifacts)
3. Instala **AltServer** en Windows según su guía oficial y conecta el iPad por USB. Mantén pulsada **Mayús** al abrir el menú de AltServer y elige **Sideload .ipa…**. Selecciona el archivo, el iPad y tu cuenta de Apple. Activa **Modo de desarrollador** en el iPad para abrir la app. [AltStore · Instalación en Windows](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows) · [AltServer · Instalación directa de IPA](https://faq.altstore.io/release-notes/altserver) · [Apple · Modo de desarrollador](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)

La firma se hace en Windows. Con una cuenta gratuita, renueva la firma cada siete días. Los repositorios privados de GitHub consumen el cupo de GitHub Actions de su propietario. [Apple · Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account) · [GitHub · Runners alojados](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)

## Pruebas ejecutadas

| Comprobación | Resultado |
| --- | --- |
| `Tests/mouse_geometry_test.c`, GCC 14 en Windows | Pasó. Mapeo Retina 2752 × 2064 con diferencias de hasta un píxel de referencia, barras, recorte, rotación y movimiento fraccionario. |
| `Tests/mouse_queue_test.c`, GCC 14 en Windows | Pasó. La cola real conserva posición, pulsación, arrastre, liberación y movimiento posterior aunque el lector todavía no haya drenado la cola. Serialización verificada de los cuatro comandos de cursor y de la marca de botón físico negociada. |
| Harness C++23 contra las cabeceras de Sunshine, Win32 real | Pasó. Decodificación de comandos, idempotencia, sesiones simultáneas, restauración, suscripción y extracción de flecha, texto, mano, espera, ambos redimensionamientos y un cursor personalizado. |
| Comprobaciones estáticas | Pasó la compilación de sintaxis C de `InputStream.c`, `ControlStream.c` y `FakeCallbacks.c`, la validación de identificadores cliente/servidor, las referencias a fuentes en el target de Xcode, el plist y la aplicación inversa en seco del parche. |
| Release para iPad físico en GitHub Actions | Xcode 26.6 compiló la app para `iphoneos` ARM64 con el parche opcional de forma aplicado. |
| Medidor, decodificación inmediata y ocultado automático (2026-12-08) | En Windows volvieron a pasar las pruebas C de geometría y cola con GCC 14.2. El código Objective-C nuevo todavía no se compiló: Windows no tiene compilador Objective-C. Queda pendiente el build de Actions y la prueba en el iPad. |
| Telemetría (2026-12-08) | En Windows con Python 3.12, `listen` recibió los registros de `simulate` en dos sesiones, incluidos `stall` y `end`, les agregó muestras de `nvidia-smi` y de CPU, y `report` generó el resumen. El envío desde Sunlink se compila en Actions y falta probarlo en el iPad. |
| Cuadros retrasados por la red y aviso de Wi-Fi (2026-12-08) | `report` y el panel procesan los campos nuevos y muestran `n/a` o `—` con registros de versiones que no los envían. Actions compiló `c0cee3b` y la sesión `bdd81dbd` en el iPad envió los campos. Con la pantalla quieta, el retraso extra rondaba 33 ms, igual que el hueco entre envíos del host: venía de los cuadros repetidos, que desde entonces se excluyen. Falta probar la versión corregida y el aviso lejos del router. |
| Sesión lejos del router con Immediate Video Decode (2026-12-08, `bdd81dbd`, 5,8 min) | Latencia estimada p50 15,8 ms frente a 24,1 ms con display-link (cola 0 ms, espera de refresco 4,2 ms), sin cortes ni pérdidas. Ping al iPad p50 6 ms y peor valor por segundo p95 32 ms, sin los cortes periódicos de la primera sesión. Cada 12 s la latencia de proceso del host sube a unos 50 ms y aparece un hueco igual en el iPad; una sonda de 60 s en la PC no vio pausas de CPU (peor 9,9 ms), así que la causa está en la captura o la codificación. |

Para volver a ejecutar las pruebas C en Windows con GCC y MinGW, desde la raíz de Moonlight:

```powershell
gcc -std=c11 -O2 -Wall -Wextra -Werror Tests/mouse_geometry_test.c -o "$env:TEMP/mouse_geometry_test.exe"
& "$env:TEMP/mouse_geometry_test.exe"

$common = "moonlight-common/moonlight-common-c"
gcc -std=gnu11 -O2 -flto -fwhole-program -I "$common/src" -I "$common/enet/include" -I "$common/nanors" `
    Tests/mouse_queue_test.c "$common/src/LinkedBlockingQueue.c" "$common/src/Platform.c" "$common/src/Misc.c" `
    -o "$env:TEMP/mouse_queue_test.exe" -lws2_32 -lwinmm
& "$env:TEMP/mouse_queue_test.exe"
```

La suite de Sunshine incluye las regresiones `CursorCapture.*`. Se ejecutaron las comprobaciones directas descritas arriba. Quedan pendientes el build integral de Sunshine y la ejecución de su binario de tests. El entorno de trabajo no tiene MSYS2 UCRT64 ni Xcode.

## Validación pendiente en el iPad

Usa un monitor virtual de Windows 11 y un stream de **2752 × 2064**, y activa **Input Diagnostics**. Si repites en un sistema con dos monitores, selecciona el monitor a transmitir en Sunshine. Cada sesión mapea la salida capturada y Sunshine aplica su origen en el escritorio virtual.

| Escenario | Qué verificar |
| --- | --- |
| Magic Keyboard, mouse Bluetooth y USB | Movimientos rápidos y lentos, esquinas, velocidad ajustada desde iPadOS y diferencia frente a Legacy. Compara el cursor con la posición lógica en Windows sin aplicar de nuevo DPI de Windows ni escala Retina. |
| Clics, arrastre y rueda | Botones izquierdo, derecho, central y laterales, doble clic, selección, arrastre hacia barras y liberación fuera del vídeo, desplazamiento vertical y horizontal, gestos de trackpad, toque y Apple Pencil. iPadOS debe entregar el evento para que Moonlight pueda reenviarlo. |
| Ventana y ciclo de vida | Retrato, paisaje, Stage Manager, zoom y desplazamiento en modo de toque absoluto, desconexión y reconexión del dispositivo, pérdida de foco y cambios de modo durante el streaming. |
| DXGI, WGC y cursor de Windows | Ausencia de doble cursor, restauración al cambiar de modo o cortar la red, formas de apps y cursores personalizados. Las animaciones de Windows se representan con un fotograma fijo y pueden cambiar si cambia su handle. |
| Vídeo y red | Repite a 30, 60 y 120 FPS y con retardos de 20, 50, 100 y 200 ms. Durante congestión o vídeo congelado, compara la reacción inmediata del cursor nativo con el tiempo de respuesta de Windows. |

Las cifras de la prueba de geometría corresponden al espacio de referencia del protocolo. La coincidencia con píxeles de un monitor real, la cadencia efectiva de ProMotion y la latencia percibida quedan por medir en el iPad.

## Archivos modificados

| Checkout | Archivos |
| --- | --- |
| Moonlight iOS | `Limelight/Input/{ControllerSupport.h,ControllerSupport.m,StreamView.h,StreamView.m,MouseGeometry.h,MouseInputSettings.h,MouseInputSettings.m,RemoteCursorCapture.h}` |
| Moonlight iOS | `Limelight/Stream/{Connection.h,Connection.m,ConnectionCallbacks.h,StreamConfiguration.h,StreamManager.h,StreamManager.m,VideoDecoderRenderer.h,VideoDecoderRenderer.m}` |
| Moonlight iOS | `Limelight/ViewControllers/{MainFrameViewController.m,SettingsViewController.m,StreamFrameViewController.m,MouseSettingsViewController.h,MouseSettingsViewController.m}`, `Moonlight.xcodeproj/project.pbxproj` |
| Moonlight iOS | `Tests/{mouse_geometry_test.c,mouse_queue_test.c}`, `patches/moonlight-common-c-cursor-shape.patch`, `tools/telemetry/{sunlink_telemetry.py,dashboard.html}`, `docs/mouse-input.md` |
| moonlight-common-c | Revisión base `421bd74e`. Parche opcional sobre `src/{ControlStream.c,Limelight.h}`. |
| Sunshine | `src/{cursor_capture.h,input.cpp,rtsp.cpp,stream.cpp}`, `src/platform/windows/{cursor_shape.h,display_base.cpp}`, `tests/unit/test_cursor_capture.cpp` |
