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

Si Sunshine se reinicia, vuelve a mostrar el cursor. Si la sesión había terminado normalmente, Sunlink ya lo había restaurado y no hay desfase. Si se cortó (por ejemplo, Sunshine se reinició en plena sesión) Sunlink no pudo restaurarlo y recuerda "oculto". Para ese caso usa el estado del host: un corte de red deja la app abierta en Sunshine y la sesión siguiente la reanuda, mientras que tras un reinicio la app ya no está abierta y hay que iniciarla de nuevo. Cuando Sunlink tiene que iniciarla y recordaba "oculto", supone que el cursor volvió a verse, olvida ese estado y lo oculta otra vez. Queda desfasado solo si la app se cerró desde otro dispositivo o desde la web de Sunshine sin reiniciarlo. Lo mismo pasa la primera vez si el cursor ya estaba oculto a mano antes de esta versión. En ese caso, tocá **Toggle Windows Cursor** una vez en **Mouse Input Mode** o pulsá **Control + Opción + Mayús + N**. Cualquiera de los dos vuelve a ocultar el cursor y deja el host de acuerdo con el estado que recuerda Sunlink. El botón solo aparece con **Hide Windows Cursor Automatically** activado, porque corrige un desfase y no cambia la preferencia.

### Sunshine con la extensión

**Hide Remote Cursor** aplica la supresión por sesión. Al cambiar a gaming o Legacy, o cuando termina el canal de control, el host retira la solicitud y vuelve a su preferencia manual. Si varios clientes comparten la misma captura, cualquiera de sus solicitudes activas mantiene suprimida la composición. El diagnóstico indica el envío de la solicitud. El protocolo no devuelve confirmación de los píxeles capturados.

## Medidor de rendimiento

Activá **Performance Meter** en **Mouse Input Mode** o pulsá **⌘⇧P** durante la sesión. **Statistics Overlay** en **Settings** también lo muestra. Aparece arriba a la derecha y se actualiza cada 0,5 s con una ventana de un segundo. Verde, amarillo y rojo marcan valores buenos, aceptables y malos.

**Meter Style** elige entre **Compact** (de fábrica) y **Full**. ⌘⇧P recorre apagado, compacto y completo. El compacto es una sola línea, por ejemplo `≈11.8 ms · 120 fps · RTT 6 · 46 Mbps`: latencia estimada, FPS recibidos (verdes al 95 % del objetivo o más; neutros por debajo, porque Sunshine manda menos cuadros con la pantalla quieta), RTT y bitrate recibido. Solo mientras ocurren agrega `lost X %` (cuadros perdidos), `N late` (cuadros retrasados por la red), `N skipped` (cuadros que el iPad recibió pero nunca mostró, iPadOS 17.4 o posterior) y `PC N ms` (latencia de host de más de 30 ms). El completo muestra estas líneas:

| Línea | Qué muestra |
| --- | --- |
| Encabezado | Ruta de vídeo: `immediate decode`, `display-link decode` o `frame pacing`. |
| Video | Resolución y códec del stream, y píxeles que ocupa en el panel. `1:1` indica que no hay escalado. Con H.264 en un iPad que decodifica HEVC por hardware agrega `(try HEVC)`: H.264 necesita un cuadro IDR completo para recuperarse de cada pérdida, mientras HEVC y AV1 invalidan solo las referencias dañadas. |
| Frames | FPS recibidos contra los pedidos, refresco real del panel medido por `CADisplayLink`, mayor hueco entre cuadros armados y, entre paréntesis, mayor hueco entre las capturas del host. Si el primero es grande y el segundo no, la pausa ocurrió después de la PC. |
| Display | Contadores del propio reproductor de vídeo de iPadOS (17.4 o posterior, `AVVideoPerformanceMetrics`): cuadros mostrados, cuadros saltados (descartados antes de decodificar o por perder su refresco; se ven como tirones), cuadros corruptos y porcentaje mostrado en modo directo, sin componerse con otros elementos de la interfaz. En el iPad Pro de prueba, con el medidor visible, el 86-89 % de los cuadros 4:4:4 fue directo y ninguno en 4:2:0; la telemetría lo separa según el estado del medidor. |
| Bitrate | Mbps recibidos contra el límite configurado y cantidad de cuadros IDR. Más de un IDR por segundo indica pérdidas o errores del decodificador. |
| Network | RTT y varianza de ENet, porcentaje de cuadros perdidos y cuadros retrasados por la red: los que llegaron más de 40 ms tarde respecto del cuadro más rápido reciente, con el mayor retraso extra. |
| Latency | Estimación de captura a pantalla: proceso del host (captura y codificación que informa Sunshine), medio RTT, recepción del cuadro, cola del cliente, preparación del envío y espera de refresco. No incluye la decodificación dentro de `AVSampleBufferDisplayLayer`, que el sistema no expone. |
| Input | Modo, tipo de coordenadas, frecuencia del puntero en Hz (también en Legacy y Raw Gaming) y estado del cursor del host. |

