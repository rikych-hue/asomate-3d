extends Control
## Reproductor 2D a 3D: interfaz, joystick/mouse y recepcion de cuadros.
## Proyecto creado por Rpower.
## Hecho con Godot Engine (Juan Linietsky, Ariel Manzur y colaboradores). Ver CREDITOS.md.

const Estilo := preload("res://estilo.gd")
const Rueda := preload("res://rueda.gd")
const Look := preload("res://look.gd")
const Exportar := preload("res://exportar.gd")
const Cine := preload("res://cine.gd")
const MODOS := ["3D", "2D", "Profundidad"]
const RANGO_FOTO := 1.6   # en pausa la vista puede moverse mas sin deformarse
const VISTA_MAX := 0.036  # camara suave pero perceptible: recorrido maximo, en anchos de imagen

var servidor := TCPServer.new()
var datos: StreamPeerTCP
var ordenes: StreamPeerTCP
var pid := -1
var hilo := Thread.new()
var candado := Mutex.new()
var cola: Array = []       # mensajes para el hilo principal
var recibidos: Array[PackedByteArray] = []   # cuadros por mostrar, uno por refresco
var salir := false
var meta_carga := 0.05
var raiz := ""

var mat: ShaderMaterial
var tex := {}
var modo := 0
var fuerza := 0.5
var vista_vel := Vector2.ZERO   # inercia de la camara
var foco := 0.5
var pausado := false
var duracion := 0.0
var posicion := 0.0
var terminado := false
var motor_listo := false
var pendiente := ""
var vista := Vector2.ZERO
var usa_mando := false
var t_quieto := 0.0
var cuadros := 0
var t_captura := 3.0  # solo para pruebas

# Pantalla de inicio y descarga por enlace
var inicio: Control
var campo: LineEdit
var b_ver: Button
var c_camara: CheckButton
var estado: Label
var progreso: ProgressBar
var cargador: Control            # precarga al abrir el programa
var tarjeta_inicio: Control
var p_carga: ProgressBar
var l_carga: Label
var rueda_estado: Control        # junto al estado, en la tarjeta
var rueda_video: Control         # sobre el video, al abrir otro
var completa_al_empezar := false
var desc_servidor := TCPServer.new()
var desc: StreamPeerTCP
var desc_texto := ""
var desc_activa := false

# Pase de diapositivas
const SEGUNDOS_FOTO := 10.0
const EXT_FOTO := ["jpg", "jpeg", "png", "webp", "bmp", "tif", "tiff"]
const EXT_VIDEO := ["mp4", "mkv", "mov", "avi", "webm", "m4v", "ts", "mts", "wmv"]
var fotos: Array[String] = []   # vacia = se esta viendo un video
var foto_n := 0
var pase_activo := true
var pase_pendiente: Array[String] = []
var t_foto := 0.0
var foto_visible := false        # la foto pedida ya esta en pantalla
var telon: ColorRect            # fundido a negro entre fotos
var cambio: Tween

# Foto 3D (pausa)
var foto_lista := false
var foto_etapa := 0
var mejora := 0.0
var l_foto: Label

# Seguimiento de cabeza
const ALCANCE_CM := Vector2(12.0, 9.0)  # mover la cabeza esto lleva la vista al extremo
var cam_servidor := TCPServer.new()
var cam: StreamPeerTCP
var cam_texto := ""
var cam_activa := false
var cam_cm := Vector2.ZERO
var cam_centro := Vector2.ZERO
var cam_muestras := 0      # lecturas usadas para fijar el centro
var cam_sin_cara := 99.0   # segundos desde la ultima deteccion
var b_cam: CheckButton
var b_llenar: CheckButton

var barra: Control
var aviso: Label
var b_pausa: Button
var s_tiempo: HSlider
var l_tiempo: Label
var segmentos: Array[Button] = []
var ajustes: Control
var l_resta: Label
var s_fuerza: HSlider
var s_foco: HSlider
var dialogo: FileDialog
var arrastrando := false
var lienzo: ColorRect
var cine: Cine                    # fotos con contorno suave, en vivo
var exportador: Exportar          # fotos a video MP4
var b_video: Button
var menu_fotos: Control           # que hacer con las fotos: ver, ajustar o crear video
var menu_abierto := false
var b_ver_pase: Button
var look: Look                    # pestana "Mi look", en pausa


func _ready() -> void:
	_crear_interfaz()
	get_window().files_dropped.connect(_soltar)
	get_tree().auto_accept_quit = false
	_lanzar_motor()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--modo="):
			_poner_modo(int(a.trim_prefix("--modo=")))
		elif a == "--camara":
			b_cam.button_pressed = true
		elif a == "--prueba-camara":
			_probar_camara()
		elif a == "--prueba-mouse":
			_probar_mouse()
		elif a.begins_with("--t="):
			t_captura = float(a.trim_prefix("--t="))
		elif a.begins_with("--captura="):
			_capturar(a.trim_prefix("--captura="))
		elif a.begins_with("--fotos="):  # solo para pruebas
			_tomar_fotos(a.trim_prefix("--fotos="))
		elif a.begins_with("http"):
			campo.text = a
			_ver_en_3d()
		elif not a.begins_with("--"):
			if DirAccess.dir_exists_absolute(a) or a.get_extension().to_lower() in EXT_FOTO:
				_soltar([a])
			else:
				abrir(a)


func _fin_de_carga() -> void:
	p_carga.value = 1.0
	# Compila los shaders de los menus detras de la pantalla de inicio, no a media pelicula.
	ajustes.show()
	barra.modulate.a = 1.0
	barra.show()
	var tw := create_tween()
	tw.tween_property(cargador, "modulate:a", 0.0, 0.3)
	tw.tween_callback(func():
		cargador.hide()
		ajustes.hide()
		tarjeta_inicio.modulate.a = 0.0
		tarjeta_inicio.show()
		campo.grab_focus())
	tw.tween_property(tarjeta_inicio, "modulate:a", 1.0, 0.35)


func _lanzar_motor() -> void:
	raiz = ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	if not OS.has_feature("editor") and not FileAccess.file_exists(raiz + "/motor/motor.py"):
		raiz = OS.get_executable_path().get_base_dir()
	servidor.listen(0, "127.0.0.1")
	pid = OS.create_process(raiz + "/motor/venv/Scripts/python.exe",
		[raiz + "/motor/motor.py", str(servidor.get_local_port())])
	_avisar("" if pid > 0 else "No se encontró el motor en " + raiz + "/motor")


