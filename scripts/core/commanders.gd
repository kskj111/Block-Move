extends RefCounted

const Defs = preload("../defs.gd")
const DEFAULTS := {"command_radius":4.0, "rally":1.0, "coordination":1.0, "soothe":1.0,
	"shock_org":0.0, "shock_mor":0.0, "hold":0.0}
const FIELDS := [
	{"t":"header","label":"Command · recovery each turn"},
	{"t":"num","k":"command_radius","label":"Command radius (MU)"},
	{"t":"num","k":"rally","label":"Rally · morale"},
	{"t":"num","k":"coordination","label":"Coordination · org"},
	{"t":"num","k":"soothe","label":"Soothe · stamina"},
	{"t":"header","label":"Attached unit only"},
	{"t":"pair","k":"shock_org","k2":"shock_mor","label":"Shock · org / morale"},
	{"t":"num","k":"hold","label":"Hold · damage blocked"}]


static func change_role(u: Dictionary, entering: bool, ordinary: Dictionary) -> void:
	# Preserve the scenario's normal profile if the GM switches back.
	var profile := {"soldiers":1, "rank_depth":1, "w":0.6, "d":0.6, "formation":"line",
		"move":20.0, "ride_by":0.0, "ride_by_retaliation":0.0, "supply":false}
	for stat in ["org","morale","stamina"]:
		profile[stat] = 1.0
		profile[stat+"_max"] = 1.0
	for key: String in ordinary:
		if key.begins_with("dmg_") or (key.left(3) in ["ms_","ma_","mc_"] and key.right(4) in ["_org","_mor"]):
			profile[key] = 0.0
	if entering:
		var previous := {}
		for key in profile:
			previous[key] = u.get(key,ordinary.get(key,30 if key=="soldiers" else 0))
		for key in ["square_pitch","prior_depth"]:
			if u.has(key): previous[key] = u[key]
			u.erase(key)
		u["ordinary_profile"] = previous
		u.merge(profile,true)
		u.merge(DEFAULTS,true)
	else:
		var saved: Dictionary = u.get("ordinary_profile",{})
		for key in profile:
			u[key] = saved.get(key,ordinary.get(key,30 if key=="soldiers" else 0))
		for key in ["square_pitch","prior_depth"]:
			if saved.has(key): u[key] = saved[key]
		u.erase("ordinary_profile")
		for key in DEFAULTS: u.erase(key)
	u.erase("marker_base")
	u.casualties = 0
	u.magnitude_lost = 0


static func eligible(state: Dictionary, id: int, target: int) -> bool:
	var c: Dictionary = state.units.get(id,{})
	var host: Dictionary = state.units.get(target,{})
	return c.get("role")=="commander" and not host.is_empty() and host.role!="commander" \
		and host.team==c.team and not host.has("commander") and c.morale>0 and host.morale>0


static func source(u: Dictionary) -> Dictionary:
	return u if u.role=="commander" else u.get("commander",{})


static func attach(host: Dictionary, c: Dictionary) -> void:
	host["commander"] = c
	c.pos = host.pos
	c.rot = host.rot
	for stat in ["org","morale","stamina"]:
		host[stat] += c[stat]
		host[stat+"_max"] += c[stat+"_max"]


static func detach(host: Dictionary, position: Vector2) -> Dictionary:
	var c: Dictionary = host.commander
	host.erase("commander")
	c.pos = position
	c.rot = host.rot
	c.momentum = 0.0
	c.run_mu = 0.0
	for stat in ["org","morale","stamina"]:
		var maximum: float = host[stat+"_max"]
		var share := clampf(c[stat+"_max"],0.0,maximum)
		c[stat] = host[stat]*(share/maximum) if maximum>0 else 0.0
		host[stat] -= c[stat]
		host[stat+"_max"] = maximum-share
	return c


# Freeze travel time at issue. Attached officers project from their host.
const SECONDS_PER_MU := 0.5

static func dispatch(state: Dictionary, unit: Dictionary, ppm: float, plan: Dictionary, received: Dictionary) -> void:
	if plan==received or Defs.is_routing(unit): return
	var gap := INF
	var allowance := 0.0
	for provider: Dictionary in state.units.values():
		var officer := source(provider)
		if officer.is_empty() or provider.morale<=0: continue
		if not Defs.allied(state.allies,unit.team,provider.team): continue
		var distance: float = unit.pos.distance_to(provider.pos)/ppm-officer.command_radius
		if distance<=0: return
		if distance<gap or (distance==gap and officer.move>allowance):
			gap = distance
			allowance = officer.move
	if is_finite(gap):
		plan.received = received.duplicate(true)
		plan.delay = gap*SECONDS_PER_MU
		plan.courier_mu = allowance


# Compute each recipient's strongest benefits before anyone rallies.
static func recovery(units: Dictionary, allies: Array, ppm: float) -> Dictionary:
	var gains := {}
	for provider: Dictionary in units.values():
		var c := source(provider)
		if c.is_empty() or provider.morale<=0: continue
		for u: Dictionary in units.values():
			if provider.team!=u.team and not ([provider.team,u.team] in allies or [u.team,provider.team] in allies): continue
			if provider.pos.distance_to(u.pos)>c.command_radius*ppm: continue
			var best: Vector3 = gains.get(u.id,Vector3.ZERO)
			gains[u.id] = best.max(Vector3(c.coordination,c.rally,c.soothe))
	return gains


# Final suggested damage. The GM can still override either component.
static func damage(attacker: Dictionary, defender: Dictionary, org: float, mor: float, split := 1) -> Dictionary:
	var c: Dictionary = attacker.get("commander",{})
	var hold := float(defender.get("commander",{}).get("hold",0.0))
	return {"org":maxf(0,org+c.get("shock_org",0.0)/float(split)-hold),
		"mor":maxf(0,mor+c.get("shock_mor",0.0)/float(split)-hold)}
