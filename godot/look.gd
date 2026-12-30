extends Control
## "Mi look": pestana que aparece en pausa para ajustar el render en vivo y guardarlo.
## Idea y proyecto de Rpower.

signal abriendo
signal cerrado

const Estilo := preload("res://estilo.gd")
const ANCHO := 370.0
# clave, texto, ayuda. Todas van de 0 a 1 y en 0.5 dan el look original.
const PALANCAS := [
	["fuerza", "Movimiento", "Cuánto se mueve la cámara"],
	["foco", "Foco", "Qué capa queda fija en la pantalla"],
	["relieve", "Relieve", "Izquierda: separa más el fondo. Derecha: separa más lo cercano"],
	["suavidad", "Suavidad", "Peso de la cámara: más a la derecha, más lenta y pesada"],
	["acercamiento", "Acercamiento", "Empuje de cámara al asomarte"],
	["desenfoque", "Desenfoque", "Fondo borroso al asomarte"],
	["orillas", "Orillas", "Qué tanto se funden los contornos"],
	["relleno", "Relleno", "Qué tan difuso es lo que se inventa detrás (solo en video)"],
]

var ruta := "user://mi_look.cfg"
var v := {}
var abierto := false
var como_video := false
var _mat: ShaderMaterial
var _palancas := {}
var _panel: Control
var _pestana: Button
var _guardar: Button
var _vistas: Array[Button] = []
var _tw: Tween


func _init() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	for p in PALANCAS:
		v[p[0]] = 0.5


## Las dos primeras palancas mueven tambien las de Ajustes, para que no se contradigan.
func preparar(mat: ShaderMaterial, s_fuerza: HSlider, s_foco: HSlider) -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_mat = mat
	_crear()
	for par in [["fuerza", s_fuerza], ["foco", s_foco]]:
		var mia: HSlider = _palancas[par[0]]
		var otra: HSlider = par[1]
		mia.value_changed.connect(func(x): otra.value = x)
		otra.value_changed.connect(func(x): mia.value = x)
	var cfg := ConfigFile.new()
	if cfg.load(ruta) == OK:
		for k in v:
			var x = cfg.get_value("look", k, 0.5)
			if x is float or x is int:
				_palancas[k].value = clampf(x, 0.0, 1.0)
	_aplicar()
	_guardar.text = "Guardar"


func mostrar(si: bool, es_foto := false) -> void:
	# "Orillas", "Relleno" y la vista de video no aplican a las fotos
	_vistas[0].get_parent().visible = not es_foto
	for k in ["orillas", "relleno"]:
		_palancas[k].get_parent().visible = not es_foto
	visible = si or abierto
	_pestana.visible = not abierto


func abrir(si: bool) -> void:
	if si == abierto:
		return
	abierto = si
	if si:
		abriendo.emit()
		_panel.show()
	else:
		_ver_como_video(false)
		cerrado.emit()
	if _tw:
		_tw.kill()
	_tw = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tw.tween_method(_deslizar, _panel.offset_right, -20.0 if si else ANCHO + 20.0, 0.35)
	if not si:
		_tw.tween_callback(_panel.hide)


func _deslizar(x: float) -> void:
	_panel.offset_right = x
	_panel.offset_left = x - ANCHO


func _aplicar() -> void:
	_mat.set_shader_parameter("relieve", (v.relieve - 0.5) * 1.6)
	_mat.set_shader_parameter("orillas", v.orillas * 2.0)
	_mat.set_shader_parameter("relleno", v.relleno * 2.0)


func _cambiar(x: float, clave: String) -> void:
	v[clave] = x
	_aplicar()
	_guardar.text = "Guardar"


func _original() -> void:
	for k in _palancas:
		_palancas[k].value = 0.5


func guardar() -> void:
	var cfg := ConfigFile.new()
	for k in v:
		cfg.set_value("look", k, v[k])
	_guardar.text = "Guardado ✓" if cfg.save(ruta) == OK else "No se pudo guardar"


func _ver_como_video(si: bool) -> void:
	como_video = si
	_vistas[0].set_pressed_no_signal(not si)
	_vistas[1].set_pressed_no_signal(si)


