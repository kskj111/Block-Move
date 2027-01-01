extends RefCounted

# Historical inspirations, with deliberately different jobs at tabletop scale.
# All figures, ranges and damage values are game settings.
const TOWNS := "Town Militias (1300s)"
const CANTONS := "Swiss Cantons (1470s)"
const DUCHY := "Burgundy (1470s)"

static func foot(base: Dictionary, files: int, ranks: int, fighting: int, stats: Dictionary) -> Dictionary:
	var u := base.duplicate()
	u.merge({"soldiers":files*ranks,"rank_depth":ranks,"w":files*0.15,"d":ranks*0.15,
		"fighting_ranks":fighting,"base_engagement":files*fighting},true)
	u.merge(stats,true)
	return u

# Each range is [reach, Org, morale, armour Org/Mor, cavalry Org/Mor].
# Replace the entire inherited table so levy bonuses cannot leak into gunfire.
static func shot(base: Dictionary, files: int, ranks: int, shooting: int, stats: Dictionary, bands: Array) -> Dictionary:
	var u := foot(base,files,ranks,1,stats)
	u.shooting_ranks = shooting
	u.half_damage_back = false
	u.dmg_neutral_org = 0.5
	u.dmg_winning_org = 1.0
	u.dmg_overwhelming_org = 1.5
	u.dmg_losing_org = 0.25
	for i in 3:
		var b: String = ["short","medium","long"][i]
		var row: Array = bands[i]
		u["ms_"+b+"_range"] = float(row[0])
		for j in 3:
			var prefix: String = ["ms_","ma_","mc_"][j]+b
			u[prefix+"_org"] = float(row[1+j*2])
			u[prefix+"_mor"] = float(row[2+j*2])
	return u