# ------------------------------------------------------------------ recepcion
func _leer() -> void:
	while not salir:
		var cab := datos.get_data(5)
		if cab[0] != OK:
			break
		var tipo: int = cab[1][0]
		var largo: int = cab[1].decode_u32(1)
		var cuerpo := PackedByteArray()
		if largo > 0:
			var r := datos.get_data(largo)
			if r[0] != OK:
				break
			cuerpo = r[1]
		candado.lock()
		if tipo == 2:
			recibidos.append(cuerpo)
			if recibidos.size() > 3:  # nunca acumular retraso
				recibidos.pop_front()
		else:
			cola.append([tipo, cuerpo])
		candado.unlock()
	candado.lock()
	cola.append([-1, PackedByteArray()])
	candado.unlock()


func _poner_textura(nombre: String, bytes: PackedByteArray, w: int, h: int, formato := Image.FORMAT_L8) -> void:
	var img := Image.create_from_data(w, h, false, formato, bytes)
	var t: ImageTexture = tex.get(nombre)
	if t and t.get_width() == w and t.get_height() == h:
		t.update(img)
	else:
		t = ImageTexture.create_from_image(img)
		tex[nombre] = t
		mat.set_shader_parameter(nombre, t)


# Llega con el video en pausa, en dos etapas: detalle fino y luego fondo reconstruido.
func _mostrar_foto(b: PackedByteArray) -> void:
	if not pausado or not is_equal_approx(b.decode_double(0), posicion):
		return
	var w := b.decode_u16(8)
	var h := b.decode_u16(10)
	foto_etapa = b.decode_u16(12)
	var n := w * h
	_poner_textura("foto_d", b.slice(16, 16 + n), w, h)
	_poner_textura("foto_fd", b.slice(16 + n, 16 + 2 * n), w, h)
	_poner_textura("foto_fc", b.slice(16 + 2 * n, 16 + 5 * n), w, h, Image.FORMAT_RGB8)
	foto_lista = true
	if not fotos.is_empty():
		return
	if not cine.falla:  # falta el acabado final, que avisa en cuadro_listo
		return
	l_foto.text = "Foto 3D: reconstruyendo el fondo…" if foto_etapa == 1 else "Foto 3D lista"
	if foto_etapa == 2:
		create_tween().tween_property(l_foto, "modulate:a", 0.0, 0.6).set_delay(1.2)


# El cuadro en pausa ya tiene el acabado cinematografico.
func cuadro_listo() -> void:
	l_foto.text = "Foto 3D lista"
	l_foto.modulate.a = 1.0
	create_tween().tween_property(l_foto, "modulate:a", 0.0, 0.6).set_delay(1.2)


func _mostrar(b: PackedByteArray) -> void:
	cine.soltar()
	foto_lista = false
	foto_etapa = 0
	mejora = 0.0
	posicion = b.decode_double(0)
	var w := b.decode_u16(8)
	var h := b.decode_u16(10)
	var dw := b.decode_u16(12)
	var dh := b.decode_u16(14)
	var i := 16
	var c := w * h / 4
	_poner_textura("tex_y", b.slice(i, i + w * h), w, h)
	i += w * h
	_poner_textura("tex_u", b.slice(i, i + c), w / 2, h / 2)
	_poner_textura("tex_v", b.slice(i + c, i + 2 * c), w / 2, h / 2)
	i += 2 * c
	_poner_textura("tex_d", b.slice(i, i + dw * dh), dw, dh)
	mat.set_shader_parameter("aspecto_video", float(w) / h)
	mat.set_shader_parameter("hay_video", true)
	if not fotos.is_empty():
		foto_visible = true
		if cambio:
			cambio.kill()
		cambio = create_tween()
		cambio.tween_property(telon, "color:a", 0.0, 0.5).set_delay(0.25)
	terminado = false
	cuadros += 1
	if cuadros == 1 and inicio.visible:
		_empezar()
	if aviso.visible and cuadros > 1:
		aviso.hide()


func _mensaje(tipo: int, cuerpo: PackedByteArray) -> void:
	match tipo:
		1:
			var m: Dictionary = JSON.parse_string(cuerpo.get_string_from_utf8())
			if m.has("pausa"):
				if pausado and fotos.is_empty() and is_equal_approx(m.pts, posicion):
					cine.pausar(m.pausa)
				else:
					DirAccess.remove_absolute(m.pausa)
			elif m.has("carga"):
				meta_carga = m.carga
			elif m.has("listo"):
				motor_listo = true
				_fin_de_carga()
				_avisar("" if inicio.visible else "Pulsa Inicio para elegir un video")
				if not pase_pendiente.is_empty():
					_iniciar_pase(pase_pendiente)
				elif pendiente:
					abrir(pendiente)
			else:
				duracion = m.duracion
				s_tiempo.max_value = maxf(duracion, 0.1)
				get_window().title = String(m.ruta).get_file() + " — Asómate 3D"
		3:
			terminado = true
			_poner_pausa(true)
		5:
			_mostrar_foto(cuerpo)
		4:
			if fotos.size() > 1:  # foto dañada: quitarla y seguir
				fotos.remove_at(foto_n)
				foto_n = foto_n % fotos.size()
				s_tiempo.max_value = maxf(fotos.size() - 1, 0.1)
				pedir_foto()
			else:
				_avisar(cuerpo.get_string_from_utf8())
		-1:
			if not salir:
				motor_listo = false
				_avisar("El motor se detuvo. Reinicia el reproductor.")


# -------------------------------------------------------------------- ordenes
func _ordenar(m: Dictionary) -> void:
	if ordenes:
		ordenes.put_data((JSON.stringify(m) + "\n").to_utf8_buffer())


func abrir(ruta: String) -> void:
	if not motor_listo:
		pendiente = ruta
		return
	pendiente = ""
	fotos = []
	cine.terminar(true)
	telon.color.a = 0.0
	cuadros = 0
	_avisar("Cargando…")
	_poner_pausa(false)
	_ordenar({"c": "abrir", "ruta": ruta.replace("\\", "/")})


# Lo que se arrastra a la ventana: video, foto, varias fotos o carpetas.
func _soltar(rutas: PackedStringArray) -> void:
	if exportador.trabajando:
		return
	var lista: Array[String] = []
	var videos: Array[String] = []
	for r in rutas:
		var candidatos := [r]
		if DirAccess.dir_exists_absolute(r):
			candidatos = Array(DirAccess.get_files_at(r)).map(func(n): return r.path_join(n))
			candidatos.sort_custom(func(x, y): return x.naturalnocasecmp_to(y) < 0)
		for c in candidatos:
			var ext: String = c.get_extension().to_lower()
			if ext in EXT_FOTO:
				lista.append(c)
			elif ext in EXT_VIDEO:
				videos.append(c)
	if not lista.is_empty():
		_iniciar_pase(lista)
	elif not videos.is_empty():
		_abrir_archivo(videos[0])
	else:
		_avisar("No encontré fotos ni videos ahí")


