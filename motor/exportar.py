"""Recibe cuadros ya dibujados por Godot y los guarda como MP4 listo para YouTube.
Proyecto creado por Rpower.

Usa FFmpeg con x264. Ver CREDITOS.md.

Uso: exportar.py <puerto> <salida.mp4> <ancho> <alto> <fps>     (lo lanza Godot)
Cada cuadro llega como RGBA. Un byte 1 antes de cada cuadro; un byte 0 al terminar.
Si la conexion se corta antes, se cancelo: no se deja un video a medias.
"""
import ctypes
import json
import os
import queue
import shutil
import socket
import subprocess
import sys
import tempfile
import threading


class Cortado(Exception):
    """Godot cancelo o se cerro."""


def ram_libre():
    """Bytes de memoria fisica libre."""
    class Estado(ctypes.Structure):
        _fields_ = [("largo", ctypes.c_ulong), ("carga", ctypes.c_ulong)] + [
            (n, ctypes.c_ulonglong) for n in ("total", "libre", "c", "d", "e", "f", "g")]
    e = Estado(largo=ctypes.sizeof(Estado))
    try:
        ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(e))
        return e.libre
    except AttributeError:
        return 2 << 30


def leer(s, vista):
    n = 0
    while n < len(vista):
        try:
            k = s.recv_into(vista[n:])
        except OSError as e:
            raise Cortado(str(e))
        if not k:
            raise Cortado("conexion cerrada")
        n += k


def principal(puerto, salida, ancho, alto, fps):
    s = socket.create_connection(("127.0.0.1", puerto))
    s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 1 << 24)
    parcial = salida[:-4] + ".parcial.mp4"
    proc = None

    def responder(**m):
        try:
            s.sendall((json.dumps(m) + "\n").encode())
        except OSError:
            pass

    errores = tempfile.TemporaryFile()
    try:
        ffmpeg = shutil.which("ffmpeg")
        if not ffmpeg:
            raise RuntimeError("Falta FFmpeg")
        proc = subprocess.Popen(
            [ffmpeg, "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgba",
             "-s", f"{ancho}x{alto}", "-r", str(fps), "-i", "-",
             # Colores y formato que recomienda YouTube: H.264 High, 4:2:0, BT.709
             "-vf", "scale=out_color_matrix=bt709:out_range=tv:flags=accurate_rnd+full_chroma_int,"
                    "format=yuv420p",
             "-c:v", "libx264", "-preset", "medium", "-crf", "16", "-profile:v", "high",
             "-bf", "2", "-g", str(fps // 2), "-colorspace", "bt709", "-color_primaries", "bt709",
             "-color_trc", "bt709", "-color_range", "tv", "-movflags", "+faststart", parcial],
            stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=errores,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        # Los cuadros esperan en RAM: Godot dibuja sin frenarse mientras FFmpeg codifica.
        # Como mucho un tercio de la memoria libre, y nunca mas de 4 GB.
        tam = ancho * alto * 4
        cola = queue.Queue(max(4, int(min(ram_libre() / 3, 4 << 30) // tam)))
        falla = []

        def codificar():
            while (cuadro := cola.get()) is not None:
                if falla:
                    continue  # solo vaciar la cola
                try:
                    proc.stdin.write(cuadro)
                except OSError as e:  # disco lleno, carpeta protegida...
                    falla.append(e)

        hilo = threading.Thread(target=codificar, daemon=True)
        hilo.start()
        marca = bytearray(1)
        while True:
            leer(s, memoryview(marca))
            if marca[0] == 0:
                break
            cuadro = bytearray(tam)
            leer(s, memoryview(cuadro))
            cola.put(cuadro)
            if falla:
                break
        cola.put(None)
        hilo.join()
        if falla:
            proc.wait()
            raise RuntimeError(f"FFmpeg se detuvo ({falla[0]})")
        proc.stdin.close()
        if proc.wait() != 0:
            raise RuntimeError("FFmpeg no pudo guardar el video")
        os.replace(parcial, salida)
        responder(listo=salida)
        return
    except Cortado as e:
        print("exportar: cortado:", e, file=sys.stderr, flush=True)
    except Exception as e:
        errores.seek(0)
        detalle = errores.read().decode("utf-8", "replace").strip().split("\n")[0]
        responder(error=(detalle or str(e))[:200])
    if proc:
        proc.kill()
        proc.wait()
    if os.path.exists(parcial):
        os.remove(parcial)


if __name__ == "__main__":
    principal(int(sys.argv[1]), sys.argv[2], *map(int, sys.argv[3:6]))
