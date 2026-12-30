extends ColorRect
## Convierte las fotos en un video MP4 Full HD: 7 segundos por foto, con paneo de
## dimension de izquierda a derecha y un zoom suave. Usa el look guardado.
## Idea y proyecto de Rpower.

const Estilo := preload("res://estilo.gd")
const Cine := preload("res://cine.gd")
const MEDIDA := Vector2i(1920, 1080)
const FPS := 30
const SEGUNDOS := 7.0
const FUNDIDO := 0.5      # segundos de mezcla entre una foto y la siguiente
const PANEO := 0.008      # ademas del relieve, el encuadre tambien viaja un poco
const ZOOM := 0.07

var app: Control          # principal.gd
var trabajando := false
var _cancelado := false
var _habia_camara := false
var _cine: StreamPeerTCP     # prepara las fotos en otro proceso, por adelantado
var _resto := PackedByteArray()
var _datos := {}
var _con: StreamPeerTCP
var _error := ""
var _hechos: Array[String] = []

var _lienzo: SubViewport
var _difuso: TextureRect
var _foto: ColorRect
var _mezcla: TextureRect
var _titulo: Label
var _detalle: Label
var _previa: TextureRect
var _barra: ProgressBar
var _botones: HBoxContainer


func _init(p: Control) -> void:
	app = p
	color = Color("0b0d14")
	mouse_filter = MOUSE_FILTER_STOP
	hide()


func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_lienzo = SubViewport.new()
	_lienzo.size = MEDIDA
	_lienzo.disable_3d = true
	_lienzo.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_lienzo)
	_difuso = TextureRect.new()
	_foto = ColorRect.new()
	_foto.color = Color.BLACK
	_mezcla = TextureRect.new()
	for n in [_difuso, _foto, _mezcla]:
		_lienzo.add_child(n)
		n.position = Vector2.ZERO
		if n is TextureRect:
			n.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		n.size = MEDIDA

	var m := ShaderMaterial.new()
	m.shader = preload("res://cine.gdshader")
	_foto.material = m
	m = ShaderMaterial.new()
	m.shader = preload("res://difuso.gdshader")
	_difuso.material = m

	var centro := CenterContainer.new()
	centro.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(centro)
	var t := Estilo.tarjeta(28.0, 26)
	centro.add_child(t[0])
	var col: VBoxContainer = t[1]
	col.custom_minimum_size.x = 640
	col.add_theme_constant_override("separation", 14)
	_titulo = _texto(col, 24, Color.WHITE)
	_previa = TextureRect.new()
	_previa.texture = _lienzo.get_texture()
	_previa.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_previa.custom_minimum_size = Vector2(640, 360)
	col.add_child(_previa)
	_barra = ProgressBar.new()
	_barra.max_value = 1.0
	_barra.step = 0.0001
	_barra.show_percentage = false
	_barra.custom_minimum_size.y = 8
	col.add_child(_barra)
	_detalle = _texto(col, 16, Estilo.GRIS)
	_detalle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_botones = HBoxContainer.new()
	_botones.add_theme_constant_override("separation", 10)
	col.add_child(_botones)


func _texto(col: Container, tam: int, c: Color) -> Label:
	var l := Label.new()
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", tam)
	l.add_theme_color_override("font_color", c)
	col.add_child(l)
	return l


func _opciones(lista: Array) -> void:
	for b in _botones.get_children():
		b.queue_free()
	for o in lista:
		var b := Button.new()
		b.text = o[0]
		b.focus_mode = FOCUS_NONE
		b.size_flags_horizontal = SIZE_EXPAND_FILL
		b.pressed.connect(o[1])
		_botones.add_child(b)


func _duracion(s: float) -> String:
	return "%d:%02d" % [int(s) / 60, int(s) % 60]


func preguntar() -> void:
	var n: int = app.fotos.size()
	if n == 0 or trabajando:
		return
	app.poner_pase(false)
	_habia_camara = app.b_cam.button_pressed
	app.b_cam.button_pressed = false   # aqui no se necesita
	show()
	_previa.hide()
	_barra.hide()
	_titulo.text = "Crear video 3D"
	_detalle.text = "%d %s · 7 segundos por foto · MP4 Full HD para YouTube\nSe guarda en la misma carpeta de las fotos" % [
		n, "foto" if n == 1 else "fotos"]
	if n == 1:
		_opciones([["Crear video", crear.bind(false)], ["Cancelar", _cerrar]])
	else:
		_opciones([["Un video con todas (%s)" % _duracion(n * SEGUNDOS), crear.bind(false)],
			["Un video por foto", crear.bind(true)], ["Cancelar", _cerrar]])


