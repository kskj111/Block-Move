extends RefCounted

const FILE_WINDOW := 16 * 48000
const PORT := 24555

const TEAMS: Array[String] = ["red", "blue", "purple", "green"]
const TEAM_COLORS := {
	"red": Color(0.502, 0.047, 0.141),
	"blue": Color(0.263, 0.22, 0.941),
	"purple": Color(0.44, 0.16, 0.6),
	"green": Color(0.1, 0.44, 0.16),
}
const TEAM_NAMES := {"red": "Red", "blue": "Blue", "purple": "Purple", "green": "Green"}

const ZONE_TYPES: Array[String] = ["rough", "impassable", "height", "slope", "horrible"]
const ZONE_NAMES := {
	"rough": "Rough terrain",
	"impassable": "Impassable terrain",
	"height": "Height",
	"slope": "Slope",
	"horrible": "Horrible engagement terrain",
}
const ZONE_COLORS := {
	"rough": Color(0.95, 0.65, 0.1),
	"impassable": Color(0.05, 0.05, 0.05),
	"height": Color(1.0, 1.0, 1.0),
	"slope": Color(0.45, 0.85, 0.95),
	"horrible": Color(0.8, 0.1, 0.75),
}

const DMG_LEVELS: Array[String] = ["overwhelming", "winning", "neutral", "losing", "negligible"]
const BANDS: Array[String] = ["short", "medium", "long"]

# A square is drawn and fought as a square; a wedge is as long as the block is
# wide, with its base pulled in to this fraction of that width.
const WEDGE_BACK := 0.84

const PHASE_NAMES := {
	"plot": "Plotting orders",
	"move": "Movement",
	"breakthrough": "Breakthrough",
	"missile": "Missile fire",
	"melee": "Melee",
	"pursue": "Pursuit",
	"recover": "Recovery",
}


# The command line, merged from Godot's own arguments and the ones after
# "--", as key/value pairs: "--port=24555" becomes {"port": "24555"}.
static func parse_args() -> Dictionary:
	var out := {}
	var all: PackedStringArray = OS.get_cmdline_args() + OS.get_cmdline_user_args()
	for a: String in all:
		if not a.begins_with("--"):
			continue
		var parts := a.trim_prefix("--").split("=", true, 1)
		out[parts[0]] = parts[1] if parts.size() > 1 else ""
	return out


# True when this copy of the game is the dedicated server: either the build
# was exported as one, or it was started with --server.
static func server_mode() -> bool:
	return OS.has_feature("dedicated_server") or parse_args().has("server")


static func role_name(r: String) -> String:
	if r == "gm":
		return "Game Master"
	return TEAM_NAMES.get(r, "spectator")


# Every side's lock state, all off for a new game or a scenario loaded into
# one, all on for a turn being resolved.
static func fresh_locks(on: bool = false) -> Dictionary:
	var out := {}
	for t: String in TEAMS:
		out[t] = on
	return out


# True when these two sides are on the same side: the same team, or a pair the
# Game Master has allied. Every other pairing is an enemy one. Alliances are
# held as a list of two-name pairs, in either order.
static func allied(allies: Array, a: String, b: String) -> bool:
	if a == b:
		return true
	for pair in allies:
		if pair is Array and pair.size() == 2 and ((pair[0] == a and pair[1] == b) or (pair[0] == b and pair[1] == a)):
			return true
	return false


# Consistent display formatting for floats across UI and logs: integers drop
# ".0", halves and tenths show one decimal, finer values show up to two.
static func fmt_num(v: float) -> String:
	if absf(v - roundf(v)) < 0.005:
		return str(int(roundf(v)))
	if absf(v * 10.0 - roundf(v * 10.0)) < 0.05:
		return "%.1f" % v
	return "%.2f" % v


# True when v is an int or float and neither NaN nor INF.
static func num_valid(v: Variant) -> bool:
	return (v is float or v is int) and is_finite(float(v))


