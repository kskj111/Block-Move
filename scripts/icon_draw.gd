extends RefCounted

const Defs = preload("res://scripts/defs.gd")


# Draws a unit block centred on the origin with its front towards -Y.
# The layout matches the 600x400 block artwork. A square is drawn as a square
# and a wedge as a triangle; every other block is the plain rectangle.
static func draw_icon(ci: CanvasItem, u: Dictionary, w: float, d: float, alpha: float = 1.0) -> void:
	match str(u.get("formation", "line")):
		"square":
			var s := maxf(w, d)
			draw_block(ci, u, s, s, alpha)
		"wedge":
			draw_wedge(ci, u, w, d, alpha)
		_:
			draw_block(ci, u, w, d, alpha)


static func draw_block(ci: CanvasItem, u: Dictionary, w: float, d: float, alpha: float = 1.0) -> void:
	var col: Color = Defs.TEAM_COLORS.get(u["team"], Color.GRAY)
	col.a = alpha
	var ink := Color(0, 0, 0, alpha)
	var sx := w / 600.0
	var sy := d / 400.0
	var lw := maxf(10.0 * minf(sx, sy), 0.5)
	var half := Vector2(w, d) * 0.5

	ci.draw_rect(Rect2(-half, half * 2.0), col)

	var segs: Array = []
	match u["branch"]:
		"infantry":
			segs.append([0, 0, 600, 400])
			segs.append([0, 400, 600, 0])
		"cavalry":
			segs.append([0, 400, 600, 0])
		_:
			segs.append([0, 95, 600, 95])
	if u["branch"] != "other":
		if u["heavy"]:
			segs.append([95, 0, 95, 400])
		if u["role"] == "missile":
			segs.append([195, 50, 270, 50])
			segs.append([335, 50, 410, 50])
			segs.append([303, 68, 303, 143])
		elif u["role"] == "wagon":
			segs.append([245, 45, 355, 45])
			segs.append([300, 15, 300, 105])
		else:
			segs.append([215, 15, 300, 85])
			segs.append([300, 85, 385, 15])

	for s: Array in segs:
		var a := Vector2((s[0] - 300.0) * sx, (s[1] - 200.0) * sy)
		var b := Vector2((s[2] - 300.0) * sx, (s[3] - 200.0) * sy)
		ci.draw_line(a, b, ink, lw, true)

	var inset := Vector2(lw, lw) * 0.5
	ci.draw_rect(Rect2(-half + inset, half * 2.0 - inset * 2.0), ink, false, lw)


# A wedge is drawn as a triangle: its point to the front, its base across the
# rear. It is made longer than the block's depth and its base pulled in a
# little, so it reads as a column of ranks driving forward. The type marks are
# set inside the triangle to keep the same at-a-glance language as the blocks.
static func draw_wedge(ci: CanvasItem, u: Dictionary, w: float, d: float, alpha: float = 1.0) -> void:
	var col: Color = Defs.TEAM_COLORS.get(u["team"], Color.GRAY)
	col.a = alpha
	var ink := Color(0, 0, 0, alpha)
	var s := maxf(w, d)
	var lw := maxf(10.0 * (s / 600.0), 0.5)
	var apex := Vector2(0.0, -s * 0.5)
	var bl := Vector2(-s * Defs.WEDGE_BACK * 0.5, s * 0.5)
	var br := Vector2(s * Defs.WEDGE_BACK * 0.5, s * 0.5)

	ci.draw_colored_polygon(PackedVector2Array([apex, bl, br]), col)
	ci.draw_polyline(PackedVector2Array([apex, bl, br, apex]), ink, lw, true)

	var segs: Array = []
	# The spine runs from the point back to the middle of the base.
	segs.append([0.0, -0.28 * s, 0.0, 0.45 * s])
	match u["branch"]:
		"infantry":
			segs.append([-0.22 * s, 0.12 * s, 0.22 * s, 0.45 * s])
			segs.append([-0.22 * s, 0.45 * s, 0.22 * s, 0.12 * s])
		"cavalry":
			segs.append([-0.22 * s, 0.45 * s, 0.22 * s, 0.12 * s])
		_:
			segs.append([-0.22 * s, 0.30 * s, 0.22 * s, 0.30 * s])
	if u["branch"] != "other":
		if u["heavy"]:
			segs.append([-0.34 * s, 0.45 * s, 0.34 * s, 0.45 * s])
		if u["role"] == "missile":
			segs.append([-0.18 * s, 0.22 * s, -0.04 * s, 0.22 * s])
			segs.append([0.04 * s, 0.22 * s, 0.18 * s, 0.22 * s])
			segs.append([0.0, 0.14 * s, 0.0, 0.34 * s])
		elif u["role"] == "wagon":
			segs.append([-0.12 * s, 0.24 * s, 0.12 * s, 0.24 * s])
			segs.append([0.0, 0.14 * s, 0.0, 0.34 * s])
		else:
			segs.append([0.0, -0.34 * s, -0.12 * s, -0.16 * s])
			segs.append([0.0, -0.34 * s, 0.12 * s, -0.16 * s])

	for seg: Array in segs:
		ci.draw_line(Vector2(seg[0], seg[1]), Vector2(seg[2], seg[3]), ink, lw, true)