func _iniciar_pase(lista: Array[String]) -> void:
	if not motor_listo:
		pase_pendiente = lista
		return
	_cancelar_descarga()
	completa_al_empezar = inicio.visible
	cine.terminar(true)
	fotos = lista
	cine.iniciar(fotos)
	foto_n = 0
	poner_pase(false)   # no arranca solo: primero se elige que hacer
	menu_abierto = true
	b_ver_pase.text = "Ver pase de diapositivas" if fotos.size() > 1 else "Ver la foto en 3D"
	s_tiempo.max_value = maxf(fotos.size() - 1, 0.1)
	cuadros = 0
	_avisar("Preparando las fotos…")
	pedir_foto()


func pedir_foto() -> void:
	t_foto = 0.0
	foto_visible = false
	pausado = true
	cine.mostrar(fotos[foto_n])
	get_window().title = fotos[foto_n].get_file() + " — Asómate 3D"
	_ordenar({"c": "imagen", "ruta": fotos[foto_n].replace("\\", "/")})


func _ir_a_foto(n: int) -> void:
	foto_n = posmod(n, fotos.size())
	foto_visible = false
	if cambio:
		cambio.kill()
	cambio = create_tween()
	cambio.tween_property(telon, "color:a", 1.0, 0.35)
	cambio.tween_callback(pedir_foto)


func _avanzar_pase(delta: float) -> void:
	if fotos.is_empty() or inicio.visible or not foto_visible:
		return
	t_foto += delta
	var sigue: String = fotos[(foto_n + 1) % fotos.size()]
	if pase_activo and t_foto > SEGUNDOS_FOTO and cine.lista_para(sigue):
		_ir_a_foto(foto_n + 1)


func _abrir_archivo(ruta: String) -> void:
	if ruta.get_extension().to_lower() in EXT_FOTO:
		_soltar([ruta])
		return
	_cancelar_descarga()
	completa_al_empezar = inicio.visible
	abrir(ruta)


# Primer cuadro listo: quita la pantalla de inicio.
func _empezar() -> void:
	inicio.hide()
	aviso.hide()
	progreso.hide()
	campo.release_focus()
	t_quieto = 0.0
	if completa_al_empezar:
		get_window().mode = Window.MODE_FULLSCREEN
	if c_camara.button_pressed and not b_cam.button_pressed:
		b_cam.button_pressed = true


func _ir_a_inicio() -> void:
	_poner_pausa(true)
	if b_cam.button_pressed:
		b_cam.button_pressed = false
	get_window().mode = Window.MODE_WINDOWED
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	aviso.hide()
	estado.text = ""
	inicio.show()
	campo.select_all()
	campo.grab_focus()


# ---------------------------------------------------------- descarga por enlace
func _ver_en_3d() -> void:
	if desc_activa:
		_cancelar_descarga()
		estado.text = "Descarga cancelada"
		return
	var enlace := campo.text.strip_edges()
	if not (enlace.begins_with("http://") or enlace.begins_with("https://")):
		estado.text = "Pega un enlace que empiece con https://"
		return
	estado.text = "Buscando el video…"
	progreso.value = 0
	progreso.show()
	b_ver.text = "Cancelar"
	desc_activa = true
	desc_texto = ""
	desc_servidor.listen(0, "127.0.0.1")
	var p := OS.create_process(raiz + "/motor/venv/Scripts/python.exe",
		[raiz + "/motor/descargar.py", str(desc_servidor.get_local_port()), enlace,
		raiz + "/videos/descargas"])
	if p <= 0:
		_cancelar_descarga()
		estado.text = "No se pudo iniciar la descarga"


func _cancelar_descarga() -> void:
	desc_activa = false
	if desc:
		desc.disconnect_from_host()  # el descargador se detiene al cortarse
		desc = null
	desc_servidor.stop()
	b_ver.text = "Ver en 3D"
	progreso.hide()


func _leer_descarga() -> void:
	if not desc_activa:
		return
	if desc == null:
		if desc_servidor.is_connection_available():
			desc = desc_servidor.take_connection()
			desc_servidor.stop()
		return
	desc.poll()
	var n := desc.get_available_bytes() if desc.get_status() == StreamPeerTCP.STATUS_CONNECTED else 0
	if n > 0:
		desc_texto += desc.get_utf8_string(n)
	elif desc.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		_cancelar_descarga()
		estado.text = "La descarga se detuvo"
		return
	while desc_activa and desc_texto.contains("\n"):
		var i := desc_texto.find("\n")
		var m = JSON.parse_string(desc_texto.substr(0, i))
		desc_texto = desc_texto.substr(i + 1)
		if not m is Dictionary:
			continue
		if m.has("error"):
			_cancelar_descarga()
			estado.text = "No se pudo abrir: " + str(m.error)
		elif m.has("listo"):
			_cancelar_descarga()
			completa_al_empezar = true
			abrir(m.listo)
			_avisar("Preparando el 3D…")
		else:
			progreso.value = m.p
			estado.text = "%s %d %%" % [m.estado, int(m.p * 100)] if m.p > 0 else str(m.estado)


func buscar(t: float) -> void:
	if not fotos.is_empty():  # en el pase, "buscar" cambia de foto
		if roundi(t) != foto_n:
			_ir_a_foto(roundi(t))
		return
	terminado = false
	posicion = clampf(t, 0.0, maxf(0.0, duracion - 0.5))
	_ordenar({"c": "buscar", "t": posicion})


func _saltar(sentido: int) -> void:
	if fotos.is_empty():
		buscar(posicion + 10.0 * sentido)
	else:
		_ir_a_foto(foto_n + sentido)


func _alternar_pausa() -> void:
	_poner_pausa(pase_activo if not fotos.is_empty() else not pausado)


func poner_pase(si: bool) -> void:
	pase_activo = si
	if si:
		menu_abierto = false
	t_foto = 0.0
	b_pausa.text = Estilo.PAUSA if si else Estilo.PLAY


func _poner_pausa(p: bool) -> void:
	if not fotos.is_empty():
		poner_pase(not p)
		return
	if not p and terminado:
		buscar(0.0)
	pausado = p
	if not p:
		cine.soltar()
	l_foto.text = "Preparando el 3D de esta imagen…" if p and cuadros > 0 else ""
	l_foto.modulate.a = 1.0
	b_pausa.text = Estilo.PLAY if p else Estilo.PAUSA
	_ordenar({"c": "pausa", "v": p})


