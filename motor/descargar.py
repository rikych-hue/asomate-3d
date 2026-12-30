"""Descarga el video de un enlace y avisa del avance a Godot.
Proyecto creado por Rpower.

Usa yt-dlp y FFmpeg. Ver CREDITOS.md.

Uso: descargar.py <puerto> <enlace> <carpeta>     (lo lanza Godot)
"""
import glob
import json
import os
import re
import socket
import sys
import time

import yt_dlp


DIRECTO = ("bv*[height<=1080][vcodec^=avc1][protocol=https]+ba[ext=m4a]"
           "/bv*[height<=1080]+ba/b[height<=1080]/b")
POR_PARTES = ("bv*[height<=1080][vcodec^=avc1][protocol^=m3u8]+ba[ext=m4a]"
              "/b[height<=1080][protocol^=m3u8]/" + DIRECTO)
# YouTube a veces corta la descarga a medias (error 403). Se pide un enlace nuevo, que
# continua donde se quedo; si vuelve a fallar, se baja por partes.
INTENTOS = (DIRECTO, DIRECTO, POR_PARTES, POR_PARTES)


class Cancelado(Exception):
    pass


class Callado:
    def debug(self, _m): pass
    def info(self, _m): pass
    def warning(self, _m): pass
    def error(self, _m): pass


def principal(puerto, enlace, carpeta):
    s = socket.create_connection(("127.0.0.1", puerto))

    def mandar(**m):
        try:
            s.sendall((json.dumps(m) + "\n").encode())
        except OSError:
            raise Cancelado  # Godot cancelo o se cerro

    archivos = []

    def avance(d):
        nombre = d.get("filename")
        if nombre not in archivos:
            archivos.append(nombre)
        total = d.get("total_bytes") or d.get("total_bytes_estimate") or 0
        p = d.get("downloaded_bytes", 0) / total if total else 0
        # Primero baja la imagen (casi todo el peso) y luego el sonido.
        p = p * 0.93 if len(archivos) == 1 else 0.93 + p * 0.07
        mandar(p=round(min(p, 1.0), 3), estado="Descargando video…")

    opciones = {
        "merge_output_format": "mp4",
        "outtmpl": os.path.join(carpeta, "%(extractor)s-%(id)s.%(ext)s"),
        "noplaylist": True,
        "playlist_items": "1",
        "restrictfilenames": True,
        "progress_hooks": [avance],
        "logger": Callado(),
        "noprogress": True,
    }
    try:
        if not re.match(r"https?://", enlace):
            raise ValueError("El enlace debe empezar con https://")
        os.makedirs(carpeta, exist_ok=True)
        mandar(p=0, estado="Buscando el video…")
        for n, formato in enumerate(INTENTOS):
            archivos.clear()
            try:
                with yt_dlp.YoutubeDL({**opciones, "format": formato}) as y:
                    info = y.extract_info(enlace, download=False)
                    if info.get("entries"):
                        info = next(iter(info["entries"]))
                    if info.get("is_live"):
                        raise ValueError("Los videos en vivo no se pueden abrir")
                    info = y.process_ie_result(info, download=True)
                break
            except yt_dlp.utils.DownloadError as e:
                cortada = re.search(r"unable to download video data|HTTP Error (403|5\d\d)|fragment|"
                                    r"timed out|Connection|bytes read", str(e))
                if not cortada or n == len(INTENTOS) - 1:
                    raise
                mandar(p=0, estado="Se cortó la descarga; reintentando…")
                time.sleep(1 + n)
        ruta = info["requested_downloads"][0]["filepath"]
        for resto in glob.glob(glob.escape(os.path.splitext(ruta)[0]) + ".f*.part*"):
            os.remove(resto)  # pedazos de intentos cortados de este mismo video
        mandar(listo=ruta, titulo=info.get("title") or "")
    except Cancelado:
        pass
    except Exception as e:
        texto = re.sub(r"\x1b\[[0-9;]*m", "", str(e)).replace("ERROR: ", "")
        try:
            mandar(error=texto.split("\n")[0][:220])
        except Cancelado:
            pass


if __name__ == "__main__":
    principal(int(sys.argv[1]), sys.argv[2], sys.argv[3])
