"""Motor del reproductor 2D a 3D.
Proyecto creado por Rpower.

Decodifica el video, estima la profundidad de cada cuadro en la GPU, reproduce
el audio (que es el reloj maestro) y manda color + profundidad a Godot.

Usa Depth Anything V2 Small (Lihe Yang et al.), ONNX Runtime (Microsoft), OpenCV,
NumPy, python-sounddevice (Matthias Geier) y FFmpeg. Ver CREDITOS.md.

Uso: motor.py <puerto>          (lo lanza Godot)
     motor.py --prueba <video>  (mide velocidad sin Godot)
"""
import json
import math
import multiprocessing
import os
import queue
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
from collections import deque

import cv2
import numpy as np
import onnxruntime as ort

AQUI = os.path.dirname(os.path.abspath(__file__))
MODELO = os.path.join(AQUI, "modelos", "depth_anything_v2_small.onnx")
CACHE_GPU = os.path.join(AQUI, "gpu.json")
ANCHO_MAX = 1920
ALTO_MAX = 1440      # para fotos verticales
RESERVA = 24        # cuadros listos por adelantado: absorben cualquier tropiezo
LADO_MODELO = 392   # lado largo de la entrada del modelo, multiplo de 14
SR = 48000

MSG_INFO, MSG_CUADRO, MSG_FIN, MSG_ERROR, MSG_FOTO = 1, 2, 3, 4, 5


def log(*a):
    print(*a, file=sys.stderr, flush=True)


# ---------------------------------------------------------------- profundidad
class Profundidad:
    MEDIA = np.array([0.485, 0.456, 0.406], np.float32) * 255
    DESV = np.array([0.229, 0.224, 0.225], np.float32) * 255

    def __init__(self):
        self.sesiones = {}
        self.gpu = self._elegir_gpu()
        self.reiniciar()

    def reiniciar(self):
        self.mapa = None
        self.rango = None
        self.mini = None

    def _crear(self, gpu, w, h):
        so = ort.SessionOptions()
        so.log_severity_level = 3
        so.enable_mem_pattern = False  # requisito de DirectML
        so.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
        for nombre, valor in (("batch_size", 1), ("height", h), ("width", w)):
            so.add_free_dimension_override_by_name(nombre, valor)
        prov = [("DmlExecutionProvider", {"device_id": gpu})]
        if gpu < 0:
            prov = ["CPUExecutionProvider"]
        s = ort.InferenceSession(MODELO, so, providers=prov)
        if gpu >= 0 and "DmlExecutionProvider" not in s.get_providers():
            raise RuntimeError("DirectML no disponible")
        return s

    def _elegir_gpu(self):
        """Con dos GPU (Intel + NVIDIA) mide y se queda con la mas rapida."""
        try:
            with open(CACHE_GPU) as f:
                return int(json.load(f)["gpu"])
        except (OSError, ValueError, KeyError):
            pass
        tiempos = {}
        x = np.zeros((1, 3, 224, LADO_MODELO), np.float32)
        for gpu in (0, 1):
            try:
                s = self._crear(gpu, LADO_MODELO, 224)
                ent = {s.get_inputs()[0].name: x}
                s.run(None, ent)
                t = time.perf_counter()
                for _ in range(5):
                    s.run(None, ent)
                tiempos[gpu] = (time.perf_counter() - t) / 5
            except Exception as e:
                log("GPU", gpu, "descartada:", str(e)[:200])
        log("tiempos por GPU:", tiempos)
        if not tiempos:
            return -1
        mejor = min(tiempos, key=tiempos.get)
        with open(CACHE_GPU, "w") as f:
            json.dump({"gpu": mejor}, f)
        return mejor

    def inferir(self, bgr, lado):
        """Profundidad en bruto, con el lado largo pedido."""
        return self._inferir(bgr, lado)[0]

    def _inferir(self, bgr, lado):
        alto, ancho = bgr.shape[:2]
        esc = lado / max(alto, ancho)
        w = max(14, round(ancho * esc / 14) * 14)
        h = max(14, round(alto * esc / 14) * 14)
        if (w, h) not in self.sesiones:
            if len(self.sesiones) >= 4:  # una por forma de video; las mas usadas quedan listas
                self.sesiones.pop(next(iter(self.sesiones)))
            self.sesiones[(w, h)] = self._crear(self.gpu, w, h)
        s = self.sesiones[(w, h)]

        chico = cv2.resize(bgr, (w, h), interpolation=cv2.INTER_AREA)
        x = (chico[:, :, ::-1].astype(np.float32) - self.MEDIA) / self.DESV
        x = np.ascontiguousarray(x.transpose(2, 0, 1)[None], np.float32)
        d = np.squeeze(s.run(None, {s.get_inputs()[0].name: x})[0]).astype(np.float32)
        return d, chico

    def calcular(self, bgr):
        d, chico = self._inferir(bgr, LADO_MODELO)
        # Corte de escena: no mezclar la profundidad con la toma anterior.
        mini = cv2.resize(chico, (32, 18), interpolation=cv2.INTER_AREA).astype(np.float32)
        corte = self.mini is None or np.abs(mini - self.mini).mean() > 28
        self.mini = mini

        lo, hi = np.percentile(d[::4, ::4], (1, 99))
        if corte or self.rango is None:
            self.rango = [lo, hi]
        else:
            self.rango[0] += 0.1 * (lo - self.rango[0])
            self.rango[1] += 0.1 * (hi - self.rango[1])
        lo, hi = self.rango
        d = np.clip((d - lo) / max(hi - lo, 1e-3), 0, 1)
        # Ensancha un poco lo cercano para que el borde no arrastre el fondo.
        d = cv2.GaussianBlur(cv2.dilate(d, np.ones((3, 3), np.uint8)), (3, 3), 0)

        if corte or self.mapa is None or self.mapa.shape != d.shape:
            self.mapa = d
        else:
            # Suaviza el parpadeo donde casi no cambia; sigue rapido lo que se mueve.
            k = np.clip(np.abs(d - self.mapa) * 12, 0.35, 1.0)
            self.mapa = self.mapa + k * (d - self.mapa)
        return (self.mapa * 255).astype(np.uint8)


