extends RefCounted


static func _box(col: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	return sb


# Solid backing for pop-ups that sit on top of the map.
static func popup_box() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.11, 0.12, 0.15, 0.97)
	sb.border_color = Color(0.45, 0.47, 0.55)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	return sb


# The stock buttons are hard to tell apart from labels on a dark panel.
static func make() -> Theme:
	var th := Theme.new()
	for type: String in ["Button", "OptionButton"]:
		th.set_stylebox("normal", type, _box(Color(0.25, 0.27, 0.33)))
		th.set_stylebox("hover", type, _box(Color(0.32, 0.35, 0.43)))
		th.set_stylebox("pressed", type, _box(Color(0.3, 0.42, 0.72)))
		th.set_stylebox("hover_pressed", type, _box(Color(0.36, 0.48, 0.78)))
		th.set_stylebox("disabled", type, _box(Color(0.17, 0.17, 0.2)))
		th.set_stylebox("focus", type, StyleBoxEmpty.new())
		th.set_color("font_disabled_color", type, Color(0.5, 0.5, 0.5))
	return th
