# Créditos de Asómate 3D

## Creador del proyecto

**Rpower**: idea original, diseño de la
experiencia, dirección y pruebas.

La idea: un reproductor que convierte cualquier video 2D a 3D en tiempo real, sin
lentes, con paralaje controlado por mouse, joystick o el movimiento de la cabeza.

El código de este repositorio se escribió con ayuda de Claude Code (Anthropic).

## Piezas de otras personas

Este proyecto es posible gracias a su trabajo. No son obra del creador del proyecto.

Este repositorio **no incluye** estos componentes: `instalar.ps1` los descarga de su
fuente oficial (FFmpeg se instala aparte). Cada uno conserva su autoría y su licencia.

| Componente | Para qué se usa | Autores | Licencia |
|---|---|---|---|
| [Godot Engine](https://godotengine.org) 4.8 | Interfaz y efecto 3D | Juan Linietsky, Ariel Manzur y colaboradores de Godot | MIT |
| [Depth Anything V2 Small](https://github.com/DepthAnything/Depth-Anything-V2) | Profundidad de cada cuadro | Lihe Yang, Bingyi Kang, Zilong Huang, Zhen Zhao, Xiaogang Xu, Jiashi Feng, Hengshuang Zhao | Apache-2.0 |
| [Versión ONNX del modelo](https://huggingface.co/onnx-community/depth-anything-v2-small) | Formato para ONNX Runtime | onnx-community (Hugging Face) | Apache-2.0 |
| [LaMa](https://github.com/advimman/lama) | Reconstruye el fondo en la foto 3D | Roman Suvorov, Elizaveta Logacheva, Anton Mashikhin, Anastasia Remizova, Arsenii Ashukha, Aleksei Silvestrov, Naejin Kong, Harshith Goka, Kiwoong Park, Victor Lempitsky | Apache-2.0 |
| [Versión ONNX de LaMa](https://huggingface.co/Carve/LaMa-ONNX) | Formato para ONNX Runtime | Carve | Apache-2.0 |
| [BiRefNet](https://github.com/ZhengPeng7/BiRefNet) | Contorno de las personas al crear videos de fotos | Peng Zheng, Dehong Gao, Deng-Ping Fan, Li Liu, Jorma Laaksonen, Wanli Ouyang, Nicu Sebe | MIT |
| [Versión ONNX de BiRefNet](https://github.com/danielgatis/rembg) | Formato para ONNX Runtime | Daniel Gatis (rembg) | MIT |
| [YuNet](https://github.com/opencv/opencv_zoo/tree/main/models/face_detection_yunet) | Seguimiento de la cabeza | Shiqi Yu y colaboradores; distribuido por OpenCV Zoo | MIT |
| [ONNX Runtime](https://onnxruntime.ai) (DirectML) | Ejecuta la IA en la GPU | Microsoft | MIT; incluye avisos de terceros |
| [OpenCV](https://opencv.org) / opencv-python | Lee el video y la cámara | Equipo y colaboradores de OpenCV | Apache-2.0 |
| [NumPy](https://numpy.org) | Cálculo numérico | Travis E. Oliphant y colaboradores | BSD-3-Clause y otras |
| [python-sounddevice](https://python-sounddevice.readthedocs.io) | Salida de audio | Matthias Geier; usa PortAudio | MIT |
| [FFmpeg](https://ffmpeg.org) | Decodifica el audio y crea los MP4 (con x264, de VideoLAN) | Desarrolladores de FFmpeg; compilación para Windows de Gyan Doshi | GPL v3 (compilación *full*) |
| [yt-dlp](https://github.com/yt-dlp/yt-dlp) | Descarga el video del enlace | pukkandan y colaboradores de yt-dlp | Unlicense |
| msvc-runtime | DLL de Visual C++ | Microsoft | Propietaria, redistribuible |
| [Python](https://www.python.org) | Lenguaje del motor | Python Software Foundation y colaboradores | PSF |

Solo la versión **Small** de Depth Anything V2 es Apache-2.0. Las versiones Base, Large
y Giant son CC-BY-NC-4.0 y no permiten uso comercial.

## Imágenes de la demostración

Las imágenes de `docs/` usan escenas de
[*Caminandes 3: Llamigos*](https://www.youtube.com/watch?v=SkVqJ1SGeL0), (CC) Blender
Foundation, licencia Creative Commons Atribución. Cambios: efecto 3D, textos e interfaz.

## Investigación

- L. Yang et al., *Depth Anything V2*, 2024.
- R. Suvorov et al., *Resolution-robust Large Mask Inpainting with Fourier Convolutions* (LaMa), WACV 2022.
- W. Wu, H. Peng, S. Yu, [*YuNet: A Tiny Millisecond-level Face Detector*](https://link.springer.com/article/10.1007/s11633-023-1423-y), 2023.
- G. Casiez, N. Roussel, D. Vogel, *1€ Filter*, CHI 2012: suaviza el movimiento de la cabeza.