func _cerrar() -> void:
	hide()
	app.b_cam.button_pressed = _habia_camara
	app.menu_abierto = true


func cancelar() -> void:
	_cancelado = true
	_titulo.text = "Cancelando…"


# Nunca pisa un archivo que ya exista.
func _nombre(base: String) -> String:
	var r := base + ".mp4"
	var n := 2
	while FileAccess.file_exists(r):
		r = "%s (%d).mp4" % [base, n]
		n += 1
	return r


func crear(separados: bool) -> void:
	trabajando = true
	_cancelado = false
	_error = ""
	_hechos.clear()
	var lista: Array[String] = app.fotos.duplicate()
	var saltadas := 0
	var carpeta: String = lista[0].replace("\\", "/").get_base_dir()
	_titulo.text = "Creando tu video 3D"
	_barra.value = 0
	_barra.show()
	_previa.show()
	_opciones([["Cancelar", cancelar]])
	app.lienzo.hide()    # toda la GPU para el video
	app.cine.terminar()
	app.cine.hide()
	app.cine.set_process(false)
	var sinc := DisplayServer.window_get_vsync_mode()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var t0 := Time.get_ticks_msec()
	_mezcla.texture = null

	await _abrir_cine(lista)
	for i in lista.size():
		if _error:
			break
		_avance(i, lista.size(), 0.0, t0, "cargando la IA y preparando la primera foto" if i == 0 else "preparando la foto 3D")
		if not await _esperar():
			if _cancelado or _error:
				break
			saltadas += 1
			continue
		if _con == null:
			var base := lista[i].replace("\\", "/").get_basename() + " 3D" if separados or lista.size() == 1 \
				else carpeta.path_join(carpeta.get_file().replace(":", "") + " 3D")
			if not await _abrir_archivo(_nombre(base)):
				break
		if not await _dibujar(i, lista.size(), t0):
			break
		if separados:
			_mezcla.texture = null
			if not await _terminar():
				break
	if _con and not _cancelado and not _error:
		_detalle.text = "Guardando el archivo…"
		await _terminar()
	if _con:
		_con.disconnect_from_host()  # el codificador borra lo que quedo a medias
		_con = null

	if _cine:
		_cine.disconnect_from_host()
		_cine = null
	_resto.clear()
	_lienzo.render_target_update_mode = SubViewport.UPDATE_DISABLED
	DisplayServer.window_set_vsync_mode(sinc)
	app.lienzo.show()
	app.cine.set_process(true)
	app.cine.iniciar(app.fotos)
	trabajando = false
	_previa.hide()
	_barra.hide()
	var abrir := ["Abrir carpeta", func(): OS.shell_show_in_file_manager(_hechos[-1])]
	if _error:
		_titulo.text = "No se pudo crear el video"
		_detalle.text = _error
	elif _hechos.is_empty():
		_titulo.text = "Video cancelado" if _cancelado else "Ninguna foto se pudo abrir"
		_detalle.text = "No se guardó nada"
	else:
		_titulo.text = "¡Listo! ✓" if not _cancelado else "Cancelado"
		_detalle.text = "%s\nTardó %s" % [_hechos[0] if _hechos.size() == 1 else "%d videos en %s" % [_hechos.size(), carpeta],
			_duracion((Time.get_ticks_msec() - t0) / 1000.0)]
	if saltadas:
		_detalle.text += "\n%d %s" % [saltadas, "foto no se pudo abrir y se saltó" if saltadas == 1 else "fotos no se pudieron abrir y se saltaron"]
	_opciones(([abrir] if not _hechos.is_empty() else []) + [["Cerrar", _cerrar]])
	get_window().request_attention()


