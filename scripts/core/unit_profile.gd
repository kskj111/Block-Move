extends RefCounted

const Defs = preload("res://scripts/defs.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")
const Commanders = preload("res://scripts/core/commanders.gd")
const OPTIONAL_STATS := ["brace", "charge_bonus", "base_engagement", "anti_cavalry"]

# Only copy sheet settings. Identity, side, orders, attachments and combat
# history belong to the board. Fresh units start with full resources.
static func fields(role: String, formation: String) -> Dictionary:
	var result := {"yield_allies":{"t":"bool"},"snap":{"t":"bool"},"max_frontage":{"t":"bool"}}
	if formation == "square":
		result.square_pitch = {"t":"num","min":0.000001}
		result.prior_depth = {"t":"int","max":120}
	var schema := Defs.unit_fields() + Soldiers.FIELDS
	if role == "commander":
		schema += Commanders.FIELDS
	for field in schema:
		for key in [field.get("k",""), field.get("k2","")]:
			if key in ["","team","momentum","casualties","org","morale","ammo","surplus"]:
				continue
			result[key] = field
	return result


static func capture(unit: Dictionary, label: String) -> Dictionary:
	var sheet := {}
	for key in fields(unit.role, unit.formation):
		if unit.has(key):
			sheet[key] = unit[key]
	if unit.stamina <= unit.stamina_max: sheet.erase("stamina")
	sheet.name = label
	return sheet


# Validate on the authoritative side before publishing a new unit.
static func apply(unit: Dictionary, sheet: Dictionary) -> bool:
	if not sheet.get("name") is String or sheet.name.strip_edges().is_empty() or sheet.name.length() > 80:
		return false
	if not sheet.get("role") is String or not sheet.get("formation") is String:
		return false
	var allowed := fields(sheet.role, sheet.formation)
	unit.brace = preload("brace.gd").rating(sheet.name)
	unit.anti_cavalry = preload("brace.gd").anti_cavalry(sheet.name)
	unit.charge_bonus = Soldiers.Impact.BONUS.get(sheet.name,0.0)
	if sheet.role == "commander":
		Defs.apply_unit_field(unit,"role","commander")
	for key in sheet:
		if not allowed.has(key) or not (key is String or key is StringName):
			return false
		var field: Dictionary = allowed[key]
		var value: Variant = sheet[key]
		match field.t:
			"enum":
				if not value is String or not field.opts.any(func(opt): return opt[0] == value):
					return false
			"bool":
				if not value is bool: return false
			"str":
				if not value is String: return false
			_:
				if not (value is int or value is float) or not is_finite(value): return false
				if value < field.get("min",0) or value > field.get("max",INF if key in ["mass","acceleration"] else 1000000): return false
				if field.t == "int" or key == "density":
					if value != int(value): return false
					value = int(value)
				else:
					value = float(value)
		unit[key] = value
	if not sheet.has("base_engagement"): unit.base_engagement = Soldiers.Strength.default_engagement(unit.branch)
	if unit.role == "commander" and (unit.soldiers != 1 or unit.rank_depth != 1 or unit.formation != "line"):
		return false
	for key in ["org","morale","stamina","ammo","surplus"]:
		if not sheet.has(key): unit[key] = unit[key+"_max"]
	return true