func _poner_modo(m: int) -> void:
	modo = posmod(m, MODOS.size())
	for i in segmentos.size():
		segmentos[i].set_pressed_no_signal(i == modo)
	mat.set_shader_parameter("modo", modo)


func _pantalla_completa() -> void:
	var v := get_window()
	v.mode = Window.MODE_WINDOWED if v.mode == Window.MODE_FULLSCREEN else Window.MODE_FULLSCREEN


# ------------------------------------------------------------------ cada cuadro
func _process(delta: float) -> void:
	if servidor.is_listening() and servidor.is_connection_available():
		# El motor abre dos conexiones: primero datos, luego ordenes.
		if datos == null:
			datos = servidor.take_connection()
			hilo.start(_leer)
		else:
			ordenes = servidor.take_connection()
			ordenes.set_no_delay(true)
			servidor.stop()

	candado.lock()
	var c: PackedByteArray = recibidos.pop_front() if not recibidos.is_empty() else PackedByteArray()
	var msgs := cola
	cola = []
	candado.unlock()
	if c.size() > 16:
		_mostrar(c)
	for m in msgs:
		_mensaje(m[0], m[1])

	_leer_descarga()
	_leer_camara(delta)
	_mover_vista(delta)

	mat.set_shader_parameter("pantalla", size)
	mat.set_shader_parameter("foco", foco)
	mejora = move_toward(mejora, 1.0 if foto_lista and pausado and not look.como_video else 0.0, delta * 2.5)
	mat.set_shader_parameter("mejora", mejora)
	# Recorte que esconde los bordes, mas un acercamiento leve al asomarse.
	mat.set_shader_parameter("acercar", (0.015 + fuerza * 0.035) * (1.0 + absf(foco - 0.5)) * lerpf(1.0, RANGO_FOTO, mejora)
			+ 0.024 * look.v.acercamiento * fuerza * 2.0 * smoothstep(0.0, 1.0, minf(vista.length(), 1.0)))
	if not arrastrando:
		s_tiempo.set_value_no_signal(posicion if fotos.is_empty() else float(foto_n))
	if fotos.is_empty():
		l_tiempo.text = _hms(s_tiempo.value)
		l_resta.text = "-" + _hms(maxf(0.0, duracion - s_tiempo.value))
	else:
		l_tiempo.text = "Foto %d" % (foto_n + 1)
		l_resta.text = "de %d" % fotos.size()
	_avanzar_pase(delta)
	if not motor_listo:
		# Se acerca a la meta y sigue avanzando despacio, para no parecer detenida
		p_carga.value = lerpf(p_carga.value, meta_carga, 1.0 - exp(-delta * 1.5))
		meta_carga = minf(meta_carga + delta * 0.02, 0.97)
		l_carga.text = "Preparando la IA de profundidad…" if p_carga.value < 0.5 else "Preparando la foto 3D…"
	rueda_estado.visible = desc_activa or (cuadros == 0 and motor_listo and estado.text.ends_with("…"))
	rueda_video.visible = aviso.visible and aviso.text.ends_with("…")

	t_quieto += delta
	b_video.visible = not fotos.is_empty()
	var ver := t_quieto < 2.5 or cuadros == 0
	ver = ver or inicio.visible
	if not ver:
		ajustes.hide()
	barra.modulate.a = move_toward(barra.modulate.a, 1.0 if ver and not inicio.visible else 0.0, delta * 5.0)
	barra.visible = barra.modulate.a > 0.01
	look.mostrar(cuadros > 0 and not exportador.visible and not inicio.visible and (pausado or not fotos.is_empty()), not fotos.is_empty())
	menu_fotos.visible = menu_abierto and not fotos.is_empty() and foto_visible and not (
		look.abierto or exportador.visible or ajustes.visible or inicio.visible)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if ver or look.abierto or exportador.visible or menu_fotos.visible else Input.MOUSE_MODE_HIDDEN


func _mover_vista(delta: float) -> void:
	var palanca := Vector2.ZERO
	var mandos := Input.get_connected_joypads()
	if not mandos.is_empty():
		var j: int = mandos[0]
		palanca = Vector2(Input.get_joy_axis(j, JOY_AXIS_LEFT_X), Input.get_joy_axis(j, JOY_AXIS_LEFT_Y))
		if palanca.length() < 0.15:
			palanca = Vector2.ZERO
		else:
			usa_mando = true
		var d := Input.get_joy_axis(j, JOY_AXIS_RIGHT_Y)
		if absf(d) > 0.2:
			s_fuerza.value -= d * delta * 0.6
		var f := Input.get_joy_axis(j, JOY_AXIS_RIGHT_X)
		if absf(f) > 0.2:
			s_foco.value += f * delta * 0.6
	var meta := palanca
	if not usa_mando:
		meta = (get_local_mouse_position() / size * 2.0 - Vector2.ONE).clampf(-1.0, 1.0)
	var rapidez := 10.0
	if cam_activa and palanca == Vector2.ZERO:
		if cam_muestras >= 15 and cam_sin_cara < 0.6:
			meta = ((cam_cm - cam_centro) / ALCANCE_CM).clampf(-1.0, 1.0)
			rapidez = 20.0  # ya viene filtrado
		else:
			meta = Vector2.ZERO  # sin cara: regresa suave al centro
			rapidez = 3.0
	# Pase de fotos sin nadie moviendo nada: vaiven suave para que luzca el relieve.
	var con_cara := cam_activa and cam_sin_cara < 0.6
	if not fotos.is_empty() and not con_cara and palanca == Vector2.ZERO and t_quieto > 2.5:
		var g := Time.get_ticks_msec() / 1000.0
		meta = Vector2(sin(g * 0.8) * 0.7, cos(g * 0.55) * 0.35)
		rapidez = 2.0
	# Con "Mi look" abierto el mouse esta en las palancas: vaiven para ver el efecto.
	if look.abierto and not con_cara and palanca == Vector2.ZERO:
		var g := Time.get_ticks_msec() / 1000.0
		meta = Vector2(sin(g * 1.1), cos(g * 0.7) * 0.4)
		rapidez = 6.0
	# Camara con peso, como en After Effects: arranca y frena suave, sin rebotar.
	var w := minf(rapidez, 11.0) * pow(3.0, 1.0 - 2.0 * look.v.suavidad)
	var dt := minf(delta, 0.05)
	var dif := vista - meta
	var tmp := (vista_vel + dif * w) * dt
	var e := exp(-w * dt)
	vista_vel = (vista_vel - tmp * w) * e
	vista = meta + (dif + tmp) * e
	# Lo cercano se mueve al contrario de la camara, en horizontal y vertical.
	# Freno suave hacia los extremos y fondo desenfocado: disimulan lo que no se conoce.
	var lejania := minf(vista.length(), 1.0)
	var freno := 1.0 - lerpf(0.28, 0.15, mejora if fotos.is_empty() else 1.0) * lejania * lejania
	mat.set_shader_parameter("lente", smoothstep(0.35, 1.0, lejania) * minf(fuerza * 2.0, 1.0) * look.v.desenfoque * 2.0)
	mat.set_shader_parameter("vista", -vista * freno * VISTA_MAX * fuerza * 2.0 * lerpf(1.0, RANGO_FOTO, mejora))
	cine.mover(vista * freno, smoothstep(0.35, 1.0, lejania) * maxf(0.0, look.v.desenfoque - 0.5) * 2.0)
	if not fotos.is_empty():
		if not cine.falla:  # mientras se prepara, la foto se ve plana y limpia
			mat.set_shader_parameter("vista", Vector2.ZERO)
		l_foto.text = "" if cine.lista_para(fotos[foto_n]) else "Preparando el 3D de esta foto…"
		l_foto.modulate.a = 1.0