# Decodes PNG, JPG, WebP or BMP bytes into img regardless of the extension.
static func decode_image_bytes(img: Image, bytes: PackedByteArray, ext: String) -> bool:
	var order: Array = ["png", "jpg", "webp", "bmp"]
	var first := "jpg" if ext.to_lower() == "jpeg" else ext.to_lower()
	if first in order:
		order.erase(first)
		order.push_front(first)
	for e: String in order:
		var err := ERR_FILE_UNRECOGNIZED
		match e:
			"png": err = img.load_png_from_buffer(bytes)
			"jpg": err = img.load_jpg_from_buffer(bytes)
			"webp": err = img.load_webp_from_buffer(bytes)
			"bmp": err = img.load_bmp_from_buffer(bytes)
		if err == OK and not img.is_empty():
			return true
	return false


# A point strictly inside a polygon, used for hole-vs-outer testing even when
# a hole touches its enclosing outline at a shared vertex.
static func _interior_point(poly: PackedVector2Array) -> Vector2:
	var tris := Geometry2D.triangulate_polygon(poly)
	if tris.size() >= 3:
		return (poly[tris[0]] + poly[tris[1]] + poly[tris[2]]) / 3.0
	var c := Vector2.ZERO
	for p: Vector2 in poly:
		c += p
	return c / maxf(float(poly.size()), 1.0)


# True for an outer contour rather than a hole enclosed by another polygon in
# parts (even depth = outer; odd depth = hole).
static func is_outer_contour(parts: Array, idx: int) -> bool:
	var p: PackedVector2Array = parts[idx]
	if p.size() < 3:
		return false
	var sample := _interior_point(p)
	var depth := 0
	for j in parts.size():
		if j == idx:
			continue
		var q: PackedVector2Array = parts[j]
		if q.size() >= 3 and Geometry2D.is_point_in_polygon(sample, q):
			depth += 1
	return depth % 2 == 0


# True when two rings have identical vertices up to cyclic shift or reversal.
static func polys_same_ring(a: PackedVector2Array, b: PackedVector2Array) -> bool:
	var n := a.size()
	if n != b.size():
		return false
	if n == 0:
		return true
	for start in n:
		if not a[0].is_equal_approx(b[start]):
			continue
		var fwd_ok := true
		var rev_ok := true
		for k in range(1, n):
			if fwd_ok and not a[k].is_equal_approx(b[(start + k) % n]):
				fwd_ok = false
			if rev_ok and not a[k].is_equal_approx(b[(start - k + n) % n]):
				rev_ok = false
			if not fwd_ok and not rev_ok:
				break
		if fwd_ok or rev_ok:
			return true
	return false


# The allied pairs written out for people to read: "Red + Green", or "" when
# nobody is allied with anybody.
static func allies_text(allies: Array) -> String:
	var names: Array = []
	for pair in allies:
		if pair is Array and pair.size() == 2 and pair[0] in TEAM_NAMES and pair[1] in TEAM_NAMES:
			names.append("%s + %s" % [TEAM_NAMES[pair[0]], TEAM_NAMES[pair[1]]])
	return ", ".join(names)


static func new_state() -> Dictionary:
	return {
		"turn": 1,
		"phase": "plot",
		"map": {"w": 2000.0, "h": 1400.0, "width_mu": 100.0, "has_image": false, "spot_mu": 0.0},
		"zones": [],
		"units": {},
		"orders": {},
		"groups": [],
		"welds": [],
		"next_id": 1,
		"locked": fresh_locks(),
		"allies": [],
		"auto_resolve": true,
		"engagements": [],
		"eng_index": 0,
		"missile_report": [],
		"recovery": [],
		"touched": {},
		"fighters": {},
		"routers": {},
		"forced": {},
		"round": 1,
		"overruns": [],
		"breakthroughs": {},
		"ask": {},
		"fought": {},
		"fled": {},
		# Blocks that have broken where they stand part-way through a movement,
		# so they hold their ground instead of being run on from it.
		"stopped": {},
		"log": [],
	}


