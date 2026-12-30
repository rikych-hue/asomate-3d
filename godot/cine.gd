extends Control
## Fotos en vivo con el metodo cinematografico: las prepara por adelantado otro proceso
## (motor/cine.py) y se quedan en la memoria de la grafica. Proyecto de Rpower.

const MAXIMO := 40        # fotos guardadas en la grafica (unos 25 MB cada una)
const AIRE := 0.04        # espacio libre sobre la cabeza

var app: Control
var falla := false
var _fotos := {}          # ruta -> datos listos; null si la foto no sirve
var _ruta := ""
var _cuadro := ""         # imagen temporal de un video en pausa
var _con: StreamPeerTCP
var _servidor: TCPServer
var _lista: Array[String] = []
var _hilo: Thread
var _candado := Mutex.new()
var _llegadas: Array = []
var _parar := false
var _opacidad := 0.0
var _mat: ShaderMaterial
var _lados: TextureRect


func _init(p: Control) -> void:
	app = p
	mouse_filter = MOUSE_FILTER_IGNORE


func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_lados = TextureRect.new()
	_lados.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	var m := ShaderMaterial.new()
	m.shader = preload("res://difuso.gdshader")
	_lados.material = m
	var f := ColorRect.new()
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://cine.gdshader")
	f.material = _mat
	for n in [_lados, f]:
		n.mouse_filter = MOUSE_FILTER_IGNORE
		add_child(n)
		n.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	hide()


func iniciar(lista: Array[String]) -> void:
	terminar()
	falla = false
	_lista = lista.duplicate()
	_servidor = TCPServer.new()
	_servidor.listen(0, "127.0.0.1")
	if OS.create_process(app.raiz + "/motor/venv/Scripts/python.exe",
			[app.raiz + "/motor/cine.py", str(_servidor.get_local_port())]) <= 0:
		falla = true


## Cierra el proceso. Lo ya preparado se conserva, salvo que se pida olvidar.
func terminar(olvidar := false) -> void:
	_parar = true
	if _con:
		_con.disconnect_from_host()
	if _hilo and _hilo.is_started():
		_hilo.wait_to_finish()
	_hilo = null
	_con = null
	_servidor = null
	_parar = false
	_candado.lock()
	_llegadas.clear()
	_candado.unlock()
	soltar()
	if olvidar:
		falla = false
		_fotos.clear()
		_ruta = ""
		_opacidad = 0.0


## Cuadro de un video en pausa: el programa se abre con la primera pausa y se queda listo.
func pausar(ruta: String) -> void:
	soltar()
	if falla:
		DirAccess.remove_absolute(ruta)
		return
	if _con == null and _servidor == null:
		iniciar([])
	_cuadro = ruta
	_ruta = ruta
	_opacidad = 0.0
	_pedir(ruta)


## El video siguio: ese cuadro ya no hace falta.
func soltar() -> void:
	if _cuadro == "":
		return
	DirAccess.remove_absolute(_cuadro)
	_fotos.erase(_cuadro)
	_cuadro = ""
	_ruta = ""
	_opacidad = 0.0
	hide()


func lista_para(ruta: String) -> bool:
	return falla or _fotos.has(ruta)


func _pedir(ruta: String, tiradas := []) -> void:
	if _con and _con.get_status() == StreamPeerTCP.STATUS_CONNECTED:
		_con.put_data((JSON.stringify({"ruta": ruta, "tira": tiradas}) + "\n").to_utf8_buffer())


## Foto que toca mostrar. Si aun no esta lista, aparece en cuanto llegue.
func mostrar(ruta: String) -> void:
	_ruta = ruta
	_opacidad = 0.0
	var tiradas := []
	if _fotos.size() > MAXIMO:  # olvida las mas lejanas a la actual
		var aqui := _lista.find(ruta)
		var n := _lista.size()
		var orden := _fotos.keys()
		orden.sort_custom(func(a, b): return posmod(_lista.find(a) - aqui, n) < posmod(_lista.find(b) - aqui, n))
		tiradas = orden.slice(MAXIMO)
		for r in tiradas:
			_fotos.erase(r)
	_pedir(ruta, tiradas)
	if _fotos.get(ruta):
		_poner(_fotos[ruta])
		_opacidad = 1.0


func _poner(d: Dictionary) -> void:
	for k in ["sujeto", "fondo", "telas", "aspecto"]:
		_mat.set_shader_parameter(k, d[k])
	_lados.texture = d.lados


# En otro hilo: recibir y subir a la grafica no debe trabar el movimiento.
func _recibir(con: StreamPeerTCP) -> void:
	while not _parar:
		var linea := PackedByteArray()
		while true:
			var r := con.get_data(1)
			if r[0] != OK:
				_candado.lock()
				_llegadas.append({"fin": true})
				_candado.unlock()
				return
			if r[1][0] == 10:
				break
			linea.append(r[1][0])
		var d: Dictionary = JSON.parse_string(linea.get_string_from_utf8())
		if d.has("w"):
			var r := con.get_data(int(d.w) * int(d.h) * 7 + int(d.dw) * int(d.dh) * 8)
			if r[0] != OK:
				continue
			armar(d, r[1])
		_candado.lock()
		_llegadas.append(d)
		_candado.unlock()