static func rosters(base: Dictionary) -> Dictionary:
	var pike: Dictionary = base["Levy Spearmen"]
	var axe: Dictionary = base["Levy Shock Infantry"]
	var crossbow: Dictionary = base["Levy Crossbowmen"]
	var towns := {
		"Guild Pikemen":foot(pike,8,6,3,{
			"density":8,"cohesion":9,"org_max":4.0,"mass":5.0,"brace":1.0,"anti_cavalry":7.0,
			"move":5.0,"speed":2.5,"turn_cost":4.0,"turn_speed":65.0,"shielded":false}),
		"Goedendag Militia":foot(axe,8,5,2,{
			"density":6,"cohesion":5,"charge_bonus":2.0,"mass":5.5,"move":7.0,
			"brace":0.5,"anti_cavalry":2.0,"dmg_neutral_org":1.5,"dmg_winning_org":2.5}),
		"Guild Crossbowmen":shot(crossbow,10,3,2,{
			"density":6,"cohesion":7,"move":5.0,"speed":2.5,"shielded":true,"ammo_max":5.0},
			[[5,2.5,1,-0.5,0,0,0],[11,2,0.5,-0.5,0,0,0],[16,1,0,-0.5,0,0,0]]),
		"Handgonne Crews":shot(crossbow,8,2,1,{
			"density":4,"cohesion":5,"quality":3,"magnitude":1,"org_max":2.0,"morale_max":2.0,
			"move":5.0,"speed":2.5,"turn_cost":3.0,"ammo_max":2.0,"brace":0.15},
			[[3,4,3,0,0,0,0.5],[5,2,1,-0.5,0,0,0],[7,1,0,-0.5,0,0,0]])
	}
	var cantons := {
		"Vorhut Pikes":foot(pike,8,5,3,{
			"density":7,"cohesion":7,"mass":5.0,"quality":4,"move":9.0,"speed":5.0,
			"stamina_max":4.0,"morale_max":4.0,"charge_bonus":2.0,"shielded":false,
			"brace":0.75,"anti_cavalry":5.0,"turn_cost":2.0,"dmg_neutral_org":1.5}),
		"Gewalthut Pikes":foot(pike,10,8,3,{
			"density":9,"cohesion":10,"mass":5.5,"quality":4,"org_max":5.0,"morale_max":4.0,
			"move":6.0,"speed":3.5,"turn_cost":5.0,"turn_speed":55.0,"charge_bonus":1.0,
			"shielded":false,"brace":1.25,"anti_cavalry":9.0,"dmg_neutral_org":1.5}),
		"Cantonal Halberdiers":foot(axe,8,5,2,{
			"density":7,"cohesion":4,"quality":4,"morale_max":4.0,"mass":5.0,"snap":true,
			"charge_bonus":3.0,"dmg_neutral_org":1.5,"dmg_winning_org":2.5,"dmg_overwhelming_org":3.0,
			"dmg_winning_mor":1.0,"dmg_overwhelming_mor":2.0,"stamina_max":3.0}),
		"Cantonal Crossbows":shot(crossbow,10,2,1,{
			"density":2,"cohesion":3,"move":9.0,"speed":5.0,"back":6.0,"back_speed":4.0,
			"shoot_moving":true,"ammo_max":4.0,"turn_cost":1.0,"magnitude":2,"org_max":2.0},
			[[5,2,1,-0.5,0,0,0],[10,1.5,0.5,-0.5,0,0,0],[14,1,0,-0.5,0,0,0]])
	}
	var duchy := {
		"Ordonnance Pikes":foot(pike,10,5,3,{
			"density":8,"cohesion":8,"quality":4,"mass":5.0,"org_max":4.0,"shielded":false,
			"move":6.0,"speed":3.0,"turn_cost":3.0,"brace":1.0,"anti_cavalry":7.0}),
		"Ordonnance Archers":shot(base["Levy Bowmen"],12,3,2,{
			"density":4,"cohesion":6,"move":7.0,"quality":4,"ammo_max":7.0},
			[[6,2,1,-1,-0.5,0,0],[15,1.5,1,-1,-0.5,0.5,0],[22,1,0.5,-0.75,-0.5,0.25,0]]),
		"Ducal Handgunners":shot(crossbow,12,2,1,{
			"density":5,"cohesion":6,"quality":4,"move":6.0,"speed":3.0,"magnitude":2,
			"org_max":3.0,"ammo_max":3.0,"brace":0.2},
			[[4,4,2,0,0,0.5,0],[8,3,1,0,0,0,0],[11,1.5,0.5,-0.5,0,0,0]]),
		"Ducal Lances":base["Heavy Cavalry"].merged({
			"formation":"wedge","soldiers":35,"rank_depth":7,"w":1.35,"d":1.05,"density":6,
			"mass":8.0,"heavy":true,"cohesion":8,"acceleration":1.1,"charge_bonus":4.0,
			"dmg_negligible_org":0.5,"dmg_negligible_mor":0.0,"dmg_losing_org":1.0,"dmg_losing_mor":0.5,
			"stamina":3.0,"move":13.0,"speed":7.0,"turn_cost":3.0,"org_max":4.0,
			"dmg_neutral_org":2.0,"dmg_neutral_mor":1.0,"dmg_winning_org":3.0,
			"dmg_winning_mor":2.0,"dmg_overwhelming_org":4.0,"dmg_overwhelming_mor":3.0},true),
		"Coustilliers":base["Light Cavalry"].merged({
			"soldiers":24,"rank_depth":3,"w":1.6,"d":0.6,"density":4,"mass":5.5,
			"cohesion":4,"move":15.0,"speed":9.0,"turn_cost":1.0,"snap":true,
			"heavy":false,"quality":3,"charge_bonus":1.5,"acceleration":0.75,"org_max":3.0,
			"dmg_negligible_org":0.25,"dmg_negligible_mor":0.0,"dmg_losing_org":0.75,"dmg_losing_mor":0.0,
			"dmg_neutral_org":1.5,"dmg_neutral_mor":0.5,"dmg_winning_org":2.0,"dmg_winning_mor":1.0,
			"dmg_overwhelming_org":2.5,"dmg_overwhelming_mor":1.5},true)
	}
	for roster in [towns,cantons,duchy]:
		for label in roster: roster[label].name = label
	return {TOWNS:towns,CANTONS:cantons,DUCHY:duchy}
