extends RefCounted

const Defs = preload("res://scripts/defs.gd")
const Geometry = preload("res://scripts/simulation/geometry.gd")
const Types = preload("res://scripts/simulation/sim_types.gd")
const Terrain = preload("res://scripts/simulation/terrain_effects.gd")
const Shooting = preload("res://scripts/simulation/shooting.gd")
const Melee = preload("res://scripts/simulation/melee.gd")
const Movement = preload("res://scripts/simulation/movement.gd")
const Charge = preload("res://scripts/simulation/charge.gd")
const World = Types.World
const Mover = Types.Mover
const MoveCtx = Types.MoveCtx


const DT := Movement.DT
const MAX_TIME := Movement.MAX_TIME

# Playback runs behind the simulation. Save the mutable fields at the start
# of each segment so a manual pause can replay just that segment to its clock.
const MOTION_FIELDS := ["pos", "rot", "si", "stage", "budget", "stam", "broke",
	"moved", "moved_fwd", "height", "stopped_by", "skip_turn", "ti", "halted",
	"done", "blocked", "dirty", "last_t", "last_pos", "last_rot", "fired"]


# Starts a turn movement simulation that can pause at breakthroughs and resume
# from the exact timestamp without re-running from t = 0.
static func start_move(state: Dictionary) -> MoveCtx:
	var ctx := MoveCtx.new()
	ctx.wd = Terrain.make_world(state)
	ctx.orders = state["orders"]
	ctx.fought = state.get("fought", {})
	var ids: Array = state["units"].keys()
	ids.sort()
	for uid: int in ids:
		var u: Dictionary = state["units"][uid]
		var m: Mover
		if Defs.is_routing(u):
			if state.get("stopped", {}).has(uid):
				m = Movement.make_mover(ctx.wd, u, [])
			else:
				m = Movement.make_rout_mover(ctx.wd, state["units"], u)
		elif Geometry.is_square(u):
			m = Movement.make_mover(ctx.wd, u, [])
		else:
			var o: Dictionary = ctx.orders.get(uid, {})
			var steps: Array = o.get("steps", [])
			m = Movement.make_mover(ctx.wd, u, steps)
		ctx.movers.append(m)
		ctx.by_id[uid] = m
	ctx.overlapped = Movement._overlapping_pairs(ctx.movers)
	for m: Mover in ctx.movers:
		var order: Dictionary = ctx.orders.get(m.id, {})
		if order.has("charge"):
			Charge.assign(ctx, m, state, order["charge"])
	ctx.clusters = Movement.make_clusters(ctx.movers, state.get("welds", []))
	Shooting._missile_tick(ctx.wd, ctx.movers, ctx.by_id, ctx.orders, ctx.hits, ctx.shots, 0.0, true)
	return ctx


# Check live poses without changing the authoritative board during simulation.
# A moving wedge gets its breakthrough ruling before its contact is scored.
static func _new_contacts(ctx: MoveCtx) -> Dictionary:
	var contacts := {}
	var poses := {}
	var sorted := ctx.movers.duplicate()
	sorted.sort_custom(func(a: Mover, b: Mover) -> bool: return a.pos.x - a.rad < b.pos.x - b.rad)
	for i in sorted.size():
		var a: Mover = sorted[i]
		for j in range(i + 1, sorted.size()):
			var b: Mover = sorted[j]
			if b.pos.x - b.rad > a.pos.x + a.rad + a.d * 0.5:
				break
			var reach := a.rad + b.rad + minf(a.d, b.d) * 0.5
			if a.pos.distance_squared_to(b.pos) > reach * reach or Types.friends(ctx.wd, a, b):
				continue
			var key := Movement._pair_key(a.id, b.id)
			if ctx.fought.has(key):
				continue
			if ctx.wd.asks and (_awaiting_wedge(ctx, a, b) or _awaiting_wedge(ctx, b, a)):
				continue
			for m: Mover in [a, b]:
				if not poses.has(m.id):
					poses[m.id] = {"pos": m.pos, "rot": m.rot, "w": m.u["w"], "d": m.u["d"], "formation": m.u.get("formation", "line")}
			if not Melee._pair_fight(ctx.wd, poses[a.id], poses[b.id]).is_empty():
				contacts[key] = true
	return contacts


static func _awaiting_wedge(ctx: MoveCtx, a: Mover, b: Mover) -> bool:
	return Geometry.is_wedge(a.u) and not a.done and not a.halted and not a.rout and not ctx.wd.rulings.has(Movement._break_key(a.id, b.id))


static func checkpoint(ctx: MoveCtx) -> Dictionary:
	var saved := {}
	for m: Mover in ctx.movers:
		var data := {"paid": m.paid.duplicate(), "marks": m.marks.duplicate(), "frames": m.frames.duplicate()}
		if m.charge >= 0:
			data.merge({"steps":m.steps, "charge":m.charge, "charge_goal":m.charge_goal})
		for field: String in MOTION_FIELDS:
			data[field] = m.get(field)
		saved[m.id] = data
	return {"movers": saved, "t": ctx.t, "tick": ctx.tick, "found": ctx.found.duplicate(),
		"hits": ctx.hits.duplicate(true), "shots": ctx.shots.duplicate()}