func _avance(i: int, n: int, parte: float, t0: int, que: String) -> void:
	var p := (i + 0.35 + parte * 0.65 if parte > 0.0 else float(i)) / n
	_barra.value = p
	var texto := "Foto %d de %d · %d %% · %s" % [i + 1, n, int(p * 100), que]
	var pasado := (Time.get_ticks_msec() - t0) / 1000.0
	if p > 0.02 and pasado > 4.0:
		texto += " · faltan %s" % _duracion(pasado * (1.0 - p) / p)
	_detalle.text = texto


func _abrir_cine(lista: Array[String]) -> void:
	_resto.clear()
	_cine = await _lanzar("cine.py", [])
	if _cine:
		_cine.put_data((JSON.stringify({"fotos": lista}) + "\n").to_utf8_buffer())


# Abre un programa de Python y espera a que se conecte.
func _lanzar(programa: String, args: Array) -> StreamPeerTCP:
	var servidor := TCPServer.new()
	servidor.listen(0, "127.0.0.1")
	OS.create_process(app.raiz + "/motor/venv/Scripts/python.exe",
		[app.raiz + "/motor/" + programa, str(servidor.get_local_port())] + args)
	var t := Time.get_ticks_msec()
	while not servidor.is_connection_available():
		await get_tree().process_frame
		if Time.get_ticks_msec() - t > 30000:
			_error = "No se pudo iniciar " + programa
			return null
	var con := servidor.take_connection()
	con.set_no_delay(true)
	servidor.stop()
	return con


# Mientras espera no redibuja: toda la GPU queda para la IA.
func _esperar() -> bool:
	_lienzo.render_target_update_mode = SubViewport.UPDATE_DISABLED
	Engine.max_fps = 60
	var bien := await _cargar()
	Engine.max_fps = 0
	_lienzo.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	return bien


# Lee de la conexion hasta tener n bytes, o hasta el fin de linea si n es -1.
func _leer(n: int) -> PackedByteArray:
	var partes: Array[PackedByteArray] = [_resto]
	var tengo := _resto.size()
	_resto = PackedByteArray()
	while not _cancelado:
		if n < 0:
			var i := partes[0].find(10)
			if i >= 0:
				_resto = partes[0].slice(i + 1)
				return partes[0].slice(0, i)
		elif tengo >= n:
			var todo := PackedByteArray()
			for b in partes:
				todo.append_array(b)
			_resto = todo.slice(n)
			return todo.slice(0, n)
		_cine.poll()
		var hay := _cine.get_available_bytes()
		if hay > 0:
			var r := _cine.get_partial_data(hay)
			tengo += r[1].size()
			if n < 0:
				partes[0].append_array(r[1])
			else:
				partes.append(r[1])
		elif _cine.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_error = "La IA que prepara las fotos se detuvo"
			break
		else:
			await get_tree().process_frame
	return PackedByteArray()


func _cargar() -> bool:
	var linea := await _leer(-1)
	if linea.is_empty():
		return false
	var d: Dictionary = JSON.parse_string(linea.get_string_from_utf8())
	if d.has("error"):
		_error = d.error
	if d.has("error") or d.has("fallo"):
		return false
	var w := int(d.w)
	var h := int(d.h)
	var dw := int(d.dw)
	var dh := int(d.dh)
	var b := await _leer(w * h * 7 + dw * dh * 8)
	if b.is_empty():
		return false
	Cine.armar(d, b)
	for k in ["sujeto", "fondo", "telas", "aspecto"]:
		_foto.material.set_shader_parameter(k, d[k])
	_difuso.texture = d.lados
	_datos = d
	return true


func _abrir_archivo(ruta: String) -> bool:
	_con = await _lanzar("exportar.py", [ruta, str(MEDIDA.x), str(MEDIDA.y), str(FPS)])
	return _con != null


# Por trozos y sin bloquear: si el codificador va atrasado, se le espera.
func _enviar(cuadro: PackedByteArray) -> bool:
	const TROZO := 1 << 20
	_con.put_u8(1)
	var i := 0
	var t := Time.get_ticks_msec()
	while i < cuadro.size():
		_con.poll()
		if _con.get_status() != StreamPeerTCP.STATUS_CONNECTED or _cancelado:
			return false
		var r := _con.put_partial_data(cuadro.slice(i, i + TROZO))
		if r[0] != OK and r[0] != ERR_BUSY:
			push_warning("exportar: envio cortado, error %d" % r[0])
			return false
		if r[1] > 0:
			i += r[1]
			t = Time.get_ticks_msec()
		elif Time.get_ticks_msec() - t > 60000:
			return false
		else:
			await get_tree().process_frame
	return true