# One edit to a block, with the side effects it carries: changing the type
# brings its default movement along, unless the GM has already set their own.
static func apply_unit_field(u: Dictionary, key: String, value: Variant) -> void:
	if key == "branch":
		var old := branch_move(u["branch"])
		if is_equal_approx(float(u["move"]), old.x) and is_equal_approx(float(u["speed"]), old.y):
			var fresh := branch_move(str(value))
			u["move"] = fresh.x
			u["speed"] = fresh.y
	u[key] = value


# Default move allowance (x) and speed (y), in MU and MU per second.
static func branch_move(branch: String) -> Vector2:
	if branch == "cavalry":
		return Vector2(14.0, 6.0)
	return Vector2(7.0, 3.0)


static func new_unit(id: int, team: String, pos: Vector2) -> Dictionary:
	var mv := branch_move("infantry")
	# Teams face the way they are expected to start: the first and third east,
	# the second and fourth west.
	var east := TEAMS.find(team) % 2 == 0
	var u := {
		"id": id,
		"name": "%s %d" % [TEAM_NAMES[team], id],
		"team": team,
		"branch": "infantry",
		"heavy": false,
		"shielded": false,
		"role": "melee",
		"formation": "line",
		"initiative": 0.0,
		"pos": pos,
		"rot": 0.0 if east else PI,
		"w": 3.0,
		"d": 2.0,
		"org": 3.0, "org_max": 3.0,
		"morale": 3.0, "morale_max": 3.0,
		"stamina": 3.0, "stamina_max": 3.0,
		"rec_org": 1.0, "rec_mor": 1.0,
		"rout_fights": 0,
		"fight_turns": 0,
		"casualties": 0,
		"magnitude": 3,
		"quality": 3,
		"density": 3,
		# How far this block has moved in one unbroken run, in MU: it builds up
		# turn after turn and starts again whenever the block stands still.
		"run_mu": 0.0,
		"move": mv.x,
		"speed": mv.y,
		"turn_cost": 2.0,
		"turn_speed": 90.0,
		"back": 4.0,
		"back_speed": 1.5,
		"dmg_overwhelming_org": 3.0, "dmg_overwhelming_mor": 1.0,
		"dmg_winning_org": 2.0, "dmg_winning_mor": 0.0,
		"dmg_neutral_org": 1.0, "dmg_neutral_mor": 0.0,
		"dmg_losing_org": 0.5, "dmg_losing_mor": 0.0,
		"dmg_negligible_org": 0.0, "dmg_negligible_mor": 0.0,
		"shoot_moving": false,
		"front_only": true,
		"ammo": 5.0, "ammo_max": 5.0,
		"supply": false,
		"supply_radius": 6.0,
		"surplus": 6.0, "surplus_max": 6.0,
		"ms_short_on": true, "ms_short_range": 6.0, "ms_short_org": 2.0, "ms_short_mor": 1.0,
		"ms_medium_on": true, "ms_medium_range": 12.0, "ms_medium_org": 2.0, "ms_medium_mor": 0.0,
		"ms_long_on": true, "ms_long_range": 18.0, "ms_long_org": 1.0, "ms_long_mor": 0.0,
		"ma_short_org": 1.0, "ma_short_mor": 0.5,
		"ma_medium_org": 1.0, "ma_medium_mor": 0.0,
		"ma_long_org": 0.5, "ma_long_mor": 0.0,
		"mc_short_org": 0.0, "mc_short_mor": 0.0,
		"mc_medium_org": 0.0, "mc_medium_mor": 0.0,
		"mc_long_org": 0.0, "mc_long_mor": 0.0,
		"terr_rough": 0.0, "terr_impassable": 0.0, "terr_height": 0.0,
		"terr_slope": 0.0, "terr_horrible": 0.0,
	}
	return u