**Immediate Video Decode** (activado de fábrica desde que se probó en el iPad: latencia estimada de 12 a 16 ms frente a 24 ms con display-link, sin fallos) desactiva la recolección en el `CADisplayLink`. `moonlight-common-c` entrega cada cuadro a su hilo decodificador apenas se arma, y ese hilo sube su prioridad a `USER_INTERACTIVE`. El `CADisplayLink` solo mantiene el panel al máximo refresco, por ejemplo 120 Hz en ProMotion, también con streams de 60 FPS. Así la espera del cuadro baja de hasta un refresco del stream a medio refresco del panel en promedio. El cambio se aplica en la próxima conexión y requiere **Frame Pacing** desactivado. Si se desactiva, Sunlink vuelve a la ruta anterior. La capa de vídeo y los metadatos HDR quedan protegidos con un lock, y el reemplazo de la capa tras un error ocurre en el hilo principal. Desde iPadOS 17 los cuadros entran por el `sampleBufferRenderer` de la capa, la interfaz que Apple documenta como segura para alimentar desde un hilo secundario, y el estado y el error se leen de ese mismo reproductor.

**Cuadros retrasados por la red.** Para cada cuadro, Sunlink resta a la llegada de su primer paquete la hora de envío en el host: la captura que indica la marca RTP más la latencia de proceso que informa Sunshine. Solo se miden los cuadros nuevos: los repetidos que Sunshine envía con la pantalla quieta no informan latencia y llevan la hora en que terminó de enviarse el cuadro anterior, así que parecerían retrasados por todo el intervalo. Con un host que no informa latencia no hay medición. El valor incluye una diferencia desconocida entre los relojes, así que solo se usa su variación: la base es el cuadro más rápido de cada ventana de un segundo y puede subir como máximo 1 ms por ventana, para que una ventana retrasada entera no se esconda. Un salto de más de 2 s reinicia la base. Como se descuenta la codificación, una pausa del codificador no cuenta como retraso de red.

**Warn About Unstable Wi-Fi** (activado de fábrica, en **Mouse Input Mode**) muestra un aviso abajo durante 8 s cuando la red retrasó al menos 5 cuadros en los últimos 10 s, como máximo cada 2 minutos. Las pruebas del 2026-12-08 mostraron que los tirones venían de pausas de 60 a 93 ms del Wi-Fi del iPad lejos del router, que desaparecieron al acercarlo.

**Sharper Text (YUV 4:4:4)** (activado de fábrica cuando el iPad lo decodifica por hardware, en **Mouse Input Mode**; en el iPad Pro de prueba fue estable y el 86-89 % de los cuadros llegó al panel en modo directo, frente a 0 % en 4:2:0) pide a la PC el color a resolución completa con HEVC RExt 4:4:4 de 8 bits. En 4:2:0 el color va a un cuarto de la resolución y el texto de color o las líneas finas se ven con bordes difusos; en 4:4:4 quedan nítidos. Solo aparece si el iPad decodifica ese perfil por hardware: Sunlink lo comprueba una vez con un conjunto de parámetros incluido y `VTDecompressionSessionCreate` exigiendo decodificador por hardware (iPadOS 17 o posterior). Requiere el códec Automatic o HEVC (Sunshine no codifica AV1 4:4:4 con NVENC). Con **Smooth Gradients** pide además 4:4:4 de 10 bits si el iPad lo decodifica por hardware; si no, gana 10 bits en 4:2:0. Sunshine 2026.914 con la RTX 4080 SUPER informa `YUV444: supported` para H.264 y HEVC. Usa más bitrate; con 100 Mbps alcanza. El medidor completo muestra el códec como `HEVC (4:4:4)` y la telemetría separa esa configuración. Si el vídeo no aparece con la opción activada, desactivala y reconectá.