func _terminar() -> bool:
	_con.put_u8(0)
	await _respuesta(120000)
	_con = null
	return _error == ""


func _respuesta(espera: int) -> void:
	var texto := ""
	var t := Time.get_ticks_msec()
	while not texto.contains("\n"):
		_con.poll()
		var n := _con.get_available_bytes()  # aunque ya haya cerrado, puede quedar su mensaje
		if n <= 0 and _con.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			n = -1
		if n > 0:
			texto += _con.get_utf8_string(n)
		elif n < 0 or Time.get_ticks_msec() - t > espera:
			_error = "El codificador se detuvo"
			return
		else:
			await get_tree().process_frame
	var m = JSON.parse_string(texto.get_slice("\n", 0))
	if m is Dictionary and m.has("listo"):
		_hechos.append(m.listo)
	else:
		_error = m.error if m is Dictionary and m.has("error") else "El codificador fallo"


# Velocidad constante, con arranque y frenado suaves (12 % del tiempo cada uno).
static func _curva(t: float) -> float:
	const R := 0.12
	var v := 1.0 / (1.0 - R)
	if t < R:
		return v * t * t / (2.0 * R)
	if t > 1.0 - R:
		return 1.0 - v * (1.0 - t) * (1.0 - t) / (2.0 * R)
	return v * (t - R / 2.0)


func _dibujar(i: int, n: int, t0: int) -> bool:
	var m: ShaderMaterial = _foto.material
	var rel: float = (app.look.v.relieve - 0.5) * 1.6
	var foco: float = app.foco
	var capa_foco := foco * (1.0 + rel * (foco - 1.0))
	var amplitud: float = app.VISTA_MAX * app.fuerza * 2.0 * app.RANGO_FOTO * 0.85
	# Recorte justo para que en todo el recorrido nunca asome un borde de la foto.
	var margen := amplitud * maxf(capa_foco, 1.0 - capa_foco) + PANEO
	var base := 1.0 / (1.0 - 2.0 * margen)
	var zoom: float = ZOOM * 2.0 * app.look.v.acercamiento
	var pantalla := float(MEDIDA.x) / MEDIDA.y
	var llenar: bool = app.b_llenar.button_pressed
	var r: float = pantalla / float(m.get_shader_parameter("aspecto"))
	var recorta := llenar and r > 1.0 and 1.0 / r > 0.65
	m.set_shader_parameter("pantalla", pantalla)
	m.set_shader_parameter("llenar", llenar)
	m.set_shader_parameter("foco", foco)
	m.set_shader_parameter("relieve", rel)
	m.set_shader_parameter("lente", maxf(0.0, app.look.v.desenfoque - 0.5) * 2.0)
	var total := int(SEGUNDOS * FPS)
	for k in total:
		var e := _curva(k / float(total - 1))
		var x := e * 2.0 - 1.0   # la camara va de izquierda a derecha
		var aumento := base * (1.0 + zoom * e)
		var medio := 0.5 / aumento / (r if recorta else 1.0)   # media altura visible
		m.set_shader_parameter("vista", Vector2(-x * amplitud, 0.0))
		m.set_shader_parameter("encuadre", Vector2(x * PANEO, Cine.altura(_datos, medio)))
		m.set_shader_parameter("aumento", aumento)
		_mezcla.modulate.a = 1.0 - smoothstep(0.0, FUNDIDO, k / float(FPS)) if _mezcla.texture else 0.0
		await RenderingServer.frame_post_draw
		if _cancelado:
			return false
		var img := _lienzo.get_texture().get_image()
		if img.get_format() != Image.FORMAT_RGBA8:
			img.convert(Image.FORMAT_RGBA8)
		if not await _enviar(img.get_data()):
			if _cancelado:
				return false
			await _respuesta(3000)
			if _error == "":
				_error = "El codificador se detuvo"
			return false
		if k == total - 1:
			_mezcla.texture = ImageTexture.create_from_image(img)
		if k % 5 == 0:
			_avance(i, n, (k + 1.0) / total, t0, "creando el video")
	return true