static func rewind_to(ctx: MoveCtx, saved: Dictionary, elapsed: float) -> void:
	ctx.t = saved["t"]
	ctx.tick = saved["tick"]
	ctx.found = saved["found"]
	ctx.hits = saved["hits"]
	ctx.shots = saved["shots"]
	for m: Mover in ctx.movers:
		var data: Dictionary = saved["movers"][m.id]
		for field: String in data:
			m.set(field, data[field])
		m.u["pos"] = m.pos
		m.u["rot"] = m.rot
	step_move(ctx, true, elapsed)
	for m: Mover in ctx.movers:
		m.u["pos"] = m.pos
		m.u["rot"] = m.rot
		if m.dirty:
			Movement._record(m, ctx.t)


# Live turns interrupt at the first legal volley. Offline previews can finish without rulings.
static func step_move(ctx: MoveCtx, interruptible := false, stop_at := INF) -> Dictionary:
	ctx.wd.held_up = false
	ctx.wd.attempts = {}
	var n := ctx.movers.size()
	while ctx.t < MAX_TIME:
		if ctx.t + DT > stop_at + 0.000001:
			return {}
		var active := false
		for m: Mover in ctx.movers:
			m.acted = false
			if m.charge >= 0 and not m.done and not m.halted and ctx.tick % 6 == 0:
				Charge.refresh(ctx, m)
			m.progressed = false
			m.pre_pos = m.pos
			m.pre_rot = m.rot
			m.pre_moved = m.moved
			m.pre_moved_fwd = m.moved_fwd
			m.pre_stam = m.stam
			if not m.done and not m.halted:
				active = true
		if not active and not ctx.idle_rulings:
			break
		if interruptible and ctx.wd.asks:
			if ctx.hits.is_empty():
				Shooting._missile_tick(ctx.wd, ctx.movers, ctx.by_id, ctx.orders, ctx.hits, ctx.shots, ctx.t, true)
			if not ctx.hits.is_empty():
				var volley := Shooting._build_missile_report(ctx)
				for sid: int in ctx.hits:
					# Preserve the fire order for sight checks and future turns.
					ctx.by_id[sid].fired = true
				ctx.hits.clear()
				for mover: Mover in ctx.movers:
					if mover.dirty:
						Movement._record(mover, ctx.t)
				var paused := _collect(ctx.movers)
				paused.merge({"fire_pause": true, "duration": ctx.t, "shots": ctx.shots,
					"missile": volley, "attempts": {}})
				return paused
		if interruptible:
			var contacts := _new_contacts(ctx)
			if not contacts.is_empty():
				for mover: Mover in ctx.movers:
					if mover.dirty:
						Movement._record(mover, ctx.t)
				var pause := _collect(ctx.movers)
				pause.merge({"contacts": contacts, "duration": ctx.t, "shots": ctx.shots, "attempts": {}})
				return pause
		if not active:
			break
		for i in n:
			var m: Mover = ctx.movers[i if ctx.tick % 2 == 0 else n - 1 - i]
			if not m.acted:
				Movement._act(m, ctx.wd, ctx.movers)
		if not ctx.clusters.is_empty():
			Movement.hold_clusters(ctx.clusters, ctx.wd, ctx.movers)
		ctx.t += DT
		ctx.tick += 1
		var any := false
		for m: Mover in ctx.movers:
			if m.progressed:
				any = true
			if m.dirty and (ctx.tick % 2 == 0 or not m.progressed):
				Movement._record(m, ctx.t)
		_note_pass_throughs(ctx.wd, ctx.movers, ctx.found)
		if ctx.wd.held_up:
			for m: Mover in ctx.movers:
				if m.dirty:
					Movement._record(m, ctx.t)
			var mid_col := _collect(ctx.movers)
			return {"held": true, "frames": mid_col["frames"], "final": mid_col["final"],
				"duration": ctx.t, "shots": ctx.shots, "missile": [],
				"leftover": _leftover(ctx.movers), "overruns": ctx.found.values(),
				"attempts": ctx.wd.attempts}
		if not interruptible and ctx.wd.asks and ctx.tick % 3 == 0:
			Shooting._missile_tick(ctx.wd, ctx.movers, ctx.by_id, ctx.orders, ctx.hits, ctx.shots, ctx.t, ctx.tick % 15 == 0)
		if not any:
			break

	if is_finite(stop_at):
		return {}
	var leftover := _leftover(ctx.movers)
	# Blocks that cannot shoot on the move now take their shots from where they ended.
	ctx.t = Movement._finish(ctx.wd, ctx.movers, ctx.overlapped, ctx.t)
	Shooting._missile_tick(ctx.wd, ctx.movers, ctx.by_id, ctx.orders, ctx.hits, ctx.shots, ctx.t, true)
	var collected := _collect(ctx.movers)
	var report := Shooting._build_missile_report(ctx)
	return {"held": false, "frames": collected["frames"], "final": collected["final"],
		"duration": ctx.t, "shots": ctx.shots, "missile": report,
		"leftover": leftover, "overruns": ctx.found.values(), "attempts": {}}