# ---------------------------------------------------------- seguimiento de cabeza
func _activar_camara(si: bool) -> void:
	cam_activa = si
	centrar_cabeza()
	cam_sin_cara = 99.0
	cam_texto = ""
	if cam:
		cam.disconnect_from_host()  # el rastreador se cierra y libera la camara
		cam = null
	cam_servidor.stop()
	b_cam.text = "Cámara"
	if not si:
		return
	b_cam.text = "Cámara: iniciando…"
	cam_servidor.listen(0, "127.0.0.1")
	var p := OS.create_process(raiz + "/motor/venv/Scripts/python.exe",
		[raiz + "/motor/cabeza.py", str(cam_servidor.get_local_port())])
	if p <= 0:
		_fallo_camara("no se pudo iniciar")


func _fallo_camara(motivo: String) -> void:
	b_cam.button_pressed = false
	b_cam.text = "Cámara: " + motivo
	t_quieto = 0.0


func centrar_cabeza() -> void:
	cam_muestras = 0


func _leer_camara(delta: float) -> void:
	if not cam_activa:
		return
	cam_sin_cara += delta
	if cam == null:
		if cam_servidor.is_connection_available():
			cam = cam_servidor.take_connection()
			cam_servidor.stop()
		return
	cam.poll()
	var n := cam.get_available_bytes() if cam.get_status() == StreamPeerTCP.STATUS_CONNECTED else 0
	if n > 0:
		cam_texto += cam.get_utf8_string(n)
	elif cam.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		_fallo_camara("se detuvo")
		return
	while cam_activa and cam_texto.contains("\n"):
		var i := cam_texto.find("\n")
		var m = JSON.parse_string(cam_texto.substr(0, i))
		cam_texto = cam_texto.substr(i + 1)
		if m is Dictionary:
			if m.has("error"):
				_fallo_camara(m.error)
			elif m.cara:
				cam_sin_cara = 0.0
				cam_cm = Vector2(m.x, m.y)
				if cam_muestras < 15:  # medio segundo para fijar tu posicion normal
					cam_centro = cam_cm if cam_muestras == 0 else cam_centro.lerp(cam_cm, 1.0 / (cam_muestras + 1))
					cam_muestras += 1
	if cam_activa and cam:
		b_cam.text = "Cámara: siguiéndote" if cam_sin_cara < 0.6 else "Cámara: no te veo"


# Solo para pruebas: imprime numeros del seguimiento, prueba centrar y apagar.
func _probar_camara() -> void:
	b_cam.button_pressed = true
	while cuadros < 30 or cam_muestras < 15:
		await get_tree().process_frame
	var n0 := cuadros
	for i in 8:
		await get_tree().create_timer(0.6).timeout
		print("cabeza cm %s  vista %s  %s" % [(cam_cm - cam_centro).snappedf(0.1), vista.snappedf(0.01), b_cam.text])
	print("cuadros por segundo: %.1f  pantalla: %d" % [(cuadros - n0) / 4.8, Engine.get_frames_per_second()])
	centrar_cabeza()
	await get_tree().create_timer(1.0).timeout
	print("tras centrar: ", (cam_cm - cam_centro).snappedf(0.1))
	b_cam.button_pressed = false
	await get_tree().create_timer(2.0).timeout
	print("apagada: ", b_cam.text, " ", cam == null)
	_cerrar()


func _input(e: InputEvent) -> void:
	if exportador.visible:
		return
	if inicio.visible:
		return  # aqui se escribe el enlace: sin atajos
	if e is InputEventMouseMotion and e.relative.length() > 1.0:
		t_quieto = 0.0
		usa_mando = false
	elif e is InputEventJoypadButton and e.pressed:
		t_quieto = 0.0
		match e.button_index:
			JOY_BUTTON_A: _alternar_pausa()
			JOY_BUTTON_Y: _poner_modo(modo + 1)
			JOY_BUTTON_X: _pantalla_completa()
			JOY_BUTTON_LEFT_SHOULDER: _saltar(-1)
			JOY_BUTTON_RIGHT_SHOULDER: _saltar(1)
	elif e is InputEventKey and e.pressed and not dialogo.visible:
		var usada := true
		match e.keycode:
			KEY_SPACE: _alternar_pausa()
			KEY_LEFT: _saltar(-1)
			KEY_RIGHT: _saltar(1)
			KEY_UP: s_fuerza.value += 0.05
			KEY_DOWN: s_fuerza.value -= 0.05
			KEY_M: _poner_modo(modo + 1)
			KEY_T: b_cam.button_pressed = not b_cam.button_pressed
			KEY_C: centrar_cabeza()
			KEY_R: b_llenar.button_pressed = not b_llenar.button_pressed
			KEY_F, KEY_F11: _pantalla_completa()
			KEY_ESCAPE: get_window().mode = Window.MODE_WINDOWED
			_: usada = false
		if usada:
			t_quieto = 0.0
			get_viewport().set_input_as_handled()


func _notification(que: int) -> void:
	if que == NOTIFICATION_WM_CLOSE_REQUEST:
		_cerrar()


func _cerrar() -> void:
	salir = true
	_cancelar_descarga()
	cine.terminar()
	if cam:
		cam.disconnect_from_host()
	if ordenes:
		ordenes.disconnect_from_host()  # el motor termina solo al cortarse
	elif pid > 0:
		OS.kill(pid)
	if hilo.is_started():
		hilo.wait_to_finish()
	get_tree().quit()


# ------------------------------------------------------------------- interfaz
func _hms(s: float) -> String:
	var t := int(s)
	return "%d:%02d:%02d" % [t / 3600, t / 60 % 60, t % 60]