static func new_zone(id: int, type: String, poly: PackedVector2Array) -> Dictionary:
	var z := {
		"id": id,
		"type": type,
		"name": "",
		"poly": poly,
		"height": 1,
		"dmg_heavy": 0.0, "dmg_light": 0.0, "dmg_cav": 0.0,
		"stam_heavy": 0.0, "stam_light": 0.0,
		"pen_heavy": 0.0, "pen_light": 0.0, "pen_cav": 0.0,
		"climb_heavy": 0.0, "climb_light": 0.0,
		"adv_defend": 0.0,
		"blocks_los": [],
		"vision": 0.0,
	}
	# Sensible numbers for the kind of area it is. They are only starting
	# points: every one of them is editable on the Terrain tab.
	match type:
		"rough":
			# Difficult ground: it hides what is inside until that shoots, it
			# slows blocks down, and defending from it gives a point of damage
			# back against enemies still on open ground.
			z["blocks_los"] = ["hiding"]
			z["pen_light"] = 30.0
			z["pen_heavy"] = 50.0
			z["pen_cav"] = 50.0
			z["adv_defend"] = 1.0
		"impassable":
			# A wall to sight from both sides.
			z["blocks_los"] = ["always"]
		"height":
			# High ground: heavy to climb, and worth a couple of points of
			# damage to whoever defends it against blocks below.
			z["climb_heavy"] = 2.0
			z["climb_light"] = 2.0
			z["adv_defend"] = 2.0
		"slope":
			# The climb up: a slow trudge that costs stamina by the step.
			z["stam_heavy"] = 0.5
			z["stam_light"] = 0.5
		"horrible":
			# Mud and bog: fighting from it costs a point of damage, and
			# another when defending against blocks on firm ground.
			z["dmg_heavy"] = 1.0
			z["dmg_light"] = 1.0
			z["dmg_cav"] = 1.0
			z["adv_defend"] = -1.0
	return z


# The ways an area blocks line of sight, as a list. Older scenarios stored a
# single answer, or a plain tick box, so those are read too. The outside-only
# and well-inside rules have since been folded into the outside one.
static func los_modes(z: Dictionary) -> Array:
	var v: Variant = z.get("blocks_los", [])
	if v is bool:
		return ["always"] if v else []
	var raw: Array = v if v is Array else [str(v)]
	var out: Array = []
	for m: Variant in raw:
		var s := str(m)
		if s == "outside" or s == "deep":
			s = "hiding"
		if (s == "always" or s == "hiding") and not (s in out):
			out.append(s)
	return out


static func zone_label(z: Dictionary) -> String:
	var n: String = z["name"]
	if n == "":
		n = ZONE_NAMES[z["type"]]
	if z["type"] == "height":
		n += " (level %d)" % int(z["height"])
	elif z["type"] == "slope":
		n += " (up to level %d)" % int(z["height"])
	return n


# A slope sits half a level below the height it leads up to.
static func zone_elevation(z: Dictionary) -> float:
	if z["type"] == "height":
		return float(z["height"])
	if z["type"] == "slope":
		return float(z["height"]) - 0.5
	return 0.0


static func elevation_name(e: float) -> String:
	if e <= 0.0:
		return "low ground"
	if absf(e - roundf(e)) < 0.01:
		return "height level %d" % int(roundf(e))
	return "the slope below level %d" % int(ceilf(e))


static func is_routing(u: Dictionary) -> bool:
	return float(u["morale"]) <= 0.0


static func unit_class(u: Dictionary) -> String:
	if str(u.get("role", "melee")) == "wagon":
		var wagon := "Supply wagon"
		if u.get("shielded", false):
			wagon += ", shielded"
		return wagon
	var weight := "Heavy" if u["heavy"] else "Light"
	var branch: String = u["branch"]
	if branch == "other":
		branch = "unit"
	var text := "%s %s, %s" % [weight, branch, u["role"]]
	if u.get("shielded", false):
		text += ", shielded"
	return text