**Smooth Gradients (10-bit)** (activado de fábrica, en **Mouse Input Mode**) pide 10 bits por canal sin HDR: HEVC Main 10, AV1 de 10 bits o, junto con **Sharper Text**, HEVC RExt 4:4:4 de 10 bits si el iPad lo decodifica por hardware (se comprueba igual que el de 8 bits). En 8 bits y rango limitado cada canal tiene unos 220 niveles, y los degradados oscuros se ven en franjas. El escritorio de la PC es RGB de 8 bits; en 10 bits la conversión a YUV y la compresión ya no agregan franjas. Sunshine codifica 10 bits cada vez que el formato negociado es de 10 bits y solo envía HDR si la pantalla de la PC está en HDR (`video_colorspace.cpp`); si no, el códec aparece como `HEVC Main 10 SDR`. Sunlink ya no pide `hdrMode=1` al iniciar la app por tener un formato de 10 bits, sino solo con **HDR** activado en **Settings**, así que Sunshine con `dd_hdr_option` en `auto` no cambia la pantalla a HDR por esta opción. moonlight-common-c prefiere 4:4:4 de 10 bits, luego 10 bits en 4:2:0 y luego 4:4:4 de 8 bits. Desde esta versión Sunlink también pide el espacio de color Rec. 709 (antes Rec. 601, el valor por defecto), que coincide con los primarios del escritorio sRGB; VideoToolbox lo lee del propio stream. Con la versión anterior se puede probar 10 bits activando **HDR** en **Settings** si Sunshine tiene `dd_hdr_option` en `disabled`: el stream queda en 10 bits SDR, en Rec. 601.

