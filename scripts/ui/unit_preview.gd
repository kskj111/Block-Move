extends Control

const IconDraw = preload("res://scripts/icon_draw.gd")

var unit: Dictionary = {}


func _init() -> void:
	custom_minimum_size = Vector2(104, 88)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_unit(u: Dictionary) -> void:
	unit = u
	queue_redraw()


func _draw() -> void:
	if unit.is_empty():
		return
	# Scale so the block's widest dimension fits, since a square or a wedge is
	# drawn a little larger than the plain rectangle.
	var span := maxf(maxf(float(unit["w"]), float(unit["d"])), 0.001)
	var ppm := minf(72.0 / span, 26.0)
	draw_set_transform(size * 0.5, 0.0, Vector2.ONE)
	IconDraw.draw_icon(self, unit, float(unit["w"]) * ppm, float(unit["d"]) * ppm)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