static func unit_fields() -> Array:
	var f: Array = [
		{"t": "header", "label": "Identity"},
		{"t": "str", "k": "name", "label": "Name"},
		{"t": "enum", "k": "team", "label": "Side", "opts": [["red", "Red"], ["blue", "Blue"], ["purple", "Purple"], ["green", "Green"]]},
		{"t": "enum", "k": "branch", "label": "Type", "opts": [["infantry", "Infantry (X)"], ["cavalry", "Cavalry (diagonal)"], ["other", "Other (bar)"]]},
		{"t": "bool", "k": "heavy", "label": "Heavy unit (unticked = light)"},
		{"t": "bool", "k": "shielded", "label": "Shielded (takes armour-damage from shots to its front)"},
		{"t": "enum", "k": "role", "label": "Role", "opts": [["melee", "Melee (V)"], ["missile", "Missile (T)"], ["wagon", "Supply wagon (+)"]]},
		{"t": "enum", "k": "formation", "label": "Formation", "opts": [
			["line", "Line (ordinary)"],
			["square", "Square: cannot move, and fights and is struck on every side as a front"],
			["wedge", "Wedge: drives into the block in front, up to its back"]]},
		{"t": "pair", "k": "w", "k2": "d", "label": "Width / depth (MU)", "min": 0.2},
		{"t": "num", "k": "initiative", "label": "Initiative (suggested fight order)", "step": 1.0, "min": -999},
		{"t": "header", "label": "Condition (current / max)"},
		{"t": "pair", "k": "org", "k2": "org_max", "label": "Organization", "step": 1.0},
		{"t": "pair", "k": "morale", "k2": "morale_max", "label": "Morale", "step": 1.0},
		{"t": "pair", "k": "stamina", "k2": "stamina_max", "label": "Stamina", "step": 1.0},
		{"t": "header", "label": "Casualties (the Game Master keeps the tally)"},
		{"t": "int", "k": "casualties", "label": "Casualty markers", "min": 0},
		{"t": "int", "k": "magnitude", "label": "Magnitude (markers before it is cut down 25%)", "min": 1},
		{"t": "int", "k": "quality", "label": "Quality (how good the troops are)", "min": 1},
		{"t": "num", "k": "density", "label": "Density (how hard it is to break through)", "step": 1.0, "min": 0},
		{"t": "header", "label": "Recovery on a quiet turn (Org / Morale)"},
		{"t": "pair", "k": "rec_org", "k2": "rec_mor", "label": "Regains", "step": 1.0},
		{"t": "header", "label": "Movement"},
		{"t": "num", "k": "move", "label": "Move per turn (MU)"},
		{"t": "num", "k": "speed", "label": "Move speed (MU / second)"},
		{"t": "num", "k": "turn_cost", "label": "Turn cost (MU per 90°)"},
		{"t": "num", "k": "turn_speed", "label": "Turn speed (° / second)", "step": 1.0},
		{"t": "num", "k": "back", "label": "Back move per turn (MU)"},
		{"t": "num", "k": "back_speed", "label": "Back speed (MU / second)"},
		{"t": "header", "label": "Melee damage dealt (Org / Morale)"},
	]
	for lv in DMG_LEVELS:
		f.append({"t": "pair", "k": "dmg_%s_org" % lv, "k2": "dmg_%s_mor" % lv, "label": lv.capitalize(), "step": 1.0})
	f.append({"t": "header", "label": "Extra damage dealt in each kind of terrain (positive = bonus, negative = penalty). This adds to whatever the terrain itself does."})
	for t: String in ZONE_TYPES:
		f.append({"t": "num", "k": "terr_%s" % t, "label": ZONE_NAMES[t], "step": 1.0, "min": -999})
	f.append({"t": "header", "label": "Missile (used when Role = Missile). 'vs armour' applies to shielded blocks hit from the front, and to heavy blocks from any side. 'vs cavalry' applies to mounted blocks, on top of whichever of the other two is used"})
	f.append({"t": "pair", "k": "ammo", "k2": "ammo_max", "label": "Ammo (1 is spent on any turn it fires; at 0 it cannot shoot)", "step": 1.0})
	f.append({"t": "bool", "k": "shoot_moving", "label": "Can shoot while moving"})
	f.append({"t": "bool", "k": "front_only", "label": "Front arc only (unticked = all round)"})
	for b in BANDS:
		var bn := b.capitalize()
		f.append({"t": "bool", "k": "ms_%s_on" % b, "label": "%s range" % bn})
		f.append({"t": "num", "k": "ms_%s_range" % b, "label": "    reaches out to (MU)"})
		f.append({"t": "pair", "k": "ms_%s_org" % b, "k2": "ms_%s_mor" % b, "label": "    damage (Org / Morale)", "step": 1.0, "min": -999})
		f.append({"t": "pair", "k": "ma_%s_org" % b, "k2": "ma_%s_mor" % b, "label": "    vs armour (Org / Morale)", "step": 1.0, "min": -999})
		f.append({"t": "pair", "k": "mc_%s_org" % b, "k2": "mc_%s_mor" % b, "label": "    vs cavalry (Org / Morale)", "step": 1.0, "min": -999})
	f.append({"t": "header", "label": "Supply (used when Role = Supply wagon, or the block is ticked as carrying supplies). At the start of a turn, blocks within the supply radius refill their ammo; a supply block's own surplus refills beside a wagon"})
	f.append({"t": "bool", "k": "supply", "label": "Carries supplies (a regular block can resupply others too)"})
	f.append({"t": "num", "k": "supply_radius", "label": "Supply radius (MU)"})
	f.append({"t": "pair", "k": "surplus", "k2": "surplus_max", "label": "Surplus (1 is spent per block refilled)", "step": 1.0})
	return f