def afinar(mapa, alto, ancho):
    """Agranda el mapa con orillas definidas, para que los objetos no se embarren."""
    esc = 960 / max(alto, ancho)
    t = (round(ancho * esc), round(alto * esc))
    d = cv2.resize(mapa, t, interpolation=cv2.INTER_LINEAR)
    k = np.ones((7, 7), np.uint8)
    cerca, lejos = cv2.dilate(d, k), cv2.erode(d, k)
    orilla = cv2.compare(cv2.subtract(cerca, lejos), 16, cv2.CMP_GT)
    medio = cv2.addWeighted(cerca, 0.5, lejos, 0.5, 0)
    es_cerca = cv2.compare(d, medio, cv2.CMP_GE)
    cv2.copyTo(cerca, cv2.bitwise_and(orilla, es_cerca), d)
    cv2.copyTo(lejos, cv2.bitwise_and(orilla, cv2.bitwise_not(es_cerca)), d)
    return cv2.medianBlur(d, 5)  # contorno redondeado, sin dientes


# --------------------------------------------------------------- audio / reloj
class Audio:
    """Reproduce el audio y da la posicion actual. Sin salida de audio usa el
    reloj del sistema."""

    def __init__(self):
        self.lock = threading.Lock()
        self.volumen = 1.0
        self.pausa = True
        self.listo = False
        self.base = 0.0
        self.contados = 0
        self.t_cb = 0.0
        self.ultimo_bloque = 0
        self.buf = deque()
        self.bytes_buf = 0
        self.eof = True
        self.gen = 0
        self.proc = None
        self.t_pared = time.perf_counter()
        self.stream = None
        self.latencia = 0.0
        self.ffmpeg = shutil.which("ffmpeg")
        try:
            import sounddevice as sd
            self.stream = sd.RawOutputStream(samplerate=SR, channels=2, dtype="int16",
                                             callback=self._cb)
            self.stream.start()
            self.latencia = self.stream.latency
        except Exception as e:
            self.stream = None
            log("sin salida de audio:", e)

    def _cb(self, salida, n, _t, _estado):
        pedido = n * 4
        with self.lock:
            trozos, faltan = [], pedido
            if not self.pausa and self.listo:
                while faltan and self.buf:
                    c = self.buf.popleft()
                    if len(c) > faltan:
                        self.buf.appendleft(c[faltan:])
                        c = c[:faltan]
                    trozos.append(c)
                    faltan -= len(c)
                self.bytes_buf -= pedido - faltan
                avance = n if self.eof else (pedido - faltan) // 4
            else:
                avance = 0
            self.contados += avance
            self.ultimo_bloque = avance
            self.t_cb = time.perf_counter()
            vol = self.volumen
        datos = b"".join(trozos) + b"\0" * faltan
        if vol < 0.999:
            datos = (np.frombuffer(datos, np.int16) * vol).astype(np.int16).tobytes()
        salida[:] = datos

    def abrir(self, ruta, t):
        """Prepara el audio desde t; no avanza hasta arrancar()."""
        self.cerrar()
        with self.lock:
            self.gen += 1
            gen = self.gen
            self.buf.clear()
            self.bytes_buf = 0
            self.contados = 0
            self.ultimo_bloque = 0
            self.base = t
            self.listo = False
            self.eof = not (self.ffmpeg and self.stream)
        if self.eof:
            return
        self.proc = subprocess.Popen(
            [self.ffmpeg, "-v", "error", "-nostdin", "-ss", f"{t:.3f}", "-i", ruta,
             "-vn", "-sn", "-f", "s16le", "-ac", "2", "-ar", str(SR), "-"],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        threading.Thread(target=self._leer, args=(self.proc, gen), daemon=True).start()

    def _leer(self, proc, gen):
        while True:
            datos = proc.stdout.read(16384)
            with self.lock:
                if gen != self.gen:
                    return
                if not datos:
                    self.eof = True
                    return
                self.buf.append(datos)
                self.bytes_buf += len(datos)
            while self.bytes_buf > SR * 4 * 2 and gen == self.gen:
                time.sleep(0.02)

    def arrancar(self):
        with self.lock:
            self.t_pared = time.perf_counter()
            self.listo = True

    def pausar(self, si):
        with self.lock:
            if self.stream is None and self.listo:
                ahora = time.perf_counter()
                if si and not self.pausa:
                    self.base += ahora - self.t_pared
                self.t_pared = ahora
            self.pausa = si

    def posicion(self):
        with self.lock:
            if not self.listo:
                return self.base
            ahora = time.perf_counter()
            if self.stream is None:
                return self.base + (0 if self.pausa else ahora - self.t_pared)
            extra = min(ahora - self.t_cb, self.ultimo_bloque / SR)
            return self.base + max(0.0, (self.contados - self.ultimo_bloque) / SR
                                   + extra - self.latencia)

    def cerrar(self):
        with self.lock:
            self.gen += 1
            self.listo = False
        if self.proc:
            self.proc.kill()
            self.proc = None


# ---------------------------------------------------------------- reproductor
def detectar_franjas(ruta, dur):
    """Franjas negras incrustadas: el modelo las tomaria por objetos cercanos.
    Devuelve (arriba, abajo, izquierda, derecha) en pixeles, el minimo comun de
    varias tomas para no recortar escenas oscuras."""
    cap = cv2.VideoCapture(ruta, cv2.CAP_FFMPEG)
    minimo = None
    for i in range(10):
        cap.set(cv2.CAP_PROP_POS_MSEC, dur * (i + 0.5) / 10 * 1000)
        ok, img = cap.read()
        if not ok:
            continue
        g = img.max(axis=2)
        h, w = g.shape
        filas = np.flatnonzero(np.percentile(g, 98, axis=1) > 28)
        cols = np.flatnonzero(np.percentile(g, 98, axis=0) > 28)
        if len(filas) < h * 0.4 or len(cols) < w * 0.4:
            continue  # toma casi negra: no dice nada
        f = np.array([filas[0], h - 1 - filas[-1], cols[0], w - 1 - cols[-1]])
        minimo = f if minimo is None else np.minimum(minimo, f)
    cap.release()
    if minimo is None:
        return (0, 0, 0, 0)
    # 2 px extra: el borde de la franja suele venir difuminado
    return tuple(int(v) + 2 if v >= 6 else 0 for v in minimo)


def preparar_cuadro(bgr, franjas=(0, 0, 0, 0), maximo=(ANCHO_MAX, ALTO_MAX)):
    h, w = bgr.shape[:2]
    a, b, i, d = franjas
    if any(franjas):
        bgr = bgr[a:h - b, i:w - d]
        h, w = bgr.shape[:2]
    esc = min(1.0, maximo[0] / w, maximo[1] / h)
    w2, h2 = int(w * esc) // 4 * 4, int(h * esc) // 4 * 4
    if (w2, h2) != (w, h) or not bgr.flags.c_contiguous:
        bgr = cv2.resize(bgr, (w2, h2), interpolation=cv2.INTER_AREA)
    return bgr


def leer_imagen(ruta):
    """cv2.imread no admite acentos en Windows; imdecode si, y respeta la rotacion."""
    try:
        return cv2.imdecode(np.fromfile(ruta, np.uint8), cv2.IMREAD_COLOR)
    except (OSError, cv2.error):
        return None


class Reproductor:
    def __init__(self, enviar):
        self.enviar = enviar
        self.prof = Profundidad()
        self.audio = Audio()
        self.gen = 0
        self.ruta = None
        self.peticion = None  # (gen, ruta, t)
        self.cond = threading.Condition()
        self.q_dec = queue.Queue(4)
        self.q_env = queue.Queue(RESERVA)
        self.avance = 0.1               # precarga: 0 a 1
        self.fin_leido = False
        self.ultimo = None              # cuadro que esta en pantalla
        self.pedir_foto = threading.Event()
        threading.Thread(target=self._fotos, daemon=True).start()
        for f in (self._decodificar, self._inferir, self._emitir):
            threading.Thread(target=self._vigilar, args=(f,), daemon=True).start()

    def _vigilar(self, f):
        try:
            f()
        except OSError:
            os._exit(0)  # Godot se cerro
        except Exception as e:
            import traceback
            traceback.print_exc()
            try:
                self.enviar(MSG_ERROR, f"{type(e).__name__}: {e}".encode())
            finally:
                os._exit(1)

    def ir_a(self, ruta, t):
        with self.cond:
            self.gen += 1
            self.ruta = ruta
            self.audio.cerrar()
            self.peticion = (self.gen, ruta, None if t is None else max(0.0, t))
            self.cond.notify_all()

    def comando(self, m):
        c = m.get("c")
        if c == "abrir":
            self.audio.pausar(False)
            self.ir_a(m["ruta"], 0.0)
        elif c == "imagen":
            self.audio.pausar(True)
            self.ir_a(m["ruta"], None)
        elif c == "buscar" and self.ruta:
            self.ir_a(self.ruta, float(m["t"]))
        elif c == "pausa":
            self.audio.pausar(bool(m["v"]))
            if m["v"]:
                self.pedir_foto.set()
        elif c == "volumen":
            self.audio.volumen = min(1.0, max(0.0, float(m["v"])))

    def _poner(self, q, item):
        while item[0] == self.gen:
            try:
                q.put(item, timeout=0.05)
                return True
            except queue.Full:
                pass
        return False

    def _encolar(self, gen, pts, img, periodo):
        yuv = cv2.cvtColor(img, cv2.COLOR_BGR2YUV_I420)
        return self._poner(self.q_dec, (gen, pts, img, yuv, periodo))

    def _decodificar(self):
        cap, abierto = None, None
        while True:
            with self.cond:
                while self.peticion is None:
                    self.cond.wait()
                gen, ruta, t0 = self.peticion
                self.peticion = None
            if t0 is None:  # foto suelta: un solo cuadro
                if cap:
                    cap.release()
                cap, abierto = None, None
                img = leer_imagen(ruta)
                if img is None:
                    self.enviar(MSG_ERROR, f"No se pudo abrir la foto: {ruta}".encode())
                else:
                    self._encolar(gen, -float(gen), preparar_cuadro(img), 1.0)
                continue
            if ruta != abierto:
                if cap:
                    cap.release()
                cap = cv2.VideoCapture(ruta, cv2.CAP_FFMPEG)
                abierto = ruta
                if not cap.isOpened():
                    abierto = None
                    self.enviar(MSG_ERROR, f"No se pudo abrir: {ruta}".encode())
                    continue
                fps = cap.get(cv2.CAP_PROP_FPS)
                fps = fps if 1 <= fps <= 240 else 30.0
                dur = max(0.0, cap.get(cv2.CAP_PROP_FRAME_COUNT) / fps)
                franjas = detectar_franjas(ruta, dur)
                log("franjas negras:", franjas)
                self.enviar(MSG_INFO, json.dumps(
                    {"duracion": dur, "fps": fps, "ruta": ruta,
                     "gpu": self.prof.gpu}).encode())
            cap.set(cv2.CAP_PROP_POS_MSEC, t0 * 1000)
            pts = t0 - 1 / fps
            while gen == self.gen:
                ok, img = cap.read()
                if not ok:
                    self._poner(self.q_dec, (gen, None, None, None, None))
                    break
                leido = cap.get(cv2.CAP_PROP_POS_MSEC) / 1000
                pts = leido if leido > pts else pts + 1 / fps
                if not self._encolar(gen, pts, preparar_cuadro(img, franjas), 1 / fps):
                    break

    def _inferir(self):
        gen_ant, mapa = None, None
        costo, faltan, llenando = 0.028, 0, True
        while True:
            gen, pts, img, yuv, periodo = self.q_dec.get()
            if gen != self.gen:
                continue
            if img is None:
                self.fin_leido = True
                self._poner(self.q_env, (gen, None, None, None))
                continue
            if gen != gen_ant:
                self.fin_leido = False
                self.prof.reiniciar()
                gen_ant, mapa, llenando = gen, None, True
            # Si la GPU no alcanza, reutiliza la ultima profundidad.
            justo = self.audio.listo and pts - self.audio.posicion() < 0.05
            # Un mapa repetido parte las siluetas que se mueven: con reserva suficiente se
            # calcula en cada cuadro. Solo si se agota se salta alguno: primero la fluidez.
            reserva = self.q_env.qsize()
            llenando = llenando and reserva < RESERVA // 2
            holgado = llenando or reserva >= RESERVA // 3
            if mapa is None or ((holgado or faltan <= 0) and not justo):
                t = time.perf_counter()
                primera = mapa is None
                mapa = afinar(self.prof.calcular(img), *img.shape[:2])
                if not primera:  # la primera incluye preparar el modelo
                    costo += 0.1 * (min(time.perf_counter() - t, 0.2) - costo)
                faltan = math.ceil(costo / (periodo * 0.95))
            faltan -= 1
            self._poner(self.q_env, (gen, pts, yuv, mapa))

    def _emitir(self):
        gen_ant, t_envio = None, 0.0
        while True:
            gen, pts, yuv, mapa = self.q_env.get()
            if gen != self.gen:
                continue
            if pts is None:
                self.enviar(MSG_FIN, b"")
                continue
            if gen != gen_ant:
                gen_ant = gen
                # Junta una reserva antes de arrancar, para que empiece sin tirones.
                if pts >= 0:  # las fotos llevan tiempo negativo y no tienen audio
                    self.audio.abrir(self.ruta, pts)
                fin = time.perf_counter() + 1.5
                while (pts >= 0 and gen == self.gen and self.q_env.qsize() < RESERVA // 2
                       and not self.fin_leido and time.perf_counter() < fin):
                    time.sleep(0.005)
                if gen != self.gen:
                    continue
                if pts >= 0:
                    self.audio.arrancar()
            else:
                while gen == self.gen and self.audio.posicion() < pts - 0.002:
                    time.sleep(0.002)
                if gen != self.gen:
                    continue
                ahora = time.perf_counter()
                if self.audio.posicion() - pts > 0.1 and ahora - t_envio < 0.25:
                    continue  # muy tarde: descartar
            h, w = yuv.shape[0] * 2 // 3, yuv.shape[1]
            cab = struct.pack("<dHHHH", pts, w, h, mapa.shape[1], mapa.shape[0])
            self.enviar(MSG_CUADRO, cab + yuv.tobytes() + mapa.tobytes())
            t_envio = time.perf_counter()
            self.ultimo = (pts, yuv, mapa)
            if self.audio.pausa:
                self.pedir_foto.set()

    def _fotos(self):
        """En pausa, pide a otros procesos una version mejorada del cuadro."""
        import foto

        def lanzar(funcion):
            con, hijo = multiprocessing.Pipe()
            multiprocessing.Process(target=funcion, args=(hijo,), daemon=True).start()
            hijo.close()
            return con

        def mandar(pts, etapa, nitida, fondo_p, fondo_c):
            h, w = nitida.shape
            self.enviar(MSG_FOTO, struct.pack("<dHHHH", pts, w, h, etapa, 0)
                        + nitida.tobytes() + fondo_p.tobytes()
                        + fondo_c[:, :, ::-1].tobytes())

        try:
            detalle, fondo = lanzar(foto.servir_detalle), lanzar(foto.servir_fondo)
            # Un solo encargo a la vez: con dos, ambos procesos se bloquearian al enviar.
            n = 0
            detalle.recv()
            self.avance = 0.55
            try:
                fondo.recv()
                fondo_libre = True
            except (EOFError, OSError):
                fondo = None
            self.avance = 1.0
            while True:
                self.pedir_foto.wait()
                self.pedir_foto.clear()
                time.sleep(0.12)  # por si solo esta avanzando o buscando
                u = self.ultimo
                if u is None or not self.audio.pausa or self.pedir_foto.is_set():
                    continue

                def vigente():
                    return self.audio.pausa and self.ultimo is u

                pts, yuv, mapa = u
                if pts < 0:
                    continue  # las fotos sueltas las prepara cine.py
                bgr = cv2.cvtColor(yuv, cv2.COLOR_YUV2BGR_I420)
                n += 1
                # El mismo cuadro, para el metodo cinematografico (cine.py)
                ruta = os.path.join(tempfile.gettempdir(), f"asomate_{os.getpid()}_{n}.bmp")
                try:
                    cv2.imencode(".bmp", bgr)[1].tofile(ruta)
                    self.enviar(MSG_INFO, json.dumps({"pausa": ruta, "pts": pts}).encode())
                except OSError as e:
                    log("no se pudo guardar el cuadro en pausa:", e)
                detalle.send((n, bgr, mapa))
                r = detalle.recv()
                if not vigente():
                    continue
                _, nitida, fondo_p, fondo_c, mascara = r
                mandar(pts, 1, nitida, fondo_p, fondo_c)
                if fondo is None:
                    continue
                try:
                    enviado = False
                    while vigente():
                        if fondo_libre and not enviado:
                            fondo.send((n, bgr, mascara))
                            enviado, fondo_libre = True, False
                        if fondo.poll(0.05):
                            k, color = fondo.recv()
                            fondo_libre = True
                            if k and k == n and vigente():
                                mandar(pts, 2, nitida, fondo_p, color)
                                break
                except (EOFError, OSError):
                    log("fondo reconstruido no disponible")
                    fondo = None
        except (EOFError, OSError) as e:
            self.avance = 1.0  # sin foto 3D, pero el video funciona
            log("foto 3D no disponible:", e)


def principal(puerto):
    datos = socket.create_connection(("127.0.0.1", puerto))
    datos.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 8 << 20)
    datos.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    ordenes = socket.create_connection(("127.0.0.1", puerto))
    lock = threading.Lock()

    def enviar(tipo, cuerpo):
        with lock:
            datos.sendall(struct.pack("<BI", tipo, len(cuerpo)) + cuerpo)

    try:
        rep = Reproductor(enviar)
    except Exception as e:
        enviar(MSG_ERROR, f"No arranco el motor: {e}".encode())
        raise
    # Precarga todo antes de empezar: asi nada compite con el video.
    rep.prof.calcular(np.zeros((1080, 1920, 3), np.uint8))
    rep.prof.reiniciar()
    limite = time.perf_counter() + 60
    while rep.avance < 1 and time.perf_counter() < limite:
        enviar(MSG_INFO, json.dumps({"carga": rep.avance}).encode())
        time.sleep(0.1)
    enviar(MSG_INFO, json.dumps({"listo": True, "gpu": rep.prof.gpu}).encode())
    try:
        for linea in ordenes.makefile("r", encoding="utf-8"):
            if linea.strip():
                rep.comando(json.loads(linea))
    except OSError:
        pass
    rep.audio.cerrar()
    os._exit(0)


def prueba(ruta):
    p = Profundidad()
    cap = cv2.VideoCapture(ruta, cv2.CAP_FFMPEG)
    td, ti, n = 0.0, 0.0, 0
    while n < 150:
        a = time.perf_counter()
        ok, img = cap.read()
        if not ok:
            break
        img = preparar_cuadro(img)
        b = time.perf_counter()
        m = p.calcular(img)
        c = time.perf_counter()
        if n >= 10:
            td += b - a
            ti += c - b
        n += 1
    k = max(1, n - 10)
    print(f"gpu={p.gpu} cuadro={img.shape if ok else '-'} mapa={m.shape} "
          f"decodificar={td / k * 1000:.1f} ms profundidad={ti / k * 1000:.1f} ms")


if __name__ == "__main__":
    if sys.argv[1] == "--prueba":
        prueba(sys.argv[2])
    else:
        principal(int(sys.argv[1]))