func _boton(caja: Container, texto: String, accion: Callable) -> Button:
	var b := Button.new()
	b.text = texto
	b.focus_mode = FOCUS_NONE
	b.size_flags_horizontal = SIZE_EXPAND_FILL
	b.pressed.connect(accion)
	caja.add_child(b)
	return b


func _crear() -> void:
	_pestana = Button.new()
	_pestana.text = "‹  Mi look"
	_pestana.focus_mode = FOCUS_NONE
	_pestana.tooltip_text = "Ajusta el efecto a tu gusto"
	for e in [["normal", 0.5], ["hover", 0.7], ["pressed", 0.85]]:
		var c: StyleBoxFlat = Estilo.caja(Color(0.12, 0.13, 0.16, e[1]), 16, 16, 12)
		c.corner_radius_top_right = 0
		c.corner_radius_bottom_right = 0
		_pestana.add_theme_stylebox_override(e[0], c)
	add_child(_pestana)
	_pestana.set_anchors_and_offsets_preset(PRESET_CENTER_RIGHT)
	_pestana.grow_horizontal = GROW_DIRECTION_BEGIN
	_pestana.grow_vertical = GROW_DIRECTION_BOTH
	_pestana.pressed.connect(abrir.bind(true))

	var t := Estilo.tarjeta(26.0, 18)
	_panel = t[0]
	add_child(_panel)
	_panel.set_anchors_and_offsets_preset(PRESET_TOP_RIGHT)
	_panel.grow_horizontal = GROW_DIRECTION_BEGIN
	_panel.offset_top = 20
	_panel.offset_bottom = 20
	_deslizar(ANCHO + 20.0)
	_panel.hide()
	var col: VBoxContainer = t[1]
	col.add_theme_constant_override("separation", 4)

	var f := HBoxContainer.new()
	col.add_child(f)
	var titulo := Label.new()
	titulo.text = "Mi look"
	titulo.add_theme_font_size_override("font_size", 20)
	titulo.size_flags_horizontal = SIZE_EXPAND_FILL
	f.add_child(titulo)
	_boton(f, "Cerrar  ›", abrir.bind(false)).size_flags_horizontal = SIZE_SHRINK_END

	f = HBoxContainer.new()
	col.add_child(f)
	for i in 2:
		var b := _boton(f, ["Ver foto 3D", "Ver como video"][i], _ver_como_video.bind(i == 1))
		b.toggle_mode = true
		b.add_theme_font_size_override("font_size", 14)
		b.add_theme_stylebox_override("normal", Estilo.caja(Color(0, 0, 0, 0.3), 9, 6, 5))
		for e in ["pressed", "hover_pressed"]:
			b.add_theme_stylebox_override(e, Estilo.caja(Color(1, 1, 1, 0.32), 9, 6, 5))
		_vistas.append(b)
	_ver_como_video(false)

	for p in PALANCAS:
		f = HBoxContainer.new()
		f.custom_minimum_size.y = 36
		f.tooltip_text = p[2]
		col.add_child(f)
		var l := Label.new()
		l.text = p[1]
		l.custom_minimum_size.x = 118
		f.add_child(l)
		var s := HSlider.new()
		s.max_value = 1.0
		s.step = 0.01
		s.value = 0.5
		s.focus_mode = FOCUS_NONE
		s.tooltip_text = p[2]
		s.size_flags_horizontal = SIZE_EXPAND_FILL
		s.size_flags_vertical = SIZE_SHRINK_CENTER
		s.value_changed.connect(_cambiar.bind(p[0]))
		f.add_child(s)
		_palancas[p[0]] = s

	f = HBoxContainer.new()
	f.add_theme_constant_override("separation", 10)
	col.add_child(f)
	_boton(f, "Original", _original)
	_guardar = _boton(f, "Guardar", guardar)
	for e in [["normal", "0a84ff"], ["hover", "3b9cff"], ["pressed", "0066cc"]]:
		_guardar.add_theme_stylebox_override(e[0], Estilo.caja(Color(e[1]), 12, 12, 9))