static func run(state: Dictionary) -> Dictionary:
	return step_move(start_move(state))


# The movement that follows the fighting: blocks that broke this turn flee at
# once, and blocks whose orders were cut short carry on with what was left.
static func start_pursuit(state: Dictionary, leftover: Dictionary, fled: Dictionary) -> MoveCtx:
	var wd := Terrain.make_world(state)
	# A follow-through is not the ordered movement, so a wedge meeting a block
	# here is not put to the Game Master: it either has a ruling already or it
	# is stopped like any other block.
	wd.asks = false
	var movers: Array = []
	var ids: Array = state["units"].keys()
	ids.sort()
	for uid: int in ids:
		var u: Dictionary = state["units"][uid]
		var m: Mover
		if Defs.is_routing(u):
			# Blocks that already ran this turn stay put.
			m = Movement.make_mover(wd, u, []) if fled.has(uid) else Movement.make_rout_mover(wd, state["units"], u)
		elif leftover.has(uid):
			m = Movement.make_mover(wd, u, leftover[uid]["steps"])
			m.budget = float(leftover[uid]["budget"])
			m.charge = leftover[uid].get("charge", -1)
			m.charge_goal = leftover[uid].get("charge_goal", Vector2.INF)
		else:
			m = Movement.make_mover(wd, u, [])
		movers.append(m)
	var ctx := MoveCtx.new()
	ctx.wd = wd
	ctx.movers = movers
	ctx.fought = state.get("fought", {})
	for m: Mover in movers:
		ctx.by_id[m.id] = m
	ctx.overlapped = Movement._overlapping_pairs(movers)
	ctx.clusters = Movement.make_clusters(movers, state.get("welds", []))
	return ctx


static func step_pursuit(ctx: MoveCtx, state: Dictionary, interruptible := true) -> Dictionary:
	var result := step_move(ctx, interruptible)
	result["moved"] = result.has("contacts")
	for m: Mover in ctx.movers:
		var start: Dictionary = state["units"][m.id]
		if m.pos.distance_to(start["pos"]) > 0.5 or absf(angle_difference(m.rot, float(start["rot"]))) > 0.01:
			result["moved"] = true
	return result


static func run_pursuit(state: Dictionary, leftover: Dictionary, fled: Dictionary) -> Dictionary:
	return step_pursuit(start_pursuit(state, leftover, fled), state, false)


# What each block still had to do when it stopped, if it could do it later.
static func _leftover(movers: Array) -> Dictionary:
	var out := {}
	for m: Mover in movers:
		if m.rout or Defs.is_routing(m.u) or m.blocked:
			continue
		if m.si >= m.steps.size() or m.budget < 0.02:
			continue
		out[m.id] = {"steps": m.steps.slice(m.si), "budget": m.budget}
		if m.charge >= 0:
			out[m.id].merge({"charge":m.charge, "charge_goal":m.charge_goal})
	return out


static func _collect(movers: Array) -> Dictionary:
	var frames := {}
	var final := {}
	for m: Mover in movers:
		frames[m.id] = m.frames
		final[m.id] = {"pos": m.pos, "rot": wrapf(m.rot, -PI, PI), "stam": m.stam, "halted": m.halted,
			"moved": m.moved, "moved_fwd": m.moved_fwd, "broke": m.broke,
			"stopped": m.halted or m.blocked or m.stopped_by != null}
	return {"frames": frames, "final": final}


# Fights that happen on the way through a block rather than by stopping against
# it: cavalry riding down a routed block, and a wedge punching clean through one
# it has pierced. The face struck is read exactly as it is for a wedge that
# stops, so a wedge that goes in at the rear strikes the rear as it passes.
static func _note_pass_throughs(wd: World, movers: Array, found: Dictionary) -> void:
	for m: Mover in movers:
		var by := ""
		if Movement._can_overrun(m):
			by = "cavalry"
		elif Geometry.is_wedge(m.u) and not m.rout and not Defs.is_routing(m.u):
			by = "wedge"
		else:
			continue
		for o: Mover in movers:
			if Types.friends(wd, o, m):
				continue
			if by == "cavalry" and not Defs.is_routing(o.u):
				continue
			var key := Movement._pair_key(m.id, o.id)
			if found.has(key):
				continue
			var rr := m.rad + o.rad
			if m.pos.distance_squared_to(o.pos) > rr * rr:
				continue
			var da := {"pos": m.pos, "rot": m.rot, "w": float(m.u["w"]), "d": float(m.u["d"]), "formation": m.u.get("formation", "line")}
			var db := {"pos": o.pos, "rot": o.rot, "w": float(o.u["w"]), "d": float(o.u["d"]), "formation": o.u.get("formation", "line")}
			var f := Melee._pair_fight(wd, da, db)
			if f.is_empty():
				continue
			var a_attacks := bool(f["a_attacks"])
			found[key] = {
				"a": m.id if a_attacks else o.id,
				"b": o.id if a_attacks else m.id,
				"mutual": bool(f["mutual"]),
				"kind": String(f["kind"]),
				"by": by,
			}