func _avisar(t: String) -> void:
	if inicio.visible:
		estado.text = t
		return
	aviso.text = t
	aviso.show()


# Renglon de la lista de ajustes: nombre a la izquierda, control a la derecha.
func _deslizador(caja: Container, texto: String, valor: float, cambio: Callable) -> HSlider:
	var f := HBoxContainer.new()
	f.custom_minimum_size.y = 44
	caja.add_child(f)
	var l := Label.new()
	l.text = texto
	l.custom_minimum_size.x = 120
	f.add_child(l)
	var s := HSlider.new()
	s.max_value = 1.0
	s.step = 0.01
	s.value = valor
	s.size_flags_horizontal = SIZE_EXPAND_FILL
	s.size_flags_vertical = SIZE_SHRINK_CENTER
	s.focus_mode = FOCUS_NONE
	s.value_changed.connect(cambio)
	f.add_child(s)
	caja.add_child(Estilo.linea())
	return s


func _interruptor(caja: Container, texto: String, valor: bool) -> CheckButton:
	var b := CheckButton.new()
	b.text = texto
	b.custom_minimum_size.y = 48
	b.button_pressed = valor
	b.focus_mode = FOCUS_NONE
	caja.add_child(b)
	return b


func _boton(caja: Container, texto: String, accion: Callable) -> Button:
	var b := Button.new()
	b.text = texto
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(accion)
	caja.add_child(b)
	return b


func _crear_interfaz() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	theme = Estilo.tema()
	lienzo = ColorRect.new()
	lienzo.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	lienzo.mouse_filter = MOUSE_FILTER_IGNORE
	mat = ShaderMaterial.new()
	mat.shader = load("res://vista3d.gdshader")
	lienzo.material = mat
	add_child(lienzo)
	cine = Cine.new(self)
	add_child(cine)

	aviso = Label.new()
	aviso.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	aviso.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	aviso.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	aviso.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	aviso.add_theme_font_size_override("font_size", 26)
	add_child(aviso)
	rueda_video = Rueda.new(52.0)
	rueda_video.set_anchors_and_offsets_preset(PRESET_CENTER)
	rueda_video.offset_top -= 80
	rueda_video.offset_bottom -= 80
	add_child(rueda_video)

	telon = ColorRect.new()
	telon.color = Color(0, 0, 0, 0)
	telon.mouse_filter = MOUSE_FILTER_IGNORE
	telon.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(telon)
	_crear_aviso_foto()
	_crear_barra()
	look = Look.new()
	add_child(look)
	look.preparar(mat, s_fuerza, s_foco)
	look.abriendo.connect(func():
		ajustes.hide()
		if not fotos.is_empty():
			poner_pase(false))   # que no cambie la foto mientras se ajusta
	look.cerrado.connect(func(): menu_abierto = not fotos.is_empty())
	_crear_menu_fotos()
	exportador = Exportar.new(self)
	add_child(exportador)

	dialogo = FileDialog.new()
	dialogo.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialogo.access = FileDialog.ACCESS_FILESYSTEM
	dialogo.use_native_dialog = true
	dialogo.filters = ["*.mp4,*.mkv,*.mov,*.avi,*.webm,*.m4v,*.ts,*.mts,*.wmv,*.jpg,*.jpeg,*.png,*.webp,*.bmp,*.tif,*.tiff ; Videos y fotos"]
	dialogo.file_selected.connect(_abrir_archivo)
	dialogo.dir_selected.connect(func(d): _soltar([d]))
	add_child(dialogo)
	_crear_inicio()


func _crear_barra() -> void:
	barra = Control.new()
	barra.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	barra.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(barra)

	var t := Estilo.tarjeta(30.0, 18)
	var tarjeta: Control = t[0]
	tarjeta.custom_minimum_size.x = 720
	barra.add_child(tarjeta)
	tarjeta.set_anchors_and_offsets_preset(PRESET_CENTER_BOTTOM)
	tarjeta.grow_horizontal = GROW_DIRECTION_BOTH
	tarjeta.grow_vertical = GROW_DIRECTION_BEGIN
	tarjeta.offset_top = -24
	tarjeta.offset_bottom = -24
	var col: VBoxContainer = t[1]
	col.add_theme_constant_override("separation", 12)

	var linea := HBoxContainer.new()
	linea.add_theme_constant_override("separation", 12)
	col.add_child(linea)
	l_tiempo = Label.new()
	l_resta = Label.new()
	for l in [l_tiempo, l_resta]:
		l.custom_minimum_size.x = 62
		l.add_theme_font_size_override("font_size", 14)
		l.add_theme_color_override("font_color", Estilo.GRIS)
	l_resta.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	linea.add_child(l_tiempo)
	s_tiempo = HSlider.new()
	s_tiempo.step = 0.01
	s_tiempo.focus_mode = FOCUS_NONE
	s_tiempo.size_flags_horizontal = SIZE_EXPAND_FILL
	s_tiempo.size_flags_vertical = SIZE_SHRINK_CENTER
	s_tiempo.drag_started.connect(func(): arrastrando = true)
	s_tiempo.drag_ended.connect(func(_c):
		arrastrando = false
		buscar(s_tiempo.value))
	linea.add_child(s_tiempo)
	linea.add_child(l_resta)

	var fila := HBoxContainer.new()
	fila.add_theme_constant_override("separation", 14)
	col.add_child(fila)
	fila.add_child(Estilo.redondo(Estilo.CASA, 44, "Inicio", _ir_a_inicio))
	fila.add_child(Estilo.redondo(Estilo.COMPLETA, 44, "Pantalla completa (F)", _pantalla_completa))
	var hueco := Control.new()
	hueco.size_flags_horizontal = SIZE_EXPAND_FILL
	fila.add_child(hueco)
	fila.add_child(Estilo.redondo(Estilo.ATRAS, 44, "Atrás (←)", _saltar.bind(-1)))
	b_pausa = Estilo.redondo(Estilo.PLAY, 60, "Pausa: foto 3D (espacio)", _alternar_pausa)
	fila.add_child(b_pausa)
	fila.add_child(Estilo.redondo(Estilo.ADELANTE, 44, "Adelante (→)", _saltar.bind(1)))
	hueco = hueco.duplicate()
	fila.add_child(hueco)
	var sobra := Control.new()
	sobra.custom_minimum_size = Vector2(44, 44)
	fila.add_child(sobra)
	fila.add_child(Estilo.redondo(Estilo.AJUSTES, 44, "Ajustes", func():
		look.abrir(false)
		ajustes.visible = not ajustes.visible))
	for b in fila.get_children():
		b.size_flags_vertical = SIZE_SHRINK_CENTER

	b_video = _boton(col, "Crear video de las fotos", func():
		look.abrir(false)
		ajustes.hide()
		exportador.preguntar())
	b_video.hide()

	# Panel de ajustes, sobre la barra
	t = Estilo.tarjeta(26.0, 20)
	ajustes = t[0]
	ajustes.custom_minimum_size.x = 380
	ajustes.hide()
	barra.add_child(ajustes)
	ajustes.set_anchors_and_offsets_preset(PRESET_CENTER_BOTTOM)
	ajustes.grow_horizontal = GROW_DIRECTION_BEGIN
	ajustes.grow_vertical = GROW_DIRECTION_BEGIN
	ajustes.offset_left = 360
	ajustes.offset_right = 360
	ajustes.offset_top = -180
	ajustes.offset_bottom = -180
	col = t[1]
	col.add_theme_constant_override("separation", 2)

	var grupo := ButtonGroup.new()
	var marco := PanelContainer.new()
	marco.add_theme_stylebox_override("panel", Estilo.caja(Color(0, 0, 0, 0.35), 11, 3, 3))
	col.add_child(marco)
	var seg := HBoxContainer.new()
	seg.add_theme_constant_override("separation", 0)
	marco.add_child(seg)
	for i in MODOS.size():
		var b := _boton(seg, MODOS[i], _poner_modo.bind(i))
		b.toggle_mode = true
		b.button_group = grupo
		b.size_flags_horizontal = SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 15)
		b.add_theme_stylebox_override("normal", Estilo.caja(Color.TRANSPARENT, 9, 6, 5))
		b.add_theme_stylebox_override("hover", Estilo.caja(Color(1, 1, 1, 0.06), 9, 6, 5))
		for e in ["pressed", "hover_pressed"]:
			b.add_theme_stylebox_override(e, Estilo.caja(Color(1, 1, 1, 0.32), 9, 6, 5))
		segmentos.append(b)
	segmentos[0].button_pressed = true

	s_fuerza = _deslizador(col, "Profundidad", fuerza, func(v): fuerza = v)
	s_foco = _deslizador(col, "Foco", foco, func(v): foco = v)
	_deslizador(col, "Volumen", 1.0, func(v): _ordenar({"c": "volumen", "v": v}))
	b_llenar = _interruptor(col, "Llenar la pantalla", true)
	b_llenar.toggled.connect(func(v): mat.set_shader_parameter("llenar", v))
	col.add_child(Estilo.linea())
	b_cam = _interruptor(col, "Cámara", false)
	b_cam.clip_text = true
	b_cam.toggled.connect(_activar_camara)
	var centrar := _boton(col, "Centrar mi cabeza", centrar_cabeza)
	centrar.add_theme_color_override("font_color", Color("409cff"))


