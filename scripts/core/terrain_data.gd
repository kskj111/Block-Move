extends RefCounted

const ZONE_TYPES: Array[String] = ["rough", "impassable", "height", "slope", "horrible", "building", "woods", "brush"]
const ZONE_NAMES := {
	"woods": "Woods", "brush": "Brush",
	"building": "Building",
	"rough": "Rough terrain",
	"impassable": "Impassable terrain",
	"height": "Height",
	"slope": "Slope",
	"horrible": "Horrible engagement terrain",
}
const ZONE_COLORS := {
	"woods": Color("36874a"), "brush": Color("bdca52"),
	"building": Color("eb8362"),
	"rough": Color(0.95, 0.65, 0.1),
	"impassable": Color(0.05, 0.05, 0.05),
	"height": Color(1.0, 1.0, 1.0),
	"slope": Color(0.45, 0.85, 0.95),
	"horrible": Color(0.8, 0.1, 0.75),
}

static func new_zone(id: int, type: String, poly: PackedVector2Array) -> Dictionary:
	var z := {
		"id": id,
		"type": type,
		"name": "",
		"poly": poly,
		"height": 1, "frontage": 2,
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
		"rough", "woods", "brush":
			# Difficult ground: it hides what is inside until that shoots, it
			# slows blocks down, and defending from it gives a point of damage
			# back against enemies still on open ground.
			if type!="brush": z["blocks_los"] = ["hiding"]
			z["pen_light"] = 30.0
			z["pen_heavy"] = 50.0
			z["pen_cav"] = 50.0
			z["adv_defend"] = 1.0
		"building":
			z.blocks_los = ["always"]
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
	if z.get("type")=="brush": return []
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
	if z.type == "building":
		n += " (height %d, frontage %d)" % [z.height, z.get("frontage", 2)]
	elif z["type"] == "height":
		n += " (level %d)" % int(z["height"])
	elif z["type"] == "slope":
		n += " (up to level %d)" % int(z["height"])
	return n


# A slope sits half a level below the height it leads up to.
static func zone_elevation(z: Dictionary) -> float:
	if z.type in ["height", "building"]:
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


# Cavalry has its own movement and damage columns; stamina and climbing
# only distinguish heavy from light.
static func class_key(u: Dictionary, kind: String) -> String:
	if (kind == "pen" or kind == "dmg") and u["branch"] == "cavalry":
		return kind + "_cav"
	return kind + ("_heavy" if u["heavy"] else "_light")
