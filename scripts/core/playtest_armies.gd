extends RefCounted

const Late = preload("late_medieval.gd")
const Generic = preload("res://scripts/core/generic_units.gd")

# Each entry inherits a complete Generic sheet, including its damage tables.
const ARMIES := {
	"Salt League": {
		"Quay Spears": ["Levy Spearmen", {
			"cohesion":9, "org_max":4.0, "move":6.0, "turn_cost":4.0}],
		"Lock Guard": ["Levy Footmen", {
			"cohesion":8, "quality":4, "shielded":true, "morale_max":4.0,
			"move":6.0, "back":3.0, "speed":3.0}],
		"Pavise Crossbows": ["Levy Crossbowmen", {
			"cohesion":8, "shielded":true, "move":5.0, "speed":2.5, "ammo_max":4.0}],
		"Dock Axes": ["Levy Shock Infantry", {
			"cohesion":4, "quality":4, "dmg_winning_org":2.5, "stamina_max":2.0}],
		"Toll Knights": ["Heavy Cavalry", {
			"cohesion":8, "heavy":true, "move":12.0, "speed":7.0,
			"turn_speed":150.0, "stamina":3.0}]
	},
	"Thorn March": {
		"Hedge Spears": ["Levy Spearmen", {
			"cohesion":5, "density":4, "move":8.0, "speed":4.0, "turn_cost":2.0}],
		"Briar Blades": ["Levy Shock Infantry", {
			"cohesion":2, "quality":4, "move":8.0, "turn_speed":120.0, "morale_max":4.0}],
		"Ridge Bows": ["Levy Bowmen", {
			"cohesion":4, "shoot_moving":true, "ms_long_range":19.0, "ammo_max":4.0}],
		"Ford Riders": ["Light Cavalry", {
			"cohesion":3, "heavy":false, "move":14.0, "speed":9.0,
			"quality":4, "morale_max":4.0}],
		"Thorn Lances": ["Heavy Cavalry", {
			"cohesion":5, "move":13.0, "stamina":3.0, "org_max":4.0}]
	}
}


static func rosters() -> Dictionary:
	var base := Generic.roster()
	var result := {}
	for group in ARMIES:
		var roster := {}
		for label in ARMIES[group]:
			var spec: Array = ARMIES[group][label]
			var sheet: Dictionary = base[spec[0]].merged(spec[1], true)
			sheet.name = label
			sheet.brace = preload("brace.gd").RATINGS.get(label,sheet.brace)
			roster[label] = sheet
		result[group] = roster
	result.merge(Late.rosters(base))
	return result


# Respect existing faction names, including custom capitalization.
static func add_missing(library: Dictionary, restore_units := false, installed_revision := 0) -> void:
	var defaults := rosters()
	for group in defaults:
		if installed_revision >= 1 and ARMIES.has(group): continue
		var key: String = group
		for existing in library:
			if existing.nocasecmp_to(group) == 0:
				key = existing
				break
		if not library.has(key):
			library[key] = defaults[group]
		elif restore_units:
			library[key].merge(defaults[group])