func _crear_menu_fotos() -> void:
	var t := Estilo.tarjeta(28.0, 22)
	menu_fotos = t[0]
	menu_fotos.custom_minimum_size.x = 340
	menu_fotos.hide()
	add_child(menu_fotos)
	menu_fotos.set_anchors_and_offsets_preset(PRESET_CENTER)
	menu_fotos.grow_horizontal = GROW_DIRECTION_BOTH
	menu_fotos.grow_vertical = GROW_DIRECTION_BOTH
	menu_fotos.offset_top = -70
	menu_fotos.offset_bottom = -70
	var col: VBoxContainer = t[1]
	col.add_theme_constant_override("separation", 10)
	_texto(col, "¿Qué hacemos con tus fotos?", 19)
	b_ver_pase = _boton(col, "", func():
		menu_abierto = false
		poner_pase(fotos.size() > 1))
	_boton(col, "Ajustar mi look", func(): look.abrir(true))
	_boton(col, "Crear video", func(): exportador.preguntar())
	for b in col.get_children().slice(1):
		b.custom_minimum_size.y = 46


func _crear_aviso_foto() -> void:
	l_foto = Label.new()
	l_foto.set_anchors_and_offsets_preset(PRESET_TOP_WIDE)
	l_foto.offset_top = 18
	l_foto.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l_foto.add_theme_font_size_override("font_size", 20)
	l_foto.add_theme_constant_override("outline_size", 8)
	l_foto.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	add_child(l_foto)


func _texto(caja: Container, t: String, tam: int, color := Color.WHITE) -> Label:
	var l := Label.new()
	l.text = t
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", tam)
	l.add_theme_color_override("font_color", color)
	caja.add_child(l)
	return l


