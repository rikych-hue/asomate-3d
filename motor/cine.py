"""Foto cinematografica: separa a las personas del fondo con un contorno suave.
Proyecto creado por Rpower.

En vez de cortar la foto en muchas capas de profundidad, usa solo dos que se mueven como
telas continuas, sin rasgaduras: el sujeto (con transparencia en las orillas) y el fondo,
reconstruido completo. Usa BiRefNet (Zheng et al.) para el contorno, Depth Anything V2
para la profundidad y LaMa para el fondo. Ver CREDITOS.md.
"""
import hashlib
import os
import tempfile

import cv2
import numpy as np

import foto


class Contorno:
    """Transparencia del sujeto, 0 a 1. En CPU: en DirectML es mas lento."""
    LADO = 1024

    def __init__(self, ruta, hilos):
        import onnxruntime as ort
        so = ort.SessionOptions()
        so.log_severity_level = 3
        so.intra_op_num_threads = hilos
        self.s = ort.InferenceSession(ruta, so, providers=["CPUExecutionProvider"])
        self.entrada = self.s.get_inputs()[0].name

    def __call__(self, bgr, ruta=None):
        """Con ruta, recuerda el contorno en disco: es lo que mas tarda."""
        h, w = bgr.shape[:2]
        guardado = _recuerdo(ruta)
        a = cv2.imdecode(np.fromfile(guardado, np.uint8), 0) if guardado and os.path.exists(guardado) else None
        if a is None:
            a = (self._calcular(bgr) * 255 + 0.5).astype(np.uint8)
            if guardado:
                cv2.imencode(".png", a)[1].tofile(guardado)
        a = cv2.resize(a.astype(np.float32) / 255, (w, h), interpolation=cv2.INTER_CUBIC).clip(0, 1)
        return afinar_contorno(bgr, a)

    def _calcular(self, bgr):
        n = self.LADO
        x = cv2.resize(bgr, (n, n), interpolation=cv2.INTER_AREA)[:, :, ::-1].astype(np.float32) / 255
        x = (x - np.float32([0.485, 0.456, 0.406])) / np.float32([0.229, 0.224, 0.225])
        y = self.s.run(None, {self.entrada: x.transpose(2, 0, 1)[None]})[-1][0, 0]
        return 1 / (1 + np.exp(-np.clip(y, -30, 30)))


def _recuerdo(ruta):
    """Archivo donde se guarda el contorno de esa foto. Cambia si la foto cambia."""
    if not ruta:
        return None
    try:
        carpeta = os.path.join(os.environ.get("LOCALAPPDATA") or tempfile.gettempdir(), "Asomate3D", "contornos")
        os.makedirs(carpeta, exist_ok=True)
        e = os.stat(ruta)
        clave = f"{os.path.abspath(ruta)}|{e.st_size}|{e.st_mtime_ns}"
        return os.path.join(carpeta, hashlib.sha1(clave.encode()).hexdigest() + ".png")
    except OSError:
        return None


def afinar_contorno(bgr, a):
    """Filtro guiado (He et al.): ajusta la orilla a los detalles de la foto, como el pelo."""
    r = max(3, round(max(a.shape) / 1920 * 5))
    k = (2 * r + 1, 2 * r + 1)
    g = cv2.cvtColor(bgr, cv2.COLOR_BGR2GRAY).astype(np.float32) / 255
    m = lambda x: cv2.blur(x, k)
    mg, ma = m(g), m(a)
    p = (m(g * a) - mg * ma) / (m(g * g) - mg * mg + 1e-4)
    f = (m(p) * g + m(ma - p * mg)).clip(0, 1)
    # Solo en la orilla; dentro y fuera, el contorno original
    borde = cv2.blur(((a > 0.03) & (a < 0.97)).astype(np.float32), k).clip(0, 1)
    f = a * (1 - borde) + f * borde
    return ((f - 0.04) / 0.92).clip(0, 1)


def _suave(d, valido, sigma):
    """Extiende lo valido hacia afuera y lo suaviza: una superficie sin escalones."""
    e = 480 / max(d.shape)
    t = (round(d.shape[1] * e), round(d.shape[0] * e))
    v = cv2.resize(valido.astype(np.float32), t, interpolation=cv2.INTER_AREA)
    c = cv2.resize(d * valido, t, interpolation=cv2.INTER_AREA) / np.maximum(v, 1e-6)
    s = foto.rellenar(c, (v > 0.5).astype(np.uint8), recortar=False).astype(np.float32)
    return cv2.GaussianBlur(s, (0, 0), sigma)


def capas(bgr, fina, a, lama):
    """Devuelve (sujeto BGR, fondo BGR, profundidad del sujeto y del fondo 0-1 a 480 px)."""
    h, w = bgr.shape[:2]
    e = max(h, w) / 1920
    impar = lambda n: 2 * round(n * e / 2) + 1
    elipse = lambda n: cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (impar(n), impar(n)))
    d = cv2.resize(fina, (w, h), interpolation=cv2.INTER_LINEAR).astype(np.float32) / 255
    dentro = cv2.erode((a > 0.9).astype(np.uint8), elipse(8))
    tapado = cv2.dilate((a > 0.04).astype(np.uint8), elipse(26))
    if dentro.mean() < 0.004 or tapado.mean() > 0.97:  # sin un sujeto claro: una sola tela
        s = _suave(d, np.ones((h, w), np.uint8), 12)
        return None, bgr, s, s
    ds, df = _suave(d, dentro, 9), _suave(d, 1 - tapado, 20)
    # Color del sujeto en la orilla: el de adentro, para que no arrastre el fondo viejo
    seguro = (a > 0.96).astype(np.uint8)
    sujeto = np.where((a > 0.96)[:, :, None], bgr, foto.rellenar(bgr, seguro))
    # Fondo: lo reconstruido entra poco a poco en lo real
    nuevo = lama(bgr, tapado, entero=True)
    k = cv2.GaussianBlur(cv2.dilate(tapado, elipse(18)).astype(np.float32), (0, 0), 5 * e)
    k = np.maximum(k, tapado)[:, :, None]
    fondo = (nuevo * k + bgr * (1 - k)).astype(np.uint8)
    return sujeto.astype(np.uint8), fondo, ds, df


