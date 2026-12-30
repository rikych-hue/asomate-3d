extends Button
## Zona punteada para arrastrar y soltar. Proyecto creado por Rpower.

const Estilo := preload("res://estilo.gd")


func _init() -> void:
	custom_minimum_size.y = 150
	focus_mode = Control.FOCUS_NONE
	for e in ["normal", "hover", "pressed"]:
		add_theme_stylebox_override(e, StyleBoxEmpty.new())
	for par in [["Arrastra y suelta aquí", 18, 88, Color.WHITE],
			["un video, fotos o una carpeta completa", 15, 114, Estilo.GRIS]]:
		var l := Label.new()
		l.text = par[0]
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		l.add_theme_font_override("font", Estilo.fuente(400))
		l.add_theme_font_size_override("font_size", par[1])
		l.add_theme_color_override("font_color", par[3])
		add_child(l)
		l.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
		l.offset_top = par[2]
	mouse_entered.connect(queue_redraw)
	mouse_exited.connect(queue_redraw)


func _draw() -> void:
	var activa := is_hovered()
	var color := Estilo.AZUL.lightened(0.25) if activa else Color(1, 1, 1, 0.45)
	var fondo := Estilo.caja(Color(0.04, 0.52, 1.0, 0.16) if activa else Color(1, 1, 1, 0.05), 20)
	draw_style_box(fondo, Rect2(Vector2.ZERO, size))
	_punteado(color)

	# Icono: flecha que entra a una bandeja
	var c := Vector2(size.x * 0.5, 52)
	var g := 3.5
	draw_line(c + Vector2(0, -26), c + Vector2(0, 8), color, g, true)
	draw_polyline([c + Vector2(-11, -3), c + Vector2(0, 9), c + Vector2(11, -3)], color, g, true)
	draw_polyline([c + Vector2(-25, 6), c + Vector2(-25, 20), c + Vector2(-20, 25), c + Vector2(20, 25),
		c + Vector2(25, 20), c + Vector2(25, 6)], color, g, true)



# Contorno redondeado a rayas, con rayas de largo parejo tambien en las curvas.
func _punteado(color: Color) -> void:
	var r := 20.0
	var m := 1.5
	var puntos := PackedVector2Array()
	for e in [[Vector2(size.x - r, r), -PI / 2], [Vector2(size.x - r, size.y - r), 0.0],
			[Vector2(r, size.y - r), PI / 2], [Vector2(r, r), PI]]:
		for k in 13:
			puntos.append(e[0] + Vector2.from_angle(e[1] + PI / 2 * k / 12.0) * (r - m))
	puntos.append(puntos[0])
	var total := 0.0
	for i in puntos.size() - 1:
		total += puntos[i].distance_to(puntos[i + 1])
	var paso := total / roundf(total / 17.0)
	var hecho := 0.0
	for i in puntos.size() - 1:
		var a := puntos[i]
		var largo := a.distance_to(puntos[i + 1])
		var dir := a.direction_to(puntos[i + 1])
		var x := 0.0
		while x < largo:
			var fase := fmod(hecho + x, paso)
			var raya := paso * 0.58
			var tramo := minf((raya if fase < raya else paso) - fase, largo - x) + 0.001
			if fase < raya:
				draw_line(a + dir * x, a + dir * (x + tramo), color, 2.5, true)
			x += tramo
		hecho += largo