func _crear_inicio() -> void:
	inicio = ColorRect.new()
	var m := ShaderMaterial.new()
	m.shader = preload("res://fondo.gdshader")
	inicio.material = m
	inicio.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(inicio)
	var centro := CenterContainer.new()
	centro.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	inicio.add_child(centro)
	var todo := VBoxContainer.new()
	todo.add_theme_constant_override("separation", 8)
	centro.add_child(todo)

	var titulo := _texto(todo, "Asómate 3D", 60)
	titulo.add_theme_font_override("font", Estilo.fuente(700))
	_texto(todo, "Convierte tu monitor o TV en 3D, sin lentes", 21, Color(1, 1, 1, 0.75))
	var aire := Control.new()
	aire.custom_minimum_size.y = 14
	todo.add_child(aire)

	cargador = VBoxContainer.new()
	cargador.custom_minimum_size = Vector2(320, 300)
	cargador.size_flags_horizontal = SIZE_SHRINK_CENTER
	cargador.alignment = BoxContainer.ALIGNMENT_CENTER
	cargador.add_theme_constant_override("separation", 18)
	todo.add_child(cargador)
	cargador.add_child(Rueda.new(52.0))
	l_carga = _texto(cargador, "", 16, Color(1, 1, 1, 0.75))
	p_carga = ProgressBar.new()
	p_carga.max_value = 1.0
	p_carga.step = 0.001
	p_carga.show_percentage = false
	p_carga.custom_minimum_size.y = 6
	cargador.add_child(p_carga)

	var t := Estilo.tarjeta(32.0, 26)
	t[0].custom_minimum_size.x = 620
	todo.add_child(t[0])
	tarjeta_inicio = t[0]
	tarjeta_inicio.hide()
	var v: VBoxContainer = t[1]
	v.add_theme_constant_override("separation", 12)

	var f := HBoxContainer.new()
	f.add_theme_constant_override("separation", 10)
	v.add_child(f)
	campo = LineEdit.new()
	campo.placeholder_text = "Pega el enlace del video"
	campo.size_flags_horizontal = SIZE_EXPAND_FILL
	campo.custom_minimum_size.y = 50
	campo.text_submitted.connect(func(_t):
		if not desc_activa:
			_ver_en_3d())
	f.add_child(campo)
	_boton(f, "Pegar", func(): campo.text = DisplayServer.clipboard_get().strip_edges())

	b_ver = _boton(v, "Ver en 3D", _ver_en_3d)
	b_ver.custom_minimum_size.y = 54
	b_ver.add_theme_font_override("font", Estilo.fuente(600))
	b_ver.add_theme_font_size_override("font_size", 20)
	b_ver.add_theme_stylebox_override("normal", Estilo.caja(Estilo.AZUL, 16))
	b_ver.add_theme_stylebox_override("hover", Estilo.caja(Estilo.AZUL.lightened(0.12), 16))
	b_ver.add_theme_stylebox_override("pressed", Estilo.caja(Estilo.AZUL.darkened(0.2), 16))

	progreso = ProgressBar.new()
	progreso.max_value = 1.0
	progreso.step = 0.001
	progreso.show_percentage = false
	progreso.custom_minimum_size.y = 6
	progreso.hide()
	v.add_child(progreso)
	rueda_estado = Rueda.new(22.0)
	rueda_estado.hide()
	v.add_child(rueda_estado)
	estado = _texto(v, "", 15, Estilo.GRIS)
	estado.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	estado.custom_minimum_size.y = 22

	var elegir := func(modo_dialogo):
		dialogo.file_mode = modo_dialogo
		dialogo.popup_centered_ratio(0.7)
	var zona := preload("res://zona.gd").new()
	zona.pressed.connect(elegir.bind(FileDialog.FILE_MODE_OPEN_FILE))
	v.add_child(zona)

	var fila_abrir := HBoxContainer.new()
	fila_abrir.add_theme_constant_override("separation", 10)
	v.add_child(fila_abrir)
	for par in [["Abrir video o foto", FileDialog.FILE_MODE_OPEN_FILE], ["Abrir carpeta de fotos", FileDialog.FILE_MODE_OPEN_DIR]]:
		var b := _boton(fila_abrir, par[0], elegir.bind(par[1]))
		b.size_flags_horizontal = SIZE_EXPAND_FILL
		b.custom_minimum_size.y = 44
	v.add_child(Estilo.linea())
	c_camara = _interruptor(v, "Seguir mi cabeza con la cámara", true)

	_texto(todo, "Creado por Rpower", 13, Color(1, 1, 1, 0.45))
	campo.grab_focus()


# Solo para pruebas: --captura=carpeta guarda una imagen por modo y sale.
func _capturar(carpeta: String) -> void:
	# Sin teclado, mouse ni joystick: un clic del usuario falsearia la medicion.
	set_process_input(false)
	get_viewport().gui_disable_input = true
	while cuadros < 60:
		await get_tree().process_frame
	var n0 := cuadros
	var t0 := Time.get_ticks_msec()
	await get_tree().create_timer(5.0).timeout
	print("cuadros por segundo: %.1f  fps pantalla: %d  pos: %.2f" % [
		(cuadros - n0) * 1000.0 / (Time.get_ticks_msec() - t0), Engine.get_frames_per_second(), posicion])
	buscar(t_captura)
	await get_tree().create_timer(1.0).timeout
	print("tras buscar(%.1f) y 1 s: %.2f" % [t_captura, posicion])
	_poner_pausa(true)
	await get_tree().create_timer(0.4).timeout
	var p := posicion
	await get_tree().create_timer(0.5).timeout
	print("pausa estable: ", is_equal_approx(p, posicion))
	set_process(false)
	barra.hide()
	for m in MODOS.size():
		_poner_modo(m)
		mat.set_shader_parameter("vista", Vector2.ZERO)
		await _foto(carpeta + "/modo%d.png" % m)
	_poner_modo(0)
	set_process(true)
	var espera := Time.get_ticks_msec()
	while foto_etapa < 2 and Time.get_ticks_msec() - espera < 25000:
		await get_tree().process_frame
	print("foto 3D: etapa %d, %d ms mas de espera" % [foto_etapa, Time.get_ticks_msec() - espera])
	await get_tree().create_timer(1.5).timeout
	print("fps en foto: %d" % Engine.get_frames_per_second())
	set_process(false)
	for x in [-1.0, 1.0]:
		for f in [0.0, 1.0]:  # extremo real de cada modo
			mat.set_shader_parameter("mejora", f)
			mat.set_shader_parameter("lente", 1.0)
			mat.set_shader_parameter("acercar", (0.0325 * (RANGO_FOTO if f > 0.5 else 1.0)) + 0.012)
			mat.set_shader_parameter("vista", Vector2(x, 0) * VISTA_MAX * (0.85 * RANGO_FOTO if f > 0.5 else 0.72))
			await _foto(carpeta + "/foto%d%+d.png" % [int(f), int(x)])
	for x in [-1.0, 1.0]:
		mat.set_shader_parameter("vista", Vector2(x * VISTA_MAX, 0))
		await _foto(carpeta + "/vista%+d.png" % int(x))
		mat.set_shader_parameter("vista", Vector2(0, x * VISTA_MAX))
		await _foto(carpeta + "/vertical%+d.png" % int(x))
	mat.set_shader_parameter("vista", Vector2.ZERO)
	barra.show()
	barra.modulate.a = 1.0
	ajustes.show()
	await _foto(carpeta + "/interfaz.png")
	_cerrar()


# Solo para pruebas: una captura cada segundo y medio, con el estado, y cierra.
func _tomar_fotos(carpeta: String) -> void:
	for k in 16:
		await get_tree().create_timer(1.5).timeout
		t_quieto = 0.0
		await _foto(carpeta + "/f%02d.png" % k)
		print("%02d inicio=%s completa=%s cuadros=%d pos=%.1f | %s | %s" % [k, inicio.visible,
			get_window().mode == Window.MODE_FULLSCREEN, cuadros, posicion, estado.text, b_cam.text])
	_cerrar()


func _foto(ruta: String) -> void:
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(ruta)


# Solo para pruebas: mueve el cursor y compara la vista con su posicion real.
func _probar_mouse() -> void:
	await get_tree().create_timer(1.0).timeout
	for x in [0.1, 0.5, 0.9, 0.5]:
		Input.warp_mouse(Vector2(size.x * x, size.y * 0.5))
		for n in 3:
			await get_tree().create_timer(0.25).timeout
			var real := clampf(get_local_mouse_position().x / size.x * 2.0 - 1.0, -1.0, 1.0)
			print("pedido %.2f  cursor real %.2f  vista %.2f  mando %s" % [x * 2.0 - 1.0, real, vista.x, usa_mando])
	_cerrar()