static func zone_fields() -> Array:
	return [
		{"t": "str", "k": "name", "label": "Name"},
		{"t": "enum", "k": "type", "label": "Kind", "opts": [
			["rough", "Rough terrain"], ["impassable", "Impassable"],
			["height", "Height"], ["slope", "Slope"], ["horrible", "Horrible engagement"]]},
		{"t": "int", "k": "height", "label": "Level (Height, or top of Slope)", "min": 1, "max": 20},
		{"t": "header", "label": "Advantage when defending (extra damage dealt to enemies outside this area)"},
		{"t": "num", "k": "adv_defend", "label": "Bonus damage", "step": 1.0},
		{"t": "header", "label": "Line of sight (never blocks a shot unless the shooter or the target stands higher). Tick as many as apply"},
		{"t": "flags", "k": "blocks_los", "label": "This area blocks line of sight:", "opts": [
			["always", "From both sides"],
			["hiding", "From outside: a block inside can shoot out, but is seen once it fires"]]},
		{"t": "num", "k": "vision", "label": "Vision for blocks inside (MU, negative hides them)", "min": -999, "step": 1.0},
		{"t": "header", "label": "Damage penalty (points off damage dealt)"},
		{"t": "num", "k": "dmg_heavy", "label": "Heavy unit", "min": -999, "step": 1.0},
		{"t": "num", "k": "dmg_light", "label": "Light unit", "min": -999, "step": 1.0},
		{"t": "num", "k": "dmg_cav", "label": "Cavalry", "min": -999, "step": 1.0},
		{"t": "header", "label": "Stamina cost per MU moved"},
		{"t": "num", "k": "stam_heavy", "label": "Heavy unit"},
		{"t": "num", "k": "stam_light", "label": "Light unit"},
		{"t": "header", "label": "Movement penalty (%)"},
		{"t": "num", "k": "pen_heavy", "label": "Heavy unit", "min": -100, "max": 90, "step": 1.0},
		{"t": "num", "k": "pen_light", "label": "Light unit", "min": -100, "max": 90, "step": 1.0},
		{"t": "num", "k": "pen_cav", "label": "Cavalry", "min": -100, "max": 90, "step": 1.0},
		{"t": "header", "label": "One-off stamina cost to climb onto (Height and Slope)"},
		{"t": "num", "k": "climb_heavy", "label": "Heavy unit", "step": 1.0},
		{"t": "num", "k": "climb_light", "label": "Light unit", "step": 1.0},
	]
