extends RefCounted

const Defs = preload("res://scripts/defs.gd")


# A supply wagon is the Role of a block; any other block can also be ticked
# as carrying supplies, which gives it the same radius and surplus.
static func is_wagon(u: Dictionary) -> bool:
	return str(u.get("role", "melee")) == "wagon"


static func is_supplier(u: Dictionary) -> bool:
	return is_wagon(u) or bool(u.get("supply", false))


# Tops blocks up from the suppliers near them at the start of a turn: a block
# within a supplier's supply radius has its ammo refilled to full, and a
# supply block beside a wagon has its own surplus refilled. Every block
# refilled costs that supplier 1 surplus, whatever it received; a supplier
# with nothing left gives nothing. Returns what happened, for the log.
static func run_supply(state: Dictionary) -> Array:
	var units: Dictionary = state["units"]
	var ids: Array = units.keys()
	var out: Array = []
	if ids.size() < 2:
		return out
	# Resolve shortages in board order. Only co-located blocks tie on position.
	ids.sort_custom(func(a: int, b: int) -> bool:
		var pa: Vector2 = units[a]["pos"]
		var pb: Vector2 = units[b]["pos"]
		return a < b if pa == pb else pa < pb
	)
	var ppm := float(state["map"]["w"]) / maxf(float(state["map"]["width_mu"]), 0.001)
	var allies: Array = state.get("allies", [])
	# All wagons distribute first, including combined ammo and surplus
	# refills at a single cost. Newly stocked carriers can then supply others.
	var wagons: Array = []
	var carriers: Array = []
	for uid: int in ids:
		if is_wagon(units[uid]):
			wagons.append(uid)
		elif is_supplier(units[uid]):
			carriers.append(uid)
	for sid: int in wagons + carriers:
		var s: Dictionary = units[sid]
		var radius := float(s.get("supply_radius", 0.0)) * ppm
		if radius <= 0.0:
			continue
		for uid: int in ids:
			if uid == sid:
				continue
			var left := float(s.get("surplus", 0.0))
			if left <= 0.0:
				break
			var u: Dictionary = units[uid]
			# A wagon feeds its friends, not the enemy.
			if not Defs.allied(allies, s["team"], u["team"]):
				continue
			if s["pos"].distance_to(u["pos"]) > radius:
				continue
			var want_ammo: bool = u["role"] == "missile" and float(u.get("ammo", 0.0)) < float(u.get("ammo_max", 0.0))
			# Only a wagon refills a supply block's own surplus.
			var want_sup: bool = is_wagon(s) and not is_wagon(u) \
				and bool(u.get("supply", false)) and float(u.get("surplus", 0.0)) < float(u.get("surplus_max", 0.0))
			if not want_ammo and not want_sup:
				continue
			var got := 0.0
			if want_ammo:
				got = float(u["ammo_max"]) - float(u["ammo"])
				u["ammo"] = float(u["ammo_max"])
			if want_sup:
				u["surplus"] = float(u["surplus_max"])
			s["surplus"] = maxf(0.0, left - 1.0)
			out.append({"w": sid, "u": uid, "ammo": got, "refilled": want_sup, "left": float(s["surplus"])})
	return out
