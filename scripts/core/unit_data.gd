extends RefCounted

const TerrainData = preload("res://scripts/core/terrain_data.gd")
const Commanders = preload("res://scripts/core/commanders.gd")

const DMG_LEVELS: Array[String] = ["overwhelming", "winning", "neutral", "losing", "negligible"]
const BANDS: Array[String] = ["short", "medium", "long"]

const TEAMS: Array[String] = ["red", "blue", "purple", "green"]
const TEAM_COLORS := {
	"red": Color(0.502, 0.047, 0.141),
	"blue": Color(0.263, 0.22, 0.941),
	"purple": Color(0.44, 0.16, 0.6),
	"green": Color(0.1, 0.44, 0.16),
}
const TEAM_NAMES := {"red": "Red", "blue": "Blue", "purple": "Purple", "green": "Green"}

# One edit to a block, with the side effects it carries: changing the type
# brings its default movement along, unless the GM has already set their own.
static func apply_unit_field(u: Dictionary, key: String, value: Variant) -> void:
	if key=="role" and value!=u.role and (value=="commander" or u.role=="commander"):
		Commanders.change_role(u,value=="commander",new_unit(u.id,u.team,u.pos))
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
		"pass_penalty": 40.0,
		"ride_by": 1.0, "ride_by_retaliation": 1.0,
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
		"avoid_friendly": false,
		"yield_allies": false,
		"maintain_formation": true,
		"avoid_enemy": false,
		"avoid_impassable": true,
		"avoid_difficult": false,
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
		"terr_woods": 0.0, "terr_brush": 0.0, "terr_building": 0.0, "terr_slope": 0.0, "terr_horrible": 0.0,
	}
	return u


static func is_routing(u: Dictionary) -> bool:
	return float(u["morale"]) <= 0.0


static func unit_class(u: Dictionary) -> String:
	if u.get("role")=="commander": return "Commander"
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
		{"t": "enum", "k": "role", "label": "Role", "opts": [["melee", "Melee (V)"], ["missile", "Missile (T)"], ["wagon", "Supply wagon (+)"], ["commander","Commander"]]},
		{"t": "enum", "k": "formation", "label": "Formation", "opts": [
			["line", "Line (ordinary)"],
			["square", "Square: cannot move, and fights and is struck on every side as a front"],
			["wedge", "Wedge: drives into the block in front, up to its back"]]},
		{"t": "pair", "k": "w", "k2": "d", "label": "Width / depth (MU)", "min": 0.2},
		{"t": "num", "k": "initiative", "label": "Initiative (suggested fight order)", "step": 1.0, "min": -999},
		{"t": "num", "k": "pass_penalty", "label": "Cavalry movement penalty through units (%)", "max": 100.0, "step": 1.0},
		{"t": "num", "k": "ride_by", "label": "Ride by (cavalry, Org)", "step": 0.5},
		{"t": "num", "k": "ride_by_retaliation", "label": "Ride by Retaliation (front, Org)", "step": 0.5},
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
		{"t": "header", "label": "Route avoidance"},
		{"t": "bool", "k": "avoid_friendly", "label": "Avoid friendly units"},
		{"t": "bool", "k": "avoid_enemy", "label": "Avoid Enemy units"},
		{"t": "bool", "k": "avoid_impassable", "label": "Avoid Impassable Terrain"},
		{"t": "bool", "k": "avoid_difficult", "label": "Avoid difficult terrain"},
		{"t": "header", "label": "Melee damage dealt (Org / Morale)"},
	]
	for lv in DMG_LEVELS:
		f.append({"t": "pair", "k": "dmg_%s_org" % lv, "k2": "dmg_%s_mor" % lv, "label": lv.capitalize(), "step": 1.0})
	f.append({"t": "header", "label": "Extra damage dealt in each kind of terrain (positive = bonus, negative = penalty). This adds to whatever the terrain itself does."})
	for t: String in TerrainData.ZONE_TYPES:
		f.append({"t": "num", "k": "terr_%s" % t, "label": TerrainData.ZONE_NAMES[t], "step": 1.0, "min": -999})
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
