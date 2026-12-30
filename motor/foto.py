"""Foto 3D: con el video en pausa, rehace el cuadro con mucha mas calidad.
Proyecto creado por Rpower.

Corre en procesos aparte para no estorbar al video. Usa Depth Anything V2 Small a
mayor resolucion y LaMa (Suvorov et al.) para reconstruir el fondo. Ver CREDITOS.md.

Devuelve tres capas del tamano del cuadro:
  prof    profundidad fina con orillas limpias
  fondo_p profundidad de lo que hay detras de los objetos
  fondo_c color de lo que hay detras de los objetos (BGR)
"""
import os

import cv2
import numpy as np

LADO_FOTO = 1036   # multiplo de 14; en vivo se usa 392
ALCANCE = 160      # pixeles de fondo que se inventan detras de cada orilla
SALTO = 14         # diferencia de profundidad (0-255) que cuenta como orilla


def _caja(n):
    return cv2.getStructuringElement(cv2.MORPH_RECT, (n, n))


def rellenar(img, valido, recortar=True):
    """Llena lo no valido con lo valido mas cercano, de fino a grueso (piramide)."""
    img = img.astype(np.float32)
    if img.ndim == 2:
        img = img[:, :, None]
    m = valido.astype(np.float32)
    pasos = [(img * m[:, :, None], m)]
    while min(pasos[-1][1].shape) > 4 and pasos[-1][1].min() < 0.999:
        c, m = pasos[-1]
        t = ((m.shape[1] + 1) // 2, (m.shape[0] + 1) // 2)
        c2 = cv2.resize(c, t, interpolation=cv2.INTER_AREA).reshape(t[1], t[0], -1)
        m2 = cv2.resize(m, t, interpolation=cv2.INTER_AREA)
        # Normaliza: cada nivel queda lleno donde haya algun dato
        c2 = c2 / np.maximum(m2, 1e-6)[:, :, None]
        lleno = np.minimum(m2 * 4, 1.0)
        pasos.append((c2 * lleno[:, :, None], lleno))
    c, m = pasos[-1]
    sal = c / np.maximum(m, 1e-6)[:, :, None]
    for c, m in reversed(pasos[:-1]):
        sal = cv2.resize(sal, (m.shape[1], m.shape[0]), interpolation=cv2.INTER_LINEAR)
        sal = sal.reshape(m.shape[0], m.shape[1], -1)
        sal = c + sal * (1 - m[:, :, None])
    return np.clip(sal, 0, 255).astype(np.uint8).squeeze() if recortar else sal.squeeze()


def _detras(d):
    """Marca los objetos entrando desde cada orilla hasta salir de ellos.

    Se guia por saltos bruscos: un piso inclinado no cuenta como objeto. Devuelve
    (zona alcanzable al moverse, objeto completo)."""
    zona, objeto = np.zeros(d.shape, bool), np.zeros(d.shape, bool)
    for giro in range(4):  # el mismo barrido desde los cuatro lados
        g = np.ascontiguousarray(np.rot90(d, giro).T).astype(np.int16)  # filas = avance
        limite = 3 * ALCANCE if giro % 2 == 0 else ALCANCE
        z, o = np.zeros(g.shape, bool), np.zeros(g.shape, bool)
        medio = np.zeros(g.shape[1], np.int16)
        pasos = np.full(g.shape[1], limite + 1)
        for k in range(1, len(g)):
            entra = (g[k] - g[k - 1] > SALTO) & (pasos > limite)
            medio = np.where(entra, (g[k] + g[k - 1]) // 2, medio)
            pasos = np.where(entra, 0, pasos + 1)
            pasos[g[k] < medio] = limite + 1  # salio del objeto
            o[k] = pasos <= limite
            z[k] = pasos <= ALCANCE
        zona |= np.rot90(z.T, -giro)
        objeto |= np.rot90(o.T, -giro)
    return zona.astype(np.uint8), objeto.astype(np.uint8)


def alinear(fina, viva):
    """Pone la profundidad fina en la escala de la que ya se ve, para que nada salte."""
    chica = cv2.resize(fina, (viva.shape[1], viva.shape[0]), interpolation=cv2.INTER_AREA)
    a, b = np.polyfit(chica.ravel()[::7], viva.astype(np.float32).ravel()[::7], 1)
    if a <= 0:  # no se parecen: usar el rango propio
        lo, hi = np.percentile(fina, (1, 99))
        a, b = 255 / max(hi - lo, 1e-3), -lo * 255 / max(hi - lo, 1e-3)
    return np.clip(fina * a + b, 0, 255)


def capas(bgr, fina):
    """fina: profundidad 0-255 en float, de cualquier tamano."""
    h, w = bgr.shape[:2]
    d = cv2.resize(fina, (w, h), interpolation=cv2.INTER_CUBIC).clip(0, 255).astype(np.uint8)
    # Orillas: cada pixel se va con lo cercano o con lo lejano, sin rampa intermedia. La
    # caja crece con la foto: si no cubre toda la rampa, queda una linea dentro del objeto.
    def impar(n):
        return 2 * round(n * max(1.0, max(h, w) / 1920) / 2) + 1
    k = impar(12)
    cerca, lejos = cv2.dilate(d, _caja(k)), cv2.erode(d, _caja(k))
    orilla = cv2.subtract(cerca, lejos) > SALTO
    medio = (cerca.astype(np.int16) + lejos) // 2
    nitida = np.where(orilla, np.where(d >= medio, cerca, lejos), d).astype(np.uint8)
    nitida = np.where(orilla, cv2.medianBlur(nitida, 9), nitida)
    # Un poco de mas: el contorno mezclado se queda con el objeto y no mancha el fondo.
    nitida = np.where(orilla, cv2.dilate(nitida, cv2.getStructuringElement(
        cv2.MORPH_ELLIPSE, (impar(4), impar(4)))), nitida)

    tapar, objeto = _detras(nitida)
    tapar = cv2.dilate(tapar, _caja(impar(16)))        # zona a inventar
    valido = 1 - cv2.dilate(objeto, _caja(impar(16)))  # de donde copiar
    if valido.mean() < 0.02:
        return nitida, nitida, bgr, 1 - valido
    t = tapar.astype(bool)
    fondo_c = np.where(t[:, :, None], rellenar(bgr, valido), bgr)
    fondo_p = np.where(t, np.minimum(rellenar(nitida, valido), nitida), nitida)
    return nitida, fondo_p.astype(np.uint8), fondo_c.astype(np.uint8), 1 - valido


class Lama:
    """Reconstruye lo tapado. En CPU: DirectML no admite este modelo."""
    LADO = 512

    def __init__(self, ruta):
        import onnxruntime as ort
        so = ort.SessionOptions()
        so.log_severity_level = 3
        so.intra_op_num_threads = max(2, (os.cpu_count() or 4) // 2)
        self.s = ort.InferenceSession(ruta, so, providers=["CPUExecutionProvider"])

    def __call__(self, bgr, mascara, entero=False):
        n, (h, w) = self.LADO, bgr.shape[:2]
        x = cv2.resize(bgr, (n, n), interpolation=cv2.INTER_AREA)[:, :, ::-1]
        x = np.ascontiguousarray(x.transpose(2, 0, 1)[None], np.float32) / 255
        m = cv2.resize(mascara.astype(np.float32), (n, n), interpolation=cv2.INTER_AREA)
        m = (m > 0.01).astype(np.float32)[None, None]
        y = self.s.run(None, {"image": x, "mask": m})[0][0].transpose(1, 2, 0)
        y = np.ascontiguousarray(y.clip(0, 255).astype(np.uint8)[:, :, ::-1])
        y = cv2.resize(y, (w, h), interpolation=cv2.INTER_CUBIC)
        # Iguala el tono con lo que rodea al hueco, para que no se note un halo.
        ajuste = rellenar(cv2.GaussianBlur(bgr.astype(np.float32) - y, (0, 0), 3),
                          1 - mascara, recortar=False)
        y = np.clip(y + ajuste, 0, 255).astype(np.uint8)
        return y if entero else np.where(mascara[:, :, None] > 0, y, bgr)


def _baja_prioridad():
    try:
        import ctypes
        k = ctypes.windll.kernel32
        k.GetCurrentProcess.restype = ctypes.c_void_p
        k.SetPriorityClass(ctypes.c_void_p(k.GetCurrentProcess()), 0x4000)
    except (AttributeError, OSError):
        pass


def _ultimo(con):
    """Espera un pedido; si hay varios en fila, solo importa el mas reciente."""
    m = con.recv()
    while con.poll():
        m = con.recv()
    return m


def servir_detalle(con):
    """Proceso: (id, cuadro, profundidad en vivo) -> (id, nitida, fondo_p, fondo_c, mascara)"""
    import motor
    _baja_prioridad()
    prof = motor.Profundidad()
    try:
        prof.inferir(np.zeros((1080, 1920, 3), np.uint8), LADO_FOTO)  # precarga
        con.send((0, None))
        while True:
            n, bgr, viva = _ultimo(con)
            con.send((n, *capas(bgr, alinear(prof.inferir(bgr, LADO_FOTO), viva))))
    except (EOFError, OSError):
        os._exit(0)  # el reproductor se cerro


def servir_fondo(con):
    """Proceso: (id, cuadro, mascara) -> (id, fondo reconstruido). Tarda en cargar."""
    import motor
    _baja_prioridad()
    try:
        lama = Lama(os.path.join(motor.AQUI, "modelos", "lama.onnx"))
        lama(np.zeros((1080, 1920, 3), np.uint8), np.ones((1080, 1920), np.uint8))
        con.send((0, None))  # listo: antes de esto, mandarle algo bloquearia
        while True:
            n, bgr, mascara = _ultimo(con)
            con.send((n, lama(bgr, mascara)))
    except (EOFError, OSError):
        os._exit(0)
    except Exception as e:
        motor.log("fondo reconstruido no disponible:", str(e)[:200])
        os._exit(1)