Para la mejor imagen en el iPad Pro, elegí la resolución de pantalla completa (2752 × 2064 en el modelo de 13"), 120 FPS, HEVC o AV1 y un bitrate de 80 a 150 Mbps en una red local estable. **Settings** admite ahora hasta 300 Mbps. Subilo mientras **Network** siga sin pérdidas y **Frames** no muestre huecos.

## Telemetría en la PC

Con **Send Stats to PC** activado (valor de fábrica, en **Mouse Input Mode**), Sunlink envía a la PC del stream un datagrama JSON por cada ventana de estadísticas de un segundo, al puerto UDP 48100, aunque el medidor esté oculto. Si pasan dos segundos sin cuadros, envía registros `stall` cada segundo, y al cerrar la sesión envía `end` con el código de error (0 si terminó normalmente). Cada registro lleva sesión, número de secuencia, hora, versión de la app, modelo y versión de iPadOS, configuración del stream, estado térmico y modo de bajo consumo, píxeles del vídeo en el panel y la frecuencia del puntero. Los registros `window` agregan los valores del medidor: FPS, Mbps, cuadros, pérdidas, IDR, tiempos del host, RTT, recepción, cola, envío, hueco máximo, hueco máximo entre capturas del host (`host_gap_max_ms`), cuadros retrasados por la red (`late_frames`) y su mayor retraso extra (`extra_delay_max_ms`), refresco del panel, latencia estimada si el medidor estaba visible (`meter_visible`) y su estado (`meter_style`: `off`, `compact` o `full`). Con iPadOS 17.4 o posterior agregan los contadores del reproductor de la ventana: `display_frames`, `display_skipped`, `display_corrupt`, `display_direct` (mostrados en modo directo) y `display_delay_ms` (retraso medio por cuadro mostrado según el sistema, entre la hora prevista y la real; con la presentación inmediata su significado exacto falta comprobarlo en el iPad). `report` resume los saltados por minuto, el modo directo según el estado del medidor y ese retraso, y el panel agrega las columnas **Saltados iPad** y **Directo %**.

`tools/telemetry/sunlink_telemetry.py` usa solo la biblioteca estándar de Python:

| Comando | Qué hace |
| --- | --- |
| `python sunlink_telemetry.py listen` | Escucha el puerto UDP 48100, sirve el panel en vivo en el puerto TCP 48101 y guarda cada registro en `%LOCALAPPDATA%\Sunlink\telemetry\sunlink-AAAA-MM-DD.jsonl`. Mientras llegan datos, agrega la carga de GPU, NVENC y decodificador, relojes, temperatura y consumo de `nvidia-smi`, la CPU de Windows y un ping cada 20 ms al iPad y al router (mediana, peor valor, pérdidas y picos de más de 30 ms por segundo). `--no-ping` y `--http-port 0` los desactivan. En Windows, `nvidia-smi` corre dentro de un job que se cierra con el registrador, así que no queda huérfano aunque la tarea se detenga a la fuerza. |
| `python sunlink_telemetry.py report --days 7` | Resume en Markdown por configuración y por sesión, separando el arranque (cortes o pérdidas en los primeros 30 s): percentiles de latencia y de cada parte, FPS, tirones por minuto (huecos de más de 50 ms), cuadros retrasados por la red por minuto, pausas de la PC (latencia de host de más de 30 ms) por minuto con su intervalo típico, pérdidas, cortes, ping al iPad y al router, RTT, bitrate, carga de la PC y estado térmico del iPad, con sugerencias. También admite `--all`, `--session ID` y `--out archivo.md`. |
| `python sunlink_telemetry.py simulate` | Envía registros sintéticos para comprobar el registrador. |

**Panel en vivo:** `http://<IP de la PC>:48101` desde el iPad o `http://localhost:48101` en la PC. Muestra cifras clave del intervalo elegido y gráficos alineados en el tiempo: latencia por partes, tirones junto al retraso extra de la red, FPS, red (RTT de Sunlink y ping al iPad y al router), bitrate y carga de la PC. Marca en rojo los cortes de video y tiene un cursor que muestra los valores de todos los gráficos en el mismo instante, además de una tabla. Guarda en memoria los últimos 7 días; el historial completo queda en los archivos `.jsonl`. El panel no tiene contraseña: cualquiera en la misma red puede verlo.

El firewall de Windows debe permitir la entrada UDP y TCP a `python.exe` en el perfil de la red que usa el iPad. Si el registrador no está en marcha, los datagramas se pierden sin afectar el stream. Los saltos en `seq` solo indican datagramas perdidos. Cada registro lleva la versión del formato en `v`. En la versión 1, `late_frames` y `extra_delay_max_ms` contaban también los cuadros repetidos, así que `report` y el panel los ignoran.

## iPad como monitor extendido

La opción de pantalla de Sunshine es global. Con **Display Device → ensure_only_display**, cada sesión deja la pantalla virtual como única pantalla. La app de Sunshine **Desktop (extendido)** convierte el iPad en un monitor más: la PC conserva sus monitores y su monitor principal, y la pantalla virtual queda a su lado. La app **Desktop** sigue dejando el iPad como única pantalla.

`tools/display/sunlink_display.py` usa solo la biblioteca estándar de Python y funciona solo en Windows.

1. Sin ningún stream activo, guardá la disposición habitual de los monitores con `python sunlink_display.py save`. Volvé a guardarla si cambiás monitores, resoluciones, frecuencias o posiciones.
2. En la web de Sunshine, la app **Desktop (extendido)** usa como comando `"…\pythonw.exe" "…\moonlight-ios\tools\display\sunlink_display.py" watch`, con **Auto Detach** y **Wait All** activados, y como imagen `tools/display/desktop-extended.png` (ruta completa), azul y con dos monitores y un iPad para no confundirla con **Desktop**. `tools/display/make_icon.py` la regenera con Pillow.
3. En Sunlink, elegí **Desktop (extendido)** en lugar de **Desktop**.

Mientras la app está abierta, el script revisa las pantallas cada segundo. Cuando la pantalla virtual es la única activa (Sunshine acaba de aplicar su configuración, también al reconectar), anota su modo, que es el del stream. Mientras la pantalla virtual esté encendida, mantiene esta disposición: los monitores guardados que estén conectados, con sus modos y posiciones, el principal guardado como principal y la pantalla virtual con el modo del stream a la derecha del monitor del extremo (`--side left` la pone a la izquierda). Si algo la cambia, espera 1,5 s y la vuelve a aplicar. No extiende mientras el monitor principal guardado no esté conectado. Si falla tres veces seguidas, deja de cambiar las pantallas hasta que Sunshine vuelva a aplicar su configuración. El script sigue en marcha porque Sunshine cierra la sesión cuando termina el comando de la app. Al cerrar la app, Sunshine detiene el script y restaura las pantallas.

Para encender monitores usa la misma API que Sunshine usa para apagarlos (`SetDisplayConfig` con las rutas de la topología, como libdisplaydevice). Después fija modos, posiciones y principal con `ChangeDisplaySettingsExW` y comprueba el resultado. La primera versión solo usaba la API antigua: tras el cambio de Sunshine no encontraba el monitor principal y Windows aplicó una disposición recordada con la pantalla virtual a 800 × 600 y 30 Hz como principal. Con esa disposición, la comprobación de Sunshine (`isApiAccessAvailable`) fallaba con `ERROR_GEN_FAILURE` y Sunshine no pudo restaurar las pantallas hasta que terminó el script.

| Comando | Qué hace |
| --- | --- |
| `status` | Lista las pantallas activas, las conectadas pero apagadas y la disposición guardada, y dice si Windows acepta la disposición actual con la misma comprobación de Sunshine. |
| `save` | Guarda la disposición actual de los monitores de la PC en `%LOCALAPPDATA%\Sunlink\display-layout.json`. Se niega si el principal es la pantalla virtual. |
| `extend` | Extiende una vez. La pantalla virtual conserva su modo o, si está apagada, usa `--width`, `--height` y `--fps`. Admite `--dry-run`. |
| `restore` | Deja solo los monitores guardados, con su disposición, y apaga la pantalla virtual. Sirve para salir de un estado incorrecto sin stream. Admite `--dry-run`. |
| `watch` | Mantiene la disposición extendida mientras el proceso sigue en marcha. Admite `--interval`, `--settle` y `--cooldown`. |

El registro queda en `%LOCALAPPDATA%\Sunlink\display.log`. Cada cambio de disposición reinicia la captura de Sunshine, así que el iPad puede mostrar un corte breve al conectar. Las ventanas que estaban en los monitores apagados pueden quedar en el iPad. Si se cambian a mano las pantallas durante la sesión, el script vuelve a aplicar su disposición. Con tres pantallas, la GPU compone más píxeles, y las frecuencias distintas (360, 144 y 120 Hz) pueden causar tirones. Si aparecen, probá bajar el monitor secundario a 120 Hz y guardá de nuevo la disposición.

## Controles en pantalla personalizables

Durante una sesión con los controles en pantalla visibles, abre **Mouse Input Mode** sin salir del stream (desliza desde el borde derecho o pulsa **⌘⇧M**; el borde izquierdo termina la sesión) y toca **Arrange On-Screen Controls**. Abierta desde **Settings** fuera de un stream, la hoja no muestra el editor y explica cómo llegar a él. La hoja se cierra y aparece el editor sobre el stream. Mientras está abierto, ni los toques ni el mouse, el trackpad o el Pencil llegan a la PC.

- Arrastra un control para moverlo; un toque que se desplaza menos de 5 pt solo lo selecciona. El D-pad, los botones A B X Y y cada stick se mueven como un grupo; L1, R1, L2, R2, Start, Select, L3 y R3 se mueven por separado.
- Toca un control para seleccionarlo (borde amarillo); un toque en un lugar vacío lo deselecciona. Para cambiar su tamaño entre 50 % y 250 %, pellizca sobre él (o en cualquier lugar si ya está seleccionado) o usa el deslizador **Size**.
- Ningún control puede salir de la pantalla. La barra del editor se puede arrastrar si tapa un control.
- **Done** guarda, **Cancel** descarta los cambios de esta edición y **Reset** vuelve a la disposición de fábrica (se guarda al tocar **Done**).

Cada nivel guarda su propia disposición: **Simple**, **Full** y las variantes que **Auto** muestra con un mando conectado. Las posiciones se guardan como fracción del área del stream, así que se mantienen si cambia el tamaño de la pantalla. Con una disposición propia, la zona muerta que evita mover el mouse por error suma un margen de 15 pt (multiplicado por el tamaño) alrededor de cada control. Las franjas originales que llegan hasta el borde de la pantalla se conservan para los controles que siguen en su lugar (y cuyos vecinos de referencia tampoco se movieron). Sin disposición propia, los controles se ven y funcionan igual que antes.

Si los controles no están visibles, la hoja explica por qué: están apagados, **Touch Mode** es **Touchscreen** (que los desactiva) o **Auto** los oculta porque hay un teclado, mouse o mando conectado. En ese caso elige **Simple** o **Full** en **Settings**.

## Arquitectura

- **Entrada y presentación local.** `UIHoverGestureRecognizer` obtiene el hover en puntos. `UITouchTypeIndirectPointer` y `UIEvent.buttonMask` aportan posición y botón durante clics y arrastres. Se conserva el cursor del sistema en la opción nativa y UIKit recibe el movimiento sin solicitar pointer lock. `UIPointerInteraction` oculta el cursor en la zona de vídeo cuando se usa una capa alternativa o se desactiva **Local Cursor**. Las capas alternativas se actualizan desde el evento de entrada. [Apple, entrada de mouse y trackpad](https://developer.apple.com/videos/play/wwdc2020/10094/) · [API de puntero](https://developer.apple.com/documentation/uikit/integrating-pointer-interactions-into-your-ipad-app)
- **Posición y orden.** El vídeo y el puntero comparten la misma geometría de *aspect fit*. UIKit convierte el punto al espacio del vídeo, incluso con zoom o desplazamiento. El cliente usa las dimensiones del stream como referencia de `LiSendMousePositionEvent` y Sunshine ubica el punto en el monitor capturado. Un clic fuerza la posición del `UITouch` antes del botón. `moonlight-common-c` agrupa posiciones consecutivas y termina el lote en cada transición de botón. Sunshine estándar puede diferir 10 ms la liberación del botón izquierdo después de entrada absoluta para reconocer un clic derecho emulado por toque. La extensión distingue los botones físicos de escritorio y los aplica de inmediato. [Corrección upstream](https://github.com/moonlight-stream/moonlight-common-c/commit/421bd74e0184a5cfd760efbf84433134c6f6e00b) · [Entrada en Sunshine](https://github.com/LizardByte/Sunshine/blob/master/src/input.cpp)
- **Bordes y foco.** Hover y pulsaciones nuevas solo se transmiten dentro del vídeo visible. Un arrastre iniciado dentro continúa con coordenadas limitadas al borde visible y se libera aunque termine fuera. UIKit conserva sus gestos del sistema fuera del área de control. Cambiar de modo, perder el foco, cancelar la interacción o desconectar un dispositivo conocido libera los botones que Moonlight registró. Al cambiar las dimensiones de la ventana, se restablece el zoom para mostrar la imagen completa. Con **Touch Mode** en Absolute, el `UIScrollView` del vídeo no aplica las áreas seguras (`contentInsetAdjustmentBehavior` en Never) y solo los dedos lo desplazan o amplían. La rueda, el desplazamiento y el pellizco del trackpad van a la PC. Sin zoom, el desplazamiento vuelve a cero.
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
| Diagnóstico de la pausa de 12 s (2026-12-08, `edf85926`) | La pausa sigue la fase del inicio de cada sesión. No cambia al reiniciar `nvidia-smi`. El ping de la PC al router y al iPad, el tiempo de recepción en el iPad y el retraso de red son normales en esos segundos. Los vblanks de la pantalla virtual (D3DKMT) son regulares y una segunda sesión de Desktop Duplication recibe cada cuadro en menos de 8 ms. La pausa ocurre dentro de Sunshine, entre la captura y el envío: conversión o NVENC. Pendiente: probar HEVC, sin two-pass o split encode, y con HAGS desactivado. |
| Causa de la pausa de 12 s (2026-12-08, `37bb967b`, `4025ae7f`, `c836078c`) | Una traza WPR mostró que cada 12 s un hilo del sistema queda unos 44 ms en espera activa dentro de `nvlddmkm.sys` y toda la GPU deja de completar trabajo. No cambian el codec, two-pass, split encode, HAGS, los monitores ni `nvenc_latency_over_power`. Con HAGS activo y `nvenc_realtime_hags = disabled` (Sunshine baja su prioridad de GPU de realtime a high) no hubo ninguna pausa en 112 s, frente a 15 en 151 s con realtime, ambas con un juego cargando la GPU al 97 %. Costo con esa carga: latencia de host p50 4,4 ms en vez de 2,5 y latencia estimada p50 14,3 ms en vez de 12,6. En el escritorio sin juego no hay costo: con high, 0 pausas y 1 tirón en 118 s, host p50 2,1 ms (máximo 4,3), latencia p50 11,8 ms, y una sonda de copias en la GPU de 2 min tuvo su peor copia en 9,4 ms; con realtime, 7 pausas y 12 tirones en 121 s, máximo de host 49 ms, latencia p50 12,0 ms. El informe de telemetría sugiere ese ajuste cuando detecta pausas periódicas. |
| Formato, modo directo y bitrate en el iPad (2026-12-08, IPA `a57b3b6`) | Con el medidor visible, el reproductor mostró en modo directo el 0 % de los cuadros en 4:2:0 (sesiones `a3d52fcf` y `cb77a010`) y el 86-89 % en 4:4:4 (`e9f80782`, `33427264`), también con un juego al 95 % de GPU; ambos piden Rec. 601 limitado (`encoderCscMode 0`). 4:4:4 sin cuadros saltados ni corruptos en unos 34.000; en escritorio el host tarda 3,0 ms frente a 2,2. Con 200 Mbps (Sunshine codifica 159) en 4:4:4 y juego: p50 129 y p95 144 Mbps, 0 perdidos en 20.364 cuadros, recepción p50 2,7 ms frente a 1,8 con 79 Mbps. El único corte coincidió con un ping de 210 ms de la PC al router (Wi-Fi de la PC). Que el modo directo ahorre latencia no se puede medir. |
| Contadores del reproductor y Immediate Video Decode de fábrica (2026-12-08) | Sin conexión, `report` y `compact` procesaron 180 s de registros sintéticos con los campos `display_*` y `meter_visible`, y un registro antiguo sin ellos; el script del panel pasó `node --check`. La API se tomó de la documentación de Apple (iOS 17.4: `loadVideoPerformanceMetricsWithCompletionHandler:` y `AVVideoPerformanceMetrics`). El código Objective-C solo se compila en Actions; falta probar en el iPad si los contadores llegan y qué mide `display_delay_ms` con la presentación inmediata. |
| iPad como monitor extendido (2026-12-08) | Primera sesión real: el script, con la API antigua, no vio el ROG tras el cambio de Sunshine y Windows dejó la pantalla virtual a 800 × 600 y 30 Hz como principal; Sunshine no pudo restaurar (`ERROR_GEN_FAILURE` en su comprobación) hasta que se detuvo el script. Con `SetDisplayConfig`, en la PC del proyecto (ROG AUS27BC 2560 × 1440 a 360 Hz principal y ASUS AUS2420 1920 × 1080 a 144 Hz): partiendo de la pantalla virtual sola, como la deja Sunshine, `extend` encendió los dos monitores con sus modos y la pantalla virtual en (4480, 0) en 2 s, Windows aceptó la disposición y `restore` volvió a la normal. En la sesión real de las 23:06 con esta versión, `watch` extendió 3 s después de conectar, con la pantalla virtual a 2752 × 2064 y 120 Hz, y volvió a aplicar la disposición 4 veces sin fallos. Falta comprobar el cierre y la reversión de Sunshine con la disposición extendida. |
| Color y franjas en el iPad (2026-12-08, IPA `a57b3b6`, HEVC 4:2:0 de 8 bits, Rec. 601 limitado) | Se comparó una captura del iPad (JPEG de 1600 × 1200 sin perfil de color) con los píxeles de la misma ventana de Chrome capturada en la PC con `PrintWindow`. En zonas planas los valores coinciden (barra de direcciones 40 y 40, barra de herramientas 60 y 59, fondo (6, 18, 25) y (5, 18, 26)). No hay cambio de gamma: el modelo de gamma 1,961 de Apple para Rec. 709 da un error medio de 6,3 niveles y el de la OETF inversa, de 16,9. El degradado del fondo baja de 38 a 19 en el canal verde en unos 840 px. Chrome lo suaviza alternando ±1 en cada escalón (75 % de vecinos iguales, 24,5 % a un nivel). Esa variación no sobrevive a la compresión de 8 bits en 4:2:0 y quedan franjas. En 10 bits el codificador conserva los valores intermedios. Apple no publica la profundidad de bits del panel (P3, 1000 nits SDR, 1600 nits HDR). |
| Imagen desplazada hacia arriba (2026-12-09, captura del iPad de las 23:28) | Toda la imagen subía unos 10 pt sin cambiar de escala: la barra de tareas empezaba en la fila 1132 de 1200 en vez de la 1144, abajo quedaba una franja negra de unas 10 filas y arriba se cortaban los botones de las ventanas. El medidor seguía a 12 pt del borde, así que solo se movía el vídeo. Causa probable, con **Touch Mode** en Absolute: el `UIScrollView` del vídeo agregaba el área segura del indicador de inicio como margen y aceptaba el desplazamiento del trackpad y la rueda, así que sin zoom podía subir. Corregido sin probar en el iPad: márgenes en Never, desplazamiento y pellizco solo con los dedos, y sin zoom el desplazamiento vuelve a cero. |
| Editor de controles en pantalla (2026-12-09) | `Tests/onscreen_layout_test.c` pasó con GCC 14.2 en Windows: límites de tamaño, controles que no salen de la pantalla, fracciones que se conservan en otra resolución y elección del control bajo el dedo cuando dos se solapan. El código Objective-C todavía no se compiló; faltan el build de Actions y la prueba en el iPad. |

Para volver a ejecutar las pruebas C en Windows con GCC y MinGW, desde la raíz de Moonlight:

```powershell
gcc -std=c11 -O2 -Wall -Wextra -Werror Tests/mouse_geometry_test.c -o "$env:TEMP/mouse_geometry_test.exe"
& "$env:TEMP/mouse_geometry_test.exe"

gcc -std=c11 -O2 -Wall -Wextra -Werror Tests/onscreen_layout_test.c -o "$env:TEMP/onscreen_layout_test.exe"
& "$env:TEMP/onscreen_layout_test.exe"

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
| Controles en pantalla | Con **Touch Mode** en **Touchpad** y controles **Full**: mover y agrandar cada grupo, pellizcar, **Cancel**, **Reset** y **Done**. Que nada llegue a la PC durante la edición, que la disposición siga igual al reconectar y que los sticks y el D-pad agrandados respondan en todo su círculo. Sin disposición propia, todo igual que antes. |
| Vídeo y red | Repite a 30, 60 y 120 FPS y con retardos de 20, 50, 100 y 200 ms. Durante congestión o vídeo congelado, compara la reacción inmediata del cursor nativo con el tiempo de respuesta de Windows. |

Las cifras de la prueba de geometría corresponden al espacio de referencia del protocolo. La coincidencia con píxeles de un monitor real, la cadencia efectiva de ProMotion y la latencia percibida quedan por medir en el iPad.

## Archivos modificados

| Checkout | Archivos |
| --- | --- |
| Moonlight iOS | `Limelight/Input/{ControllerSupport.h,ControllerSupport.m,StreamView.h,StreamView.m,MouseGeometry.h,MouseInputSettings.h,MouseInputSettings.m,RemoteCursorCapture.h,OnScreenControls.h,OnScreenControls.m,OnScreenLayout.h}` |
| Moonlight iOS | `Limelight/Stream/{Connection.h,Connection.m,ConnectionCallbacks.h,StreamConfiguration.h,StreamManager.h,StreamManager.m,VideoDecoderRenderer.h,VideoDecoderRenderer.m}` |
| Moonlight iOS | `Limelight/ViewControllers/{MainFrameViewController.m,SettingsViewController.m,StreamFrameViewController.m,MouseSettingsViewController.h,MouseSettingsViewController.m}`, `Moonlight.xcodeproj/project.pbxproj` |
| Moonlight iOS | `Tests/{mouse_geometry_test.c,mouse_queue_test.c,onscreen_layout_test.c}`, `patches/moonlight-common-c-cursor-shape.patch`, `tools/telemetry/{sunlink_telemetry.py,dashboard.html}`, `tools/display/{sunlink_display.py,make_icon.py,desktop-extended.png}`, `docs/mouse-input.md` |
| moonlight-common-c | Revisión base `421bd74e`. Parche opcional sobre `src/{ControlStream.c,Limelight.h}`. |
| Sunshine | `src/{cursor_capture.h,input.cpp,rtsp.cpp,stream.cpp}`, `src/platform/windows/{cursor_shape.h,display_base.cpp}`, `tests/unit/test_cursor_capture.cpp` |
