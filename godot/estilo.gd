extends RefCounted
## Piezas de interfaz con aspecto de iOS. Proyecto creado por Rpower.

const AZUL := Color("0a84ff")
const VERDE := Color("30d158")
const GRIS := Color(0.92, 0.92, 0.96, 0.6)
const RELLENO := Color(0.47, 0.47, 0.5, 0.36)

# Iconos de la fuente de Windows
const PLAY := "\ue768"
const PAUSA := "\ue769"
const ATRAS := "\ueb9e"
const ADELANTE := "\ueb9d"
const CASA := "\ue80f"
const AJUSTES := "\ue713"
const COMPLETA := "\ue740"


static func fuente(peso: int) -> SystemFont:
	var f := SystemFont.new()
	f.font_names = ["SF Pro Display", "Segoe UI Variable Display", "Segoe UI", "sans-serif"]
	f.font_weight = peso
	return f


static func iconos() -> SystemFont:
	var f := SystemFont.new()
	f.font_names = ["Segoe Fluent Icons", "Segoe MDL2 Assets"]
	return f


static func caja(color: Color, radio: int, margen_x := 0, margen_y := 0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	s.set_corner_radius_all(radio)
	s.corner_detail = 12
	s.content_margin_left = margen_x
	s.content_margin_right = margen_x
	s.content_margin_top = margen_y
	s.content_margin_bottom = margen_y
	return s


# Dibuja una pastilla con un circulo blanco (interruptor) o solo el circulo (perilla).
static func _dibujo(w: int, h: int, fondo: Color, cx: float, r: float) -> ImageTexture:
	const E := 3  # se dibuja al triple para que se vea nitido al escalar
	var img := Image.create(w * E, h * E, true, Image.FORMAT_RGBA8)
	for y in h * E:
		for x in w * E:
			var p := Vector2((x + 0.5) / E, (y + 0.5) / E)
			var c := fondo
			var rr := h * 0.5
			var q := Vector2(clampf(p.x, rr, w - rr), rr)
			c.a *= clampf((rr - p.distance_to(q)) * E + 0.5, 0.0, 1.0)
			var dist := p.distance_to(Vector2(cx, h * 0.5))
			var sombra := clampf(1.0 - (dist - r) / 2.5, 0.0, 1.0) * 0.25
			c = c.blend(Color(0, 0, 0, sombra))
			c = c.blend(Color(1, 1, 1, clampf((r - dist) * E + 0.5, 0.0, 1.0)))
			img.set_pixel(x, y, c)
	img.generate_mipmaps()
	var t := ImageTexture.create_from_image(img)
	t.set_size_override(Vector2i(w, h))
	return t


static func tema() -> Theme:
	var t := Theme.new()
	t.default_font = fuente(450)
	t.default_font_size = 17
	var nada := StyleBoxEmpty.new()

	for tipo in ["Button", "CheckButton"]:
		t.set_color("font_color", tipo, Color.WHITE)
		t.set_color("font_hover_color", tipo, Color.WHITE)
		t.set_color("font_pressed_color", tipo, Color.WHITE)
		t.set_color("font_hover_pressed_color", tipo, Color.WHITE)
		t.set_stylebox("focus", tipo, nada)
	t.set_stylebox("normal", "Button", caja(RELLENO, 18, 18, 8))
	t.set_stylebox("hover", "Button", caja(RELLENO.lightened(0.25), 18, 18, 8))
	t.set_stylebox("pressed", "Button", caja(Color(1, 1, 1, 0.38), 18, 18, 8))

	for e in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		t.set_stylebox(e, "CheckButton", nada)
	var si := _dibujo(51, 31, VERDE, 35.5, 13.5)
	var no := _dibujo(51, 31, RELLENO, 15.5, 13.5)
	t.set_icon("checked", "CheckButton", si)
	t.set_icon("unchecked", "CheckButton", no)

	var perilla := _dibujo(26, 26, Color(0, 0, 0, 0), 13, 10.5)
	for n in ["grabber", "grabber_highlight", "grabber_disabled"]:
		t.set_icon(n, "HSlider", perilla)
	t.set_stylebox("slider", "HSlider", caja(RELLENO, 3, 0, 3))
	t.set_stylebox("grabber_area", "HSlider", caja(AZUL, 3, 0, 3))
	t.set_stylebox("grabber_area_highlight", "HSlider", caja(AZUL, 3, 0, 3))

	t.set_stylebox("normal", "LineEdit", caja(RELLENO, 14, 18, 10))
	t.set_stylebox("focus", "LineEdit", caja(Color(1, 1, 1, 0.06), 14, 18, 10))
	t.set_color("font_placeholder_color", "LineEdit", Color(0.92, 0.92, 0.96, 0.4))
	t.set_color("caret_color", "LineEdit", AZUL)
	t.set_stylebox("background", "ProgressBar", caja(RELLENO, 3))
	t.set_stylebox("fill", "ProgressBar", caja(AZUL, 3))
	return t


## Tarjeta de vidrio. Devuelve [tarjeta, contenedor donde poner cosas].
static func tarjeta(radio: float, margen: int) -> Array:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	var v := ColorRect.new()
	var m := ShaderMaterial.new()
	m.shader = preload("res://vidrio.gdshader")
	m.set_shader_parameter("radio", radio)
	v.material = m
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.resized.connect(func(): m.set_shader_parameter("medida", v.size))
	p.add_child(v)
	var mc := MarginContainer.new()
	for lado in ["left", "right", "top", "bottom"]:
		mc.add_theme_constant_override("margin_" + lado, margen)
	p.add_child(mc)
	var col := VBoxContainer.new()
	mc.add_child(col)
	return [p, col]


## Boton redondo con icono.
static func redondo(icono: String, lado: int, ayuda: String, accion: Callable) -> Button:
	var b := Button.new()
	b.text = icono
	b.tooltip_text = ayuda
	b.custom_minimum_size = Vector2(lado, lado)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", iconos())
	b.add_theme_font_size_override("font_size", int(lado * 0.42))
	for par in [["normal", RELLENO], ["hover", RELLENO.lightened(0.25)], ["pressed", Color(1, 1, 1, 0.38)]]:
		b.add_theme_stylebox_override(par[0], caja(par[1], lado / 2))
	b.pressed.connect(accion)
	return b


## Linea fina entre renglones de una lista.
static func linea() -> ColorRect:
	var l := ColorRect.new()
	l.color = Color(1, 1, 1, 0.12)
	l.custom_minimum_size.y = 1
	return l
