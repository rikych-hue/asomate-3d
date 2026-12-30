<div align="center">

# 🎬 ASÓMATE 3D

## Convierte tu monitor o TV en 3D

### Sin lentes. En tiempo real.

![Demostración: la imagen cambia de perspectiva](docs/demo.gif)

**Mueve la cabeza y mira la escena desde otro ángulo, como si la pantalla fuera una ventana.**

Creado por **Rpower**

</div>

---

## 📸 Fotos cinemáticas como las de Google Fotos, pero en tu computadora

¿Te gustan las fotos que cobran vida con un movimiento de cámara? Aquí las haces tú, **en local**: tus
fotos no se suben a ningún lado y tú decides cuáles, cómo se mueven y cuándo guardarlas en video.

![La misma foto vista desde un costado](docs/foto3d.jpg)

**Por qué es divertido:** mueves la cabeza y la foto o el video responde, como si te asomaras por una ventana.

**Para qué sirve:** revivir fotos de familia, dar movimiento a fotos fijas para tus videos y entregar algo
distinto si eres fotógrafo.

---

## ✨ Qué hace

- 🧠 **Convierte cualquier video 2D a 3D** mientras lo ves, sin procesarlo antes.
- 🔗 **Pega un enlace y listo:** lo descarga y lo abre en pantalla completa.
- 📸 **Pausa y obtén una foto 3D:** recalcula el cuadro con más detalle y reconstruye con IA lo
  que hay detrás de los objetos, para asomarte más sin que se deforme.
- 🖼️ **Tus fotos en 3D:** arrastra una carpeta y elige: pase de diapositivas (10 s por foto), ajustar tu look o crear un video.
- ✨ **Acabado cinematográfico:** en tus fotos y en el cuadro que pauses, la IA separa a las personas con un
  contorno suave y reconstruye el fondo. En un video tarda unos 15 segundos; la primera vez, unos 35.
- 🎛️ **Mi look:** al pausar aparece una pestaña con 8 palancas para ajustar el render en vivo y guardarlo.
- 🎬 **Fotos a video:** crea un MP4 Full HD para YouTube con 7 segundos por foto, paneo 3D de izquierda
  a derecha y zoom suave. Se guarda en la carpeta de las fotos.
- 👀 **Sigue tu cabeza** con una cámara web normal.
- 🖱️ **También con mouse o joystick**, si no tienes cámara.
- 🖥️ **Full HD** en tu monitor, o en tu TV conectada a la computadora.
- 🔒 **Privado:** todo se procesa en tu equipo; la cámara no guarda ni envía imágenes.

![Video 2D, profundidad calculada y vista 3D](docs/pasos.jpg)

**La diferencia al pausar** (misma vista, desde un costado):

![Video en vivo y foto 3D](docs/foto3d.jpg)

> Es una ilusión de profundidad por movimiento (paralaje): la perspectiva sigue a una
> persona a la vez y se nota al moverte.

## Requisitos

- Windows 10/11 y una GPU con DirectX 12. Probado con una NVIDIA Quadro P5200:
  Full HD a 30 fps, con la GPU cerca del 57 %.
- [Python 3.12](https://www.python.org) y [FFmpeg](https://ffmpeg.org) (para el sonido):

```powershell
winget install Python.Python.3.12
winget install Gyan.FFmpeg
```

## Instalar

```powershell
powershell -ExecutionPolicy Bypass -File instalar.ps1
```

Descarga Godot, las librerías y los modelos dentro de esta carpeta (unos 1 GB).

## Usar

Doble clic en `Asomate 3D.bat`. Al abrir tarda unos 20 segundos en precargar la IA; después
todo corre fluido. Son dos pasos:

**1. Pega el enlace del video** y pulsa **Ver en 3D**, o **arrastra** un video, fotos o una carpeta.

![Pantalla de inicio](docs/paso1.jpg)

**2. Disfrútalo:** se abre solo en pantalla completa y la cámara sigue tu cabeza.

![Video en 3D siguiendo la cabeza](docs/paso2.jpg)

Siéntate como siempre y pulsa **C** para centrarte. Para verlo en una TV, conéctala por HDMI.
Con **Esc** sales de la pantalla completa.

> **Sobre los enlaces:** el video se descarga a `videos/descargas` con yt-dlp. Hazlo solo con
> videos tuyos, de licencia libre o que tengas permiso de descargar, y respeta los términos
> de cada sitio. Los de YouTube, por ejemplo, restringen las descargas.

| Acción | Teclado / mouse | Joystick |
|---|---|---|
| Mover la vista | mouse | palanca izquierda |
| Profundidad | ↑ ↓ | palanca derecha vertical |
| Foco (qué queda fijo) | deslizador | palanca derecha horizontal |
| Encender / apagar cámara | T | |
| Centrar la cabeza | C | |
| Llenar pantalla / cuadro completo | R | |
| Pausa (foto 3D) | espacio | A |
| ±10 segundos, o cambiar de foto | ← → | LB / RB |
| Cambiar modo | M | Y |
| Pantalla completa | F | X |

## Cómo funciona

```
video ─► motor/motor.py ── color + profundidad ──► godot/ (shader de paralaje) ─► pantalla
cámara ─► motor/cabeza.py ── posición de la cabeza ──┘
```

- `motor/motor.py`: decodifica, calcula la profundidad y reproduce el audio, que marca el tiempo.
- `motor/cabeza.py`: sigue la cabeza con la cámara.
- `godot/cine.gd` y `motor/cine.py`: acabado cinematográfico de las fotos y de la pausa.
- `godot/exportar.gd`, `motor/cine.py` y `motor/exportar.py`: fotos a video MP4.
- `godot/look.gd`: pestaña "Mi look".
- `motor/foto.py`: foto 3D en pausa, en procesos aparte.
- `motor/descargar.py`: descarga el video del enlace.
- `godot/vista3d.gdshader`: redibuja cada cuadro desde el nuevo punto de vista.

Ajustes: `LADO_MODELO` en `motor.py` (más alto = más detalle y más lento) y `ALCANCE_CM`
en `principal.gd` (menos cm = más sensible).

## Privacidad

La cámara se enciende al empezar un video solo si la casilla «Seguir mi cabeza» está marcada
(viene marcada), y se apaga con **T** o al cerrar. Sus imágenes se procesan en memoria, en tu equipo: no se
guardan ni se envían.

## Limitaciones

- En video, el fondo junto a los objetos se rellena por reflejo; en pausa se reconstruye con IA.
- En ambos casos, lo que estaba tapado es una estimación, no la escena real.
- No abre fotos RAW (NEF, CR3…) ni HEIC: expórtalas a JPG.
- El joystick no se ha probado con un mando físico.

## Créditos

Idea original y dirección: **Rpower**.

Usa Godot, Depth Anything V2, YuNet, ONNX Runtime, OpenCV, FFmpeg y otras piezas de sus
respectivos autores. Imágenes de la demostración: *Caminandes 3: Llamigos*,
(CC) Blender Foundation. Reconocimientos y licencias en [CREDITOS.md](CREDITOS.md).

## Licencia

Lo propio de este proyecto se comparte con licencia [MIT](LICENSE), de Rpower: puedes usarlo, cambiarlo y compartirlo conservando el aviso de autoría. Las piezas de otras personas conservan su propia licencia: ver [CREDITOS.md](CREDITOS.md). Las imágenes de `docs/` usan escenas de Blender Foundation (CC Atribución).