def zona(a):
    """Donde esta el sujeto, para no cortarle la cabeza: (arriba, abajo) de 0 a 1."""
    filas = np.flatnonzero((a > 0.5).mean(axis=1) > 0.012)
    return (filas[0] / len(a), filas[-1] / len(a)) if len(filas) else (0.5, 0.5)


# ------------------------------------------------------ servicio para el exportador
def principal(puerto):
    """Godot manda una linea JSON con las fotos; se le devuelven listas, en orden.

    Cada una: linea JSON (medidas y zona) y luego sujeto RGBA, fondo RGB y las dos
    profundidades en float32 intercaladas. Se adelanta trabajo: hasta 2 esperan en RAM."""
    import json
    import queue
    import socket
    import threading

    import motor

    s = socket.create_connection(("127.0.0.1", puerto))
    lector = s.makefile("r", encoding="utf-8")
    pedido = json.loads(lector.readline())
    fotos, vivo = pedido["fotos"], pedido.get("vivo", False)
    maximo = (1920, 1440) if vivo else (2560, 1920)  # al exportar, el zoom pide mas
    hechas, actual, aviso = set(pedido.get("listas", [])), [fotos[0] if fotos else None], threading.Condition()
    listas = queue.Queue(2)

    def escuchar():
        """En vivo: Godot avisa que foto se ve y cuales ya tiro de su memoria."""
        try:
            for linea in lector:
                m = json.loads(linea)
                with aviso:
                    actual[0] = m["ruta"]
                    hechas.difference_update(m["tira"])
                    aviso.notify()
        except OSError:
            pass
        os._exit(0)  # se cerro

    def orden():
        if not vivo:
            yield from fotos
            return
        while True:
            with aviso:
                if actual[0] in fotos:
                    i = fotos.index(actual[0])
                    faltan = (fotos[i:] + fotos[:i])[:38]
                else:
                    faltan = [actual[0]] if actual[0] else []  # cuadro de un video en pausa
                sigue = next((r for r in faltan if r not in hechas), None)
                if sigue is None:
                    aviso.wait()
                    continue
                hechas.add(sigue)
            yield sigue

    def preparar():
        try:
            modelos = os.path.join(motor.AQUI, "modelos")
            prof = motor.Profundidad()
            contorno = Contorno(os.path.join(modelos, "birefnet.onnx"), max(2, (os.cpu_count() or 4) // 2))
            lama = foto.Lama(os.path.join(modelos, "lama.onnx"))
        except Exception as e:
            listas.put(({"error": f"No se pudo cargar la IA: {e}"[:200]}, b""))
            return
        for ruta in orden():
            try:
                img = motor.leer_imagen(ruta)
                if img is None:
                    listas.put(({"fallo": True, "ruta": ruta}, b""))
                    continue
                bgr = motor.preparar_cuadro(img, maximo=maximo)
                a = contorno(bgr, ruta if ruta in fotos else None)
                fina = prof.inferir(bgr, foto.LADO_FOTO)
                lo, hi = np.percentile(fina, (1, 99))
                fina = np.clip((fina - lo) / max(hi - lo, 1e-3), 0, 1) * 255
                sujeto, fondo, ds, df = capas(bgr, fina.astype(np.float32), a, lama)
                if sujeto is None:
                    sujeto, a = bgr, np.zeros_like(a)
                rgba = np.dstack([sujeto[:, :, ::-1], (a * 255 + 0.5).astype(np.uint8)])
                arriba, abajo = zona(a)
                h, w = a.shape
                listas.put(({"ruta": ruta, "w": w, "h": h, "dw": ds.shape[1], "dh": ds.shape[0],
                             "arriba": float(arriba), "abajo": float(abajo)},
                            rgba.tobytes() + fondo[:, :, ::-1].tobytes()
                            + np.dstack([ds, df]).astype(np.float32).tobytes()))
            except Exception as e:
                motor.log("cine:", ruta, repr(e))
                listas.put(({"fallo": True, "ruta": ruta}, b""))
        listas.put(None)

    if vivo:
        foto._baja_prioridad()  # que no le quite fluidez a la pantalla
        threading.Thread(target=escuchar, daemon=True).start()
    threading.Thread(target=preparar, daemon=True).start()
    try:
        while (m := listas.get()) is not None:
            s.sendall((json.dumps(m[0]) + "\n").encode() + m[1])
        s.recv(1)  # espera a que Godot cierre
    except OSError:
        pass  # Godot cancelo o termino
    os._exit(0)


if __name__ == "__main__":
    import sys
    principal(int(sys.argv[1]))
