extends RefCounted

const UnitData = preload("res://scripts/core/unit_data.gd")
const TerrainData = preload("res://scripts/core/terrain_data.gd")
const Contours = preload("res://scripts/simulation/contours.gd")
const Geometry = preload("res://scripts/simulation/geometry.gd")
const Numbers = preload("res://scripts/core/numbers.gd")
const ImageDecoder = preload("res://scripts/core/image_decoder.gd")

const FILE_WINDOW := 16 * 48000
const PORT := 24555

const TEAMS: Array[String] = UnitData.TEAMS
const TEAM_COLORS := UnitData.TEAM_COLORS
const TEAM_NAMES := UnitData.TEAM_NAMES

const ZONE_TYPES: Array[String] = TerrainData.ZONE_TYPES
const ZONE_NAMES := TerrainData.ZONE_NAMES
const ZONE_COLORS := TerrainData.ZONE_COLORS

const DMG_LEVELS: Array[String] = UnitData.DMG_LEVELS
const BANDS: Array[String] = UnitData.BANDS

# A square is drawn and fought as a square; a wedge is as long as the block is
# wide, with its base pulled in to this fraction of that width.
const WEDGE_BACK := Geometry.WEDGE_BACK

const PHASE_NAMES := {
	"plot": "Plotting orders",
	"paused": "Paused",
	"calculating": "Calculating movement…",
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


static func fmt_num(v: float) -> String:
	return Numbers.fmt_num(v)


static func num_valid(v: Variant) -> bool:
	return Numbers.num_valid(v)


static func decode_image_bytes(img: Image, bytes: PackedByteArray, ext: String) -> bool:
	return ImageDecoder.decode_image_bytes(img, bytes, ext)


static func _interior_point(poly: PackedVector2Array) -> Vector2:
	return Contours._interior_point(poly)


static func is_outer_contour(parts: Array, idx: int) -> bool:
	return Contours.is_outer_contour(parts, idx)


static func polys_same_ring(a: PackedVector2Array, b: PackedVector2Array) -> bool:
	return Contours.polys_same_ring(a, b)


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


static func apply_unit_field(u: Dictionary, key: String, value: Variant) -> void:
	UnitData.apply_unit_field(u, key, value)


static func branch_move(branch: String) -> Vector2:
	return UnitData.branch_move(branch)


const STAMINA_STATES := ["Spent", "Exhausted", "Tired", "Winded", "Fresh"]


static func stamina_rank(u: Dictionary) -> int:
	if u.stamina_max <= 0 or u.stamina <= 0: return 0
	if u.stamina >= u.stamina_max: return 4
	return clampi(roundi(4.0 * u.stamina / u.stamina_max), 1, 3)


static func stamina_state(u: Dictionary) -> String:
	return STAMINA_STATES[stamina_rank(u)]


static func melee_suggestion(u: Dictionary, foe: Dictionary, contact := {}) -> Dictionary:
	var gap := stamina_rank(u) - stamina_rank(foe)
	# Only the fresher fighter gets a stamina modifier.
	var stamina := clampi(gap - 1, 0, 2)
	var magnitude := int(u.magnitude) - int(foe.magnitude)
	# Only complete pairs of quality points count, in either direction.
	var quality := int((u.quality - foe.quality) / 2.0)
	# Damage levels run from strongest to weakest. Clamp only after cancellation.
	# Only legacy reports carry an absolute formation category shift.
	var formation := int(contact.get("formation",0))
	var charge := int(contact.get("charge",0))
	var total := stamina + magnitude + quality + formation + charge
	var index := clampi(DMG_LEVELS.find("neutral") - total, 0, DMG_LEVELS.size() - 1)
	return {"index":index, "stamina":stamina, "magnitude":magnitude, "quality":quality,
		"formation":formation, "charge":charge}


# Movement stats in the editor and save files always remain at full strength.
static func stamina_factor(u: Dictionary) -> float:
	var maximum := float(u.stamina_max)
	if maximum<=0.0: return 0.5
	return 0.5+0.5*clampf(float(u.stamina)/maximum,0.0,1.0)


static func new_unit(id: int, team: String, pos: Vector2) -> Dictionary:
	return UnitData.new_unit(id, team, pos)


static func new_zone(id: int, type: String, poly: PackedVector2Array) -> Dictionary:
	return TerrainData.new_zone(id, type, poly)


static func los_modes(z: Dictionary) -> Array:
	return TerrainData.los_modes(z)


static func zone_label(z: Dictionary) -> String:
	return TerrainData.zone_label(z)


static func zone_elevation(z: Dictionary) -> float:
	return TerrainData.zone_elevation(z)


static func elevation_name(e: float) -> String:
	return TerrainData.elevation_name(e)


static func is_routing(u: Dictionary) -> bool:
	return UnitData.is_routing(u)


static func unit_class(u: Dictionary) -> String:
	return UnitData.unit_class(u)


static func unit_fields() -> Array:
	return UnitData.unit_fields()


static func zone_fields() -> Array:
	return [
		{"t": "str", "k": "name", "label": "Name"},
		{"t": "enum", "k": "type", "label": "Kind", "opts": [
			["rough", "Rough terrain"], ["impassable", "Impassable"],
			["height", "Height"], ["slope", "Slope"], ["horrible", "Horrible engagement"], ["building", "Building"], ["woods", "Woods"], ["brush", "Brush"]]},
		{"t": "int", "k": "frontage", "label": "Building frontage (ranks)", "min": 1, "max": 120},
		{"t": "int", "k": "height", "label": "Height (level, slope top or building)", "min": 1, "max": 20},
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