## Convierte lo que manda cine.py en texturas.
static func armar(d: Dictionary, b: PackedByteArray) -> void:
	var w := int(d.w)
	var h := int(d.h)
	var n := w * h * 4
	var fondo := Image.create_from_data(w, h, false, Image.FORMAT_RGB8, b.slice(n, w * h * 7))
	d.sujeto = ImageTexture.create_from_image(Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, b.slice(0, n)))
	d.fondo = ImageTexture.create_from_image(fondo)
	d.telas = ImageTexture.create_from_image(Image.create_from_data(int(d.dw), int(d.dh), false, Image.FORMAT_RGF, b.slice(w * h * 7)))
	d.aspecto = float(w) / h
	# Para fotos verticales: el fondo muy desenfocado a los lados, en vez de franjas negras.
	var alto := mini(h, w * 9 / 16)
	var lados := fondo.get_region(Rect2i(0, (h - alto) / 2, w, alto))
	lados.resize(32, 18, Image.INTERPOLATE_LANCZOS)
	d.lados = ImageTexture.create_from_image(lados)


## Encuadre vertical: que quepan las personas y, si no caben, nunca cortar la cabeza.
static func altura(d: Dictionary, medio: float, margen := 0.0) -> float:
	var y := 0.0
	if d.abajo + AIRE > 0.5 + medio:
		y = d.abajo + AIRE - 0.5 - medio
	y = minf(y, d.arriba - AIRE - 0.5 + medio)
	var tope := maxf(0.0, 0.5 - medio - margen)
	return clampf(y, -tope, tope)


func _process(delta: float) -> void:
	if _servidor and _servidor.is_connection_available():
		_con = _servidor.take_connection()
		_con.set_no_delay(true)
		_servidor.stop()
		_servidor = null
		_con.put_data((JSON.stringify({"fotos": _lista, "vivo": true, "listas": _fotos.keys()}) + "\n").to_utf8_buffer())
		_pedir(_ruta)
		_hilo = Thread.new()
		_hilo.start(_recibir.bind(_con))
	_candado.lock()
	var llegadas := _llegadas
	_llegadas = []
	_candado.unlock()
	for d in llegadas:
		if d.has("error") or (d.has("fin") and _con):
			push_warning("cine: %s" % d.get("error", "el proceso termino"))
			falla = true
		elif d.has("ruta"):
			if not app.fotos.has(d.ruta) and d.ruta != _cuadro:
				continue  # de una pausa que ya paso
			_fotos[d.ruta] = d if d.has("w") else null
			if d.ruta == _cuadro:
				app.cuadro_listo()
			if d.ruta == _ruta and d.has("w"):
				_poner(d)
	var de_video: bool = app.fotos.is_empty()
	var hay: bool = _fotos.get(_ruta) != null
	if de_video:
		hay = hay and app.pausado and not app.look.como_video
	if hay and (de_video or app.foto_visible):
		_opacidad = move_toward(_opacidad, 1.0, delta * 1.5)
	visible = hay and app.modo == 0 and _opacidad > 0.0
	modulate.a = 1.0
	_mat.set_shader_parameter("opacidad", smoothstep(0.0, 1.0, _opacidad))
	_lados.visible = _opacidad >= 1.0 and not de_video


## vista: posicion de la camara, de -1 a 1 en cada eje, ya con su freno.
func mover(vista: Vector2, lente: float) -> void:
	var d = _fotos.get(_ruta)
	if d == null:
		return
	var foco: float = app.foco
	var rel: float = (app.look.v.relieve - 0.5) * 1.6
	var capa_foco := foco * (1.0 + rel * (foco - 1.0))
	var amplitud: float = app.VISTA_MAX * app.fuerza * 2.0 * app.RANGO_FOTO
	var margen := amplitud * 0.85 * maxf(capa_foco, 1.0 - capa_foco)
	var aumento: float = 1.0 / (1.0 - 2.0 * margen) \
		* (1.0 + 0.024 * app.look.v.acercamiento * app.fuerza * 2.0 * smoothstep(0.0, 1.0, minf(vista.length(), 1.0)))
	var pantalla := size.x / size.y
	var llenar: bool = app.b_llenar.button_pressed
	var r: float = pantalla / d.aspecto
	var medio := 0.5 / aumento / (r if llenar and r > 1.0 and 1.0 / r > 0.65 else 1.0)
	_mat.set_shader_parameter("pantalla", pantalla)
	_mat.set_shader_parameter("llenar", llenar)
	_mat.set_shader_parameter("foco", foco)
	_mat.set_shader_parameter("relieve", rel)
	_mat.set_shader_parameter("lente", lente)
	_mat.set_shader_parameter("aumento", aumento)
	_mat.set_shader_parameter("vista", -vista * amplitud)
	# Arriba solo se reserva lo que pide la mirada: asi no se cortan cabezas.
	# En un video se respeta su encuadre, para que al pausar no brinque
	_mat.set_shader_parameter("encuadre", Vector2(0.0, 0.0 if app.fotos.is_empty() else altura(d, medio, margen * minf(1.0, absf(vista.y) / 0.85))))
