extends Control
## Indicador de carga con petalos, como el de iOS. Proyecto creado por Rpower.

const PETALOS := 8


func _init(lado := 40.0) -> void:
	custom_minimum_size = Vector2(lado, lado)
	size_flags_horizontal = SIZE_SHRINK_CENTER
	mouse_filter = MOUSE_FILTER_IGNORE


func _process(_delta: float) -> void:
	if is_visible_in_tree():
		queue_redraw()


func _draw() -> void:
	var r := minf(size.x, size.y) * 0.5
	var turno := int(Time.get_ticks_msec() / 110.0) % PETALOS
	for i in PETALOS:
		var dir := Vector2.from_angle(TAU * i / PETALOS - PI / 2)
		var a := 1.0 - 0.8 * float(posmod(turno - i, PETALOS)) / PETALOS
		var c := Color(1, 1, 1, a)
		var g := r * 0.2
		var p := size * 0.5
		draw_line(p + dir * r * 0.48, p + dir * r * 0.9, c, g, true)
		draw_circle(p + dir * r * 0.48, g * 0.5, c, true, -1, true)
		draw_circle(p + dir * r * 0.9, g * 0.5, c, true, -1, true)
