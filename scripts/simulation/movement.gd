extends RefCounted

const Defs = preload("res://scripts/defs.gd")
const Geometry = preload("res://scripts/simulation/geometry.gd")
const Types = preload("res://scripts/simulation/sim_types.gd")
const Formation = preload("formation.gd")
const Terrain = preload("res://scripts/simulation/terrain_effects.gd")
const Charge = preload("res://scripts/simulation/charge.gd")
const Planner = preload("res://scripts/simulation/route_planner.gd")
const World = Types.World
const Mover = Types.Mover
const Cluster = Types.Cluster


const DT := 1.0 / 30.0
const RUSH_SPEED := 1.5
const MAX_TIME := 240.0
const OVERLAP_EPS := Geometry.OVERLAP_EPS

# Friendly blocks closer than this (in MU) count as locked together, and may
# swing through one another while turning on the spot.
const LINK_GAP := 0.75
const SETTLE_TIME := 0.5
const SETTLE_PASSES := 12

# How far units may overlap while moving, in MU. A little slack at the edges
# keeps tight formations from jamming; they can never work further in.
const FRIEND_SLACK := 0.5
const SLACK_EPS := 0.001
# A move shorter than this (in pixels) is a block grinding against something
# rather than getting anywhere, so it does not count as progress.
const CREEP_EPS := 0.05

# How far a blocked routing block shoves the block in its way, in MU. Small
# enough that it cannot get through in one turn, but it grinds out room to
# escape over several turns.
const ROUT_SHOVE := 0.5

const HIT_NONE := 0
const HIT_UNIT := 1
const HIT_TERRAIN := 2


static func make_mover(wd: World, u: Dictionary, steps: Array) -> Mover:
	var m := Mover.new()
	m.id = int(u["id"])
	m.u = u
	# Hold pace through pauses and replots. Terrain costs are committed
	# at phase end, so only the next phase sees the reduced stamina.
	m.pace = Defs.stamina_factor(u)
	m.team = u["team"]
	m.pos = u["pos"]
	m.rot = float(u["rot"])
	var fp := Geometry.span(u)
	m.w = fp.x * wd.ppm
	m.d = fp.y * wd.ppm
	m.rad = 0.5 * sqrt(m.w * m.w + m.d * m.d) + 1.0
	m.steps = Formation.direct_orders(steps)
	if u.has("garrison"):
		for cell in u.garrison.cells:
			if cell.zone>=0 and cell.zone not in m.leaving: m.leaving.append(cell.zone)
	m.access = m.leaving.duplicate()
	m.ti = Terrain.terrain_info(wd, m.pos, u)
	m.height = float(m.ti["h"])
	m.done = steps.is_empty()
	m.last_pos = m.pos
	m.last_rot = m.rot
	m.frames = PackedFloat32Array([0.0, m.pos.x, m.pos.y, m.rot])
	return m


static func _can_overrun(m: Mover) -> bool:
	return m.u["branch"] == "cavalry" and not m.rout and not Defs.is_routing(m.u)


static func _linked(m: Mover, o: Mover, ppm: float) -> bool:
	var tol := LINK_GAP * ppm
	return Geometry.obb_overlap(m.pos, m.rot, m.w + tol * 2.0, m.d + tol * 2.0, o.pos, o.rot, o.w, o.d)


# True when two blocks are touching: their boxes overlap, or come within the
# link gap, so a packed formation counts as one mass.
static func touching(wd: World, a: Dictionary, b: Dictionary) -> bool:
	var tol := LINK_GAP * wd.ppm
	var fa := Geometry.span(a)
	var fb := Geometry.span(b)
	return Geometry.obb_overlap(
		a["pos"], float(a["rot"]), fa.x * wd.ppm + tol * 2.0, fa.y * wd.ppm + tol * 2.0,
		b["pos"], float(b["rot"]), fb.x * wd.ppm, fb.y * wd.ppm)


# True when the given blocks form one connected mass, each touching another.
static func all_touching(wd: World, units: Dictionary, ids: Array) -> bool:
	if ids.size() < 2:
		return false
	for uid: int in ids:
		if not units.has(uid):
			return false
	var seen := {ids[0]: true}
	var queue: Array = [ids[0]]
	while not queue.is_empty():
		var uid: int = queue.pop_front()
		for other: int in ids:
			if seen.has(other):
				continue
			if touching(wd, units[uid], units[other]):
				seen[other] = true
				queue.append(other)
	return seen.size() == ids.size()


# How far a block of m's size, placed at pos and facing rot, reaches into o.
static func _depth_into(m: Mover, pos: Vector2, rot: float, o: Mover) -> float:
	var dv := o.pos - pos
	var depth := INF
	for ax: Vector2 in [Geometry.fwd(rot), Geometry.side(rot), Geometry.fwd(o.rot), Geometry.side(o.rot)]:
		var ra := absf(ax.dot(Geometry.fwd(rot))) * m.d * 0.5 + absf(ax.dot(Geometry.side(rot))) * m.w * 0.5
		var rb := absf(ax.dot(Geometry.fwd(o.rot))) * o.d * 0.5 + absf(ax.dot(Geometry.side(o.rot))) * o.w * 0.5
		depth = minf(depth, ra + rb - absf(dv.dot(ax)))
	return maxf(depth, 0.0)


# A block may overlap an ally by a little at the edges, or keep (or ease) an
# overlap it already has, but it may never push further in. That is enough
# slack for a tight formation to jostle through a move or a turn against a
# neighbour without jamming, and never enough to walk through a friend.
static func _leeway(m: Mover, pos: Vector2, rot: float, o: Mover, ppm: float) -> bool:
	var depth := _depth_into(m, pos, rot, o)
	# Forced routs have their own shove and settlement distances.
	var slack := 0.25 if m.rout else FRIEND_SLACK
	if depth <= slack * ppm + OVERLAP_EPS:
		return true
	return depth <= _depth_into(m, m.pos, m.rot, o) + SLACK_EPS


# Project onto the axis across the path. A straight run must clear the
# enemy's interior for its entire length, even at the first corner contact.
static func skims(m: Mover, o: Mover, ppm: float) -> bool:
	if m.done or m.halted or m.rout or m.charge == o.id or Defs.is_routing(o.u) or m.si >= m.steps.size():
		return false
	var leg: Dictionary = m.via[0] if not m.via.is_empty() else m.steps[m.si]
	var to: Vector2 = leg["p"] - m.pos
	if to.is_zero_approx() or m.stage == 2:
		return false
	var axis := to.normalized().orthogonal()
	if absf(axis.dot(Geometry.fwd(m.rot))) > 0.001:
		return false
	var half := (absf(axis.dot(Geometry.fwd(o.rot))) * o.d + absf(axis.dot(Geometry.side(o.rot))) * o.w) * 0.5
	var margin := minf(FRIEND_SLACK * ppm, minf(half, m.w * 0.5))
	return absf(axis.dot(o.pos - m.pos)) >= half + m.w * 0.5 - margin - OVERLAP_EPS


# A breakthrough starts at the point, never at a sloping edge or the base.
static func _wedge_may_enter(m: Mover, pos: Vector2, rot: float, o: Mover) -> bool:
	var point := pos + Geometry.fwd(rot) * (m.d * 0.5)
	return Geometry.point_in_shape(point, o.pos, o.rot, o.w, o.d, o.u)


static func _infantry_holds_front(m: Mover, pos: Vector2, rot: float, o: Mover) -> bool:
	if o.u["branch"] != "infantry" or o.budget < 0.5 - 0.000001:
		return false
	var heading := Geometry.fwd(rot)
	var tip := pos + heading * (m.d * 0.5)
	return Geometry.entry_face(tip, heading, o.pos, o.rot, o.w, o.d, o.u) == "front"


static func _break_key(a: int, b: int) -> String:
	return "%d:%d" % [a, b]


# How hard a block is to shift: its density, doubled when it is heavy and the
# other side is light, plus what is left of its stamina, organization and
# morale.
static func breakthrough_weight(u: Dictionary, other: Dictionary, doubled := false) -> float:
	var den := float(u.get("density", 0.0))
	if bool(u.get("heavy", false)) and not bool(other.get("heavy", false)):
		den *= 2.0
	var total := den + float(u["stamina"]) + float(u["org"]) + float(u["morale"])
	return total * (2.0 if doubled else 1.0)


# What breaking through a block costs the wedge: one MU for every point the
# block has over it, so a fresh dense block can bog a wedge right down.
static func breakthrough_cost(wedge: Dictionary, foe: Dictionary, doubled := false) -> float:
	return maxf(0.0, breakthrough_weight(foe, wedge, doubled) - breakthrough_weight(wedge, foe))


# "rotating" is true for a turn on the spot, where a block packed against its
# friends is let through them so the whole block can turn together.
static func _hit(m: Mover, pos: Vector2, rot: float, wd: World, others: Array, rotating: bool = false) -> int:
	wd.hit_other = null
	var mw := Geometry.is_wedge(m.u)
	if not Geometry._shape_in_rect(wd.rect, pos, rot, m.w, m.d, mw) and Geometry._shape_in_rect(wd.rect, m.pos, m.rot, m.w, m.d, mw):
		return HIT_TERRAIN
	if Terrain.hits_impassable(wd, pos, rot, m.w, m.d, mw,m.access) and not Terrain.hits_impassable(wd, m.pos, m.rot, m.w, m.d, mw,m.access):
		return HIT_TERRAIN
	var friend: Mover = null
	for o: Mover in others:
		if o == m:
			continue
		var rr := m.rad + o.rad
		if pos.distance_squared_to(o.pos) > rr * rr:
			continue
		if rotating and Types.friends(wd, o, m) and _linked(m, o, wd.ppm):
			continue
		# Cavalry rides through routed enemies instead of stopping against them.
		if not Types.friends(wd, o, m) and _can_overrun(m) and Defs.is_routing(o.u):
			continue
		var ow := Geometry.is_wedge(o.u)
		if not Geometry._shapes_overlap(pos, rot, m.w, m.d, mw, o.pos, o.rot, o.w, o.d, ow):
			continue
		if Types.friends(wd, o, m) and _leeway(m, pos, rot, o, wd.ppm):
			continue
		if not rotating and not Types.friends(wd, o, m) and skims(m, o, wd.ppm):
			continue
		# A wedge drives into the block in front of it. Ruled through, it passes
		# right through and out the far side, paying for it in movement; ruled
		# against, it is stopped like any other block. With nothing ruled on it
		# yet, a genuine drive into the block is noted and the whole movement
		# stops there so the Game Master can be asked. A wedge that is running
		# away is just a fleeing mass, so it is stopped like any other block.
		if not Types.friends(wd, o, m) and mw and not m.rout and not Defs.is_routing(m.u):
			var key := _break_key(m.id, o.id)
			var ruling := String(wd.rulings.get(key, ""))
			if ruling == "stop":
				wd.hit_other = o
				return HIT_UNIT
			if ruling == "through":
				if not m.paid.has(key):
					m.paid[key] = true
					var cost := float(wd.preset_costs.get(key, breakthrough_cost(m.u, o.u, _infantry_holds_front(m, pos, rot, o))))
					if cost > 0.0:
						m.budget = maxf(m.budget - cost / maxf(m.allowance(), 0.001), 0.0)
						m.broke += cost
				continue
			# Allow an already-overlapping wedge to pull out without stalling.
			if Geometry._shapes_overlap(m.pos, m.rot, m.w, m.d, mw, o.pos, o.rot, o.w, o.d, ow) \
					and _depth_into(m, pos, rot, o) < _depth_into(m, m.pos, m.rot, o) - SLACK_EPS:
				continue
			if not rotating and (pos - m.pos).dot(Geometry.fwd(rot)) > 0.0 and _wedge_may_enter(m, pos, rot, o) and wd.asks:
				wd.attempts[key] = {"a": m.id, "b": o.id, "doubled": _infantry_holds_front(m, pos, rot, o)}
				wd.held_up = true
				continue
		# Units that already overlap (placed that way by the GM) may separate.
		if not Types.friends(wd, o, m) and not mw and Geometry._shapes_overlap(m.pos, m.rot, m.w, m.d, mw, o.pos, o.rot, o.w, o.d, ow) and _depth_into(m, pos, rot, o) <= _depth_into(m, m.pos, m.rot, o) + SLACK_EPS:
			continue
		if not Types.friends(wd, o, m):
			wd.hit_other = o
			return HIT_UNIT
		if friend == null:
			friend = o
	if friend != null:
		wd.hit_other = friend
		return HIT_UNIT
	return HIT_NONE


# Returns how much of the attempted change is possible (0..1) and leaves the
# reason for any shortfall in wd.hit_kind / wd.hit_other.
static func _resolve(m: Mover, to_pos: Vector2, to_rot: float, wd: World, others: Array, rotating: bool = false) -> float:
	var kind := _hit(m, to_pos, to_rot, wd, others, rotating)
	if kind == HIT_UNIT:
		var o: Mover = wd.hit_other
		# Let the other unit take its own step first, so a unit that is
		# pulling away is not pinned just because it is processed later.
		if not o.acted and not o.acting:
			_act(o, wd, others)
			# If o halted m during its recursive step, stop immediately instead
			# of moving m on after it was marked halted.
			if m.halted or m.done:
				wd.hit_kind = HIT_UNIT
				wd.hit_other = o
				return 0.0
			kind = _hit(m, to_pos, to_rot, wd, others, rotating)
	if kind == HIT_NONE:
		wd.hit_kind = HIT_NONE
		wd.hit_other = null
		return 1.0
	var last_kind := kind
	var last_other: Mover = wd.hit_other
	var lo := 0.0
	var hi := 1.0
	# Four halvings put the stop within a sixteenth of one tick's step, which
	# is a small fraction of a pixel. More than that is wasted work.
	for i in 4:
		var mid := (lo + hi) * 0.5
		var k := _hit(m, m.pos.lerp(to_pos, mid), lerp_angle(m.rot, to_rot, mid), wd, others, rotating)
		if k == HIT_NONE:
			lo = mid
		else:
			hi = mid
			last_kind = k
			last_other = wd.hit_other
	wd.hit_kind = last_kind
	wd.hit_other = last_other
	return lo


static func _blocked(m: Mover, wd: World) -> float:
	if wd.hit_kind == HIT_TERRAIN:
		m.blocked = true
		m.done = true
	elif wd.hit_kind == HIT_UNIT:
		var o: Mover = wd.hit_other
		m.stopped_by = o
		if not Types.friends(wd, o, m):
			m.halted = true
			# Cavalry is not stopped by a routed block that runs into it.
			if not (_can_overrun(o) and Defs.is_routing(m.u)):
				o.halted = true
		elif o.done or o.halted or o.blocked or o.stopped_by == m:
			# Waiting on a friend only helps while that friend might still
			# move. Once it has finished, or the two are wedged on each
			# other, going on trying just burns the rest of the phase - which
			# is what made a block jostle against a neighbour for seconds.
			m.done = true
	return -1.0


# Both _turn and _move return the time they used, or -1 when the unit can
# do nothing more this tick.
static func _turn(m: Mover, want: float, time_left: float, wd: World, others: Array) -> float:
	var diff := angle_difference(m.rot, want)
	var rem := absf(diff)
	if rem < 1e-4:
		m.rot = want
		return 0.0
	var tspeed := deg_to_rad(float(m.u["turn_speed"]))
	if tspeed <= 0.0:
		m.done = true
		return -1.0
	var cost_per_rad := 0.0
	var tc := float(m.u["turn_cost"])
	if tc > 0.0:
		var mv := m.allowance()
		if mv <= 0.0:
			m.done = true
			return -1.0
		cost_per_rad = (tc / mv) / (PI * 0.5)
	var step := minf(rem, tspeed * time_left)
	if cost_per_rad > 0.0 and not m.chasing:
		var afford := m.budget / cost_per_rad
		if afford < 1e-4:
			m.done = true
			return -1.0
		step = minf(step, afford)
	var full := step >= rem - 1e-9
	var new_rot := want if full else m.rot + signf(diff) * step
	var frac := _resolve(m, m.pos, new_rot, wd, others, true)
	if frac > 0.0:
		m.rot = new_rot if frac >= 1.0 else m.rot + signf(diff) * step * frac
		m.budget = maxf(m.budget - step * frac * cost_per_rad, 0.0)
		m.progressed = true
		m.dirty = true
	if wd.hit_kind == HIT_NONE:
		return step / tspeed
	# A routing block that has no room to finish turning runs anyway.
	if m.rout and wd.hit_kind == HIT_UNIT:
		m.skip_turn = true
		return 0.0
	return _blocked(m, wd)


static func _move(m: Mover, target: Vector2, back: bool, time_left: float, wd: World, others: Array) -> float:
	var to := target - m.pos
	var rem := to.length()
	if rem < 1e-4:
		m.pos = target
		return 0.0
	var dir := to / rem
	var mult := 1.0 - float(m.ti["pen"])
	if _can_overrun(m):
		for o: Mover in others:
			if m == o or m.pos.distance_squared_to(o.pos) > (m.rad + o.rad) ** 2:
				continue
			if Geometry._shapes_overlap(m.pos, m.rot, m.w, m.d, Geometry.is_wedge(m.u),
					o.pos, o.rot, o.w, o.d, Geometry.is_wedge(o.u)):
				mult *= 1.0 - clampf(float(m.u.get("pass_penalty", 40.0)) / 100.0, 0.0, 1.0)
				break
	var spd := m.speed(back) * wd.ppm
	if m.si<m.steps.size() and m.steps[m.si].get("rush",false): spd *= RUSH_SPEED
	var allow := m.allowance(back) * wd.ppm
	if spd <= 0.0 or allow <= 0.0:
		m.done = true
		return -1.0
	# Keep spending the ordinary budget down to zero. The exemption only
	# exists while following a contacted target, never in saved MU.
	var afford := rem if m.chasing else m.budget * allow * mult
	if afford < 0.01:
		m.done = true
		return -1.0
	var step := minf(minf(rem, spd * mult * time_left), afford)
	var full := step >= rem - 1e-6
	var np := target if full else m.pos + dir * step
	# The guide controls elapsed time and MU. Actual runners collide individually.
	var independent := m.rushing() or (m.rout and m.acting and others.is_empty() and m.u.has("soldiers"))
	wd.hit_kind = HIT_NONE
	var frac := 1.0 if independent else _resolve(m, np, m.rot, wd, others)
	if frac > 0.0:
		var moved := step * frac
		m.pos = np if frac >= 1.0 else m.pos + dir * moved
		m.budget = maxf(m.budget - moved / (allow * mult), 0.0)
		m.moved += moved / wd.ppm
		if not back and not m.rout:
			m.moved_fwd += moved / wd.ppm
		m.stam += (moved / wd.ppm) * float(m.ti["stam"])
		m.ti = Terrain.terrain_info(wd, m.pos, m.u)
		var h := float(m.ti["h"])
		if h > m.height:
			m.stam += float(m.ti["climb"])
		m.height = h
		# Grinding against a neighbour a tiny fraction of a pixel at a time keeps
		# the movement phase running long after everyone has really stopped.
		# Scale the threshold down for legitimately slow full-speed steps.
		var eps := minf(CREEP_EPS, maxf(step * 0.5, 1e-4))
		if moved > eps:
			m.progressed = true
		m.dirty = true
	if wd.hit_kind == HIT_NONE:
		return step / (spd * mult)
	return _blocked(m, wd)


static func _next_step(m: Mover) -> void:
	m.marks.append([m.pos, m.rot])
	m.mark_back.append(m.steps[m.si]["back"])
	m.si += 1
	m.stage = 0
	m.skip_turn = false


# Detours are temporary. Never rewrite the player's checkpoint list.
static func _plan_leg(wd: World, m: Mover, target: Vector2, back: bool) -> void:
	m.planned_step = m.si
	m.via = []
	if m.rout or m.charge >= 0 or m.preview_charge or m.pos.distance_to(target) < 0.01:
		return
	if not m.acting:
		m.route_blocks = Charge.preview_blocks(wd,m,wd.units,m.steps[m.si].get("assault",-1))
	var optional: bool = not m.route_blocks.is_empty() or m.u.get("avoid_difficult", false)
	if not m.rushing() and not optional and (wd.imp.is_empty() or not m.u.get("avoid_impassable", true)):
		return
	if m.u["back_speed" if back else "speed"] <= 0 or m.u["back" if back else "move"] <= 0:
		return
	var probe := Planner.runner(m,m.pos,Formation.layout(m.u,wd.ppm).r) if m.rushing() else m
	var path := Planner.route(wd, probe, target, m.route_blocks, false, back)
	if path.is_empty():
		# Route around an obstructed intermediate point to the next one.
		if not m.rushing() and m.si + 1 < m.steps.size() and not m.steps[m.si+1].has("brace_order"):
			m.si += 1
			m.detoured = true
			return
		var stop := Planner.approach(wd, probe, target, m.route_blocks, back)
		m.partial_route = true
		if stop.distance_to(m.pos) < 0.01:
			m.waiting_route = true
			m.done = true
		else:
			m.via.append({"p":stop, "back":back})
		return
	for i in range(path.size() - 1):
		m.via.append({"p":path[i]["p"], "back":back or path[i]["back"]})
	if not m.via.is_empty():
		m.detoured = true


# Each order step is: turn towards the checkpoint, travel to it, then
# optionally turn to a final facing.
static func advance(m: Mover, dt: float, wd: World, others: Array) -> void:
	if m.done or m.halted:
		return
	var time_left := dt
	var initial_step := m.si
	var guard := 0
	while time_left > 1e-6 and not m.done and not m.halted and guard < 16:
		guard += 1
		if m.si >= m.steps.size():
			m.done = true
			break
		var st: Dictionary = m.steps[m.si]
		if not m.leaving.is_empty():
			for e in wd.imp:
				if e.has("z") and e.z.id in m.leaving and not e.bb.grow(m.rad).has_point(m.pos):
					m.leaving.erase(e.z.id)
		m.access = m.leaving.duplicate()
		if st.has("assault") and not wd.units.get(st.assault,{}).has("garrison"):
			m.done = true
			break
		if st.has("buildings") and m.si==m.steps.size()-1:
			for e in wd.imp:
				if e.has("z") and e.z.id in st.buildings and Geometry2D.is_point_in_polygon(st.p,e.poly):
					m.access.append(e.z.id)
		# Give the soldier solver a tick boundary to change its slot targets.
		var changing := Formation.is_action(st)
		if m.acting and m.si != initial_step and (st.has("reform") or changing):
			m.progressed = true
			break
		if st.has("brace_order"):
			# Paid once on reaching this order. The mover ledger also survives
			# rewind, delayed orders and splits. Never travel to the marker.
			if not m.paid.has("brace"):
				if m.rout or not Formation.can_brace(m.u,m.budget):
					m.done = true
					break
				m.budget = maxf(0,m.budget-Formation.BRACE_COST)
				m.paid.brace = true
			m.progressed = true
			_next_step(m)
			break
		if changing:
			# This checkpoint acts where the previous leg ended. It never
			# tries to march back to a stale preview coordinate after contact.
			var cost := Formation.CHANGE_MU if st.has("shape_order") and st.shape_order!=m.u.formation else 0.0
			var allowance := m.allowance()
			if cost>0 and (allowance<=0 or m.budget*allowance+0.00001<cost):
				m.done = true
				break
			if cost>0: m.budget = maxf(0,m.budget-cost/allowance)
			Formation.apply_change(m.u,st)
			var span := Geometry.span(m.u)*wd.ppm
			m.w = span.x
			m.d = span.y
			m.rad = span.length()*0.5+1.0
			m.dirty = true
			m.progressed = true
			_next_step(m)
			break
		if Geometry.is_square(m.u) and m.u.has("square_pitch") and not m.rout and not st.has("reform") and not st.get("rush",false):
			m.done = true
			break
		var target: Vector2 = st["p"]
		var back: bool = st["back"]
		if m.stage == 0 and m.planned_step != m.si:
			_plan_leg(wd, m, target, back)
			if m.done:
				break
			if m.planned_step != m.si:
				# Skipped points consume no time and always advance the index.
				guard -= 1
				continue
		if not m.via.is_empty():
			target = m.via[0]["p"]
			back = m.via[0]["back"]
		var used := 0.0
		if m.stage == 0:
			var to := target - m.pos
			if to.length() < 0.01:
				m.stage = 2
				continue
			if m.rout and m.u.has("soldiers"):
				m.rot = m.rout_dir.angle()
				m.stage = 1
				continue
			if st.get("rush",false):
				# Individuals can run without first wheeling the whole block.
				m.stage = 1
				continue
			var want := to.angle() + (PI if back else 0.0)
			used = _turn(m, want, time_left, wd, others)
			if used < 0.0:
				break
			if m.skip_turn or absf(angle_difference(m.rot, want)) < 1e-4:
				m.stage = 1
		elif m.stage == 1:
			used = _move(m, target, back, time_left, wd, others)
			if used < 0.0:
				break
			if m.pos.distance_to(target) < 0.01:
				m.stage = 2
		else:
			if not m.via.is_empty():
				if m.partial_route:
					m.waiting_route = true
					m.done = true
					break
				m.marks.append([m.pos, m.rot])
				m.mark_back.append(back)
				m.via.pop_front()
				m.stage = 0
				continue
			if st["face"] == null:
				_next_step(m)
				if m.acting and st.has("reform"): break
				continue
			var face := float(st["face"])
			if m.rushing():
				m.rot = face
				m.dirty = true
				_next_step(m)
				break
			used = _turn(m, face, time_left, wd, others)
			if used < 0.0:
				break
			if absf(angle_difference(m.rot, face)) < 1e-4:
				_next_step(m)
				if m.acting and st.has("reform"): break
		time_left -= used
	if m.si >= m.steps.size():
		m.done = true


static func _act(m: Mover, wd: World, others: Array, dt := DT) -> void:
	if m.observe_since>=0 and not m.halted and not m.done:
		# Time passes while watching a wheel, but no movement is spent.
		m.acted = true
		m.progressed = true
		return
	m.acting = true
	advance(m, dt, wd, others)
	m.acting = false
	m.acted = true


# Follows one unit's orders with nothing else on the field. Used to draw
# the plotted route and to clip checkpoints to what the unit can reach.
static func walk(wd: World, u: Dictionary, steps: Array, budget := 1.0, charge_preview := false) -> Dictionary:
	var mover := make_mover(wd, u.duplicate() if steps.any(Formation.is_change) else u, steps)
	mover.budget = budget
	mover.preview_charge = charge_preview
	return _walk_result(mover, wd)


# The same preview for a routing block's forced move.
static func walk_rout(wd: World, units: Dictionary, u: Dictionary) -> Dictionary:
	return _walk_result(make_rout_mover(wd, units, u), wd)


# Direction leading away from the enemy, with nearer enemies counting for more.
# Allies are not run from.
static func rout_direction(allies: Array, units: Dictionary, u: Dictionary) -> Vector2:
	var pos: Vector2 = u["pos"]
	var away := Vector2.ZERO
	var any := false
	for id: int in units:
		var o: Dictionary = units[id]
		if Defs.allied(allies, o["team"], u["team"]):
			continue
		any = true
		var d: Vector2 = pos - o["pos"]
		var dist := maxf(d.length(), 1.0)
		away += d / (dist * dist * dist)
	if not any:
		return Vector2.ZERO
	if away.length() < 1e-12:
		return -Geometry.fwd(float(u["rot"]))
	return away.normalized()


# A block with no morale left ignores its orders and runs in a straight line.
static func make_rout_mover(wd: World, units: Dictionary, u: Dictionary) -> Mover:
	var dir := rout_direction(wd.allies, units, u)
	if dir == Vector2.ZERO:
		return make_mover(wd, u, [])
	var pos: Vector2 = u["pos"]
	var reach := (float(u["move"])*Defs.stamina_factor(u) + 1.0) * wd.ppm * 3.0
	var m := make_mover(wd, u, [{"p": pos + dir * reach, "back": false, "face": null}])
	m.rout = true
	m.rout_dir = dir
	return m


static func _walk_result(m: Mover, wd: World) -> Dictionary:
	var steps := m.steps
	var t := 0.0
	while not m.done and t < MAX_TIME:
		m.progressed = false
		advance(m, DT, wd, [])
		t += DT
		if not m.progressed and not m.done:
			break
	var ghosts: Array = m.marks.duplicate()
	var complete := m.si >= steps.size()
	var remaining := PackedVector2Array()
	if not complete:
		ghosts.append([m.pos, m.rot])
		m.mark_back.append(steps[m.si]["back"] if m.via.is_empty() else m.via[0]["back"])
		if m.detoured and not m.partial_route:
			for bend: Dictionary in m.via:
				remaining.append(bend["p"])
		for index in range(m.si,steps.size()):
			remaining.append(steps[index].p)
	return {
		"remaining_path": remaining,
		"ghosts": ghosts,
		"ghost_back": m.mark_back,
		"detoured": m.detoured,
		"route_pending": m.partial_route,
		"complete": complete,
		"finished_steps": m.si,
		"end_pos": m.pos,
		"end_rot": m.rot,
		"budget": maxf(m.budget, 0.0),
		"move_left": maxf(m.budget, 0.0)*m.allowance(),
		"stam": m.stam,
		"time": t,
		"blocked": m.blocked,
	}


static func _record(m: Mover, t: float) -> void:
	# After a long pause, pin the old pose just before the new one so playback
	# does not drift slowly across the gap.
	if t - m.last_t > DT * 2.5:
		m.frames.append_array(PackedFloat32Array([t - DT * 2.0, m.last_pos.x, m.last_pos.y, m.last_rot]))
	m.frames.append_array(PackedFloat32Array([t, m.pos.x, m.pos.y, m.rot]))
	m.last_t = t
	m.last_pos = m.pos
	m.last_rot = m.rot
	m.dirty = false


static func _pair_key(a: int, b: int) -> String:
	return "%d:%d" % [mini(a, b), maxi(a, b)]


# Pairs that already overlap, so the GM's own placement is left alone.
static func _overlapping_pairs(movers: Array) -> Dictionary:
	var out := {}
	for i in movers.size():
		var a: Mover = movers[i]
		for j in range(i + 1, movers.size()):
			var b: Mover = movers[j]
			if Geometry.obb_overlap(a.pos, a.rot, a.w, a.d, b.pos, b.rot, b.w, b.d):
				out[_pair_key(a.id, b.id)] = true
	return out


# The smallest push that would take b clear of a, or zero if they do not overlap.
static func _push_vector(a: Mover, b: Mover) -> Vector2:
	var dv := b.pos - a.pos
	var best_depth := INF
	var best := Vector2.ZERO
	for ax: Vector2 in [Geometry.fwd(a.rot), Geometry.side(a.rot), Geometry.fwd(b.rot), Geometry.side(b.rot)]:
		var ra := absf(ax.dot(Geometry.fwd(a.rot))) * a.d * 0.5 + absf(ax.dot(Geometry.side(a.rot))) * a.w * 0.5
		var rb := absf(ax.dot(Geometry.fwd(b.rot))) * b.d * 0.5 + absf(ax.dot(Geometry.side(b.rot))) * b.w * 0.5
		var proj := dv.dot(ax)
		var depth := ra + rb - absf(proj)
		if depth <= OVERLAP_EPS:
			return Vector2.ZERO
		if depth < best_depth:
			best_depth = depth
			best = ax * (1.0 if proj >= 0.0 else -1.0)
	return best * best_depth


# Friends do not stop the move unless "solid" is set: blocks easing apart
# pass the push down the line.
static func _shift(m: Mover, delta: Vector2, wd: World, movers: Array, solid: bool = false) -> bool:
	var np := m.pos + delta
	var mw := Geometry.is_wedge(m.u)
	if not Geometry._shape_in_rect(wd.rect, np, m.rot, m.w, m.d, mw) and Geometry._shape_in_rect(wd.rect, m.pos, m.rot, m.w, m.d, mw):
		return false
	if Terrain.hits_impassable(wd, np, m.rot, m.w, m.d, mw,m.access) and not Terrain.hits_impassable(wd, m.pos, m.rot, m.w, m.d, mw,m.access):
		return false
	for o: Mover in movers:
		if o == m:
			continue
		if Types.friends(wd, o, m):
			if solid and _depth_into(m, np, m.rot, o) > _depth_into(m, m.pos, m.rot, o) + OVERLAP_EPS:
				return false
			continue
		var ow := Geometry.is_wedge(o.u)
		if Geometry._shapes_overlap(np, m.rot, m.w, m.d, mw, o.pos, o.rot, o.w, o.d, ow) \
				and not Geometry._shapes_overlap(m.pos, m.rot, m.w, m.d, mw, o.pos, o.rot, o.w, o.d, ow):
			return false
	m.pos = np
	return true


# A routing block that is stopped shoves the block in its way a little, so a
# block hemmed in slowly works itself room to escape over several turns.
# Returns true if anything moved.
static func _rout_pushes(wd: World, movers: Array) -> bool:
	var moved := false
	for m: Mover in movers:
		var o: Mover = m.stopped_by
		if not m.rout or o == null:
			continue
		# Only while it is still up against the block that stopped it.
		var step := m.rout_dir * ROUT_SHOVE * wd.ppm
		if not Geometry.obb_overlap(m.pos + step, m.rot, m.w, m.d, o.pos, o.rot, o.w, o.d):
			continue
		var away := o.pos - m.pos
		if away.length() < 1e-4:
			continue
		if _shift(o, away.normalized() * step.length(), wd, movers, true):
			moved = true
	return moved


# Eases apart friendly blocks that ended the turn overlapping because they
# turned through one another. Returns true if anything moved.
static func _settle(movers: Array, wd: World, before: Dictionary) -> bool:
	var moved := false
	for _pass in SETTLE_PASSES:
		var changed := false
		for i in movers.size():
			var a: Mover = movers[i]
			for j in range(i + 1, movers.size()):
				var b: Mover = movers[j]
				if before.has(_pair_key(a.id, b.id)):
					continue
				if not Types.friends(wd, a, b):
					# Cavalry that ended its move inside a routed block brushes it aside
					# if there is room, or else draws back, unless it is held in a fight.
					# Neither is pushed into another block; failing that they stay as they are.
					var rider: Mover = null
					var routed: Mover = null
					if _can_overrun(a) and Defs.is_routing(b.u):
						rider = a
						routed = b
					elif _can_overrun(b) and Defs.is_routing(a.u):
						rider = b
						routed = a
					if rider == null:
						continue
					var shove := _push_vector(rider, routed)
					if shove == Vector2.ZERO:
						continue
					if _shift(routed, shove, wd, movers, true) or (not rider.halted and _shift(rider, -shove, wd, movers, true)):
						changed = true
					continue
				var push := _push_vector(a, b)
				if push == Vector2.ZERO:
					continue
				var half := push * 0.5
				var b_ok := _shift(b, half, wd, movers)
				var a_ok := _shift(a, -half, wd, movers)
				# If one of them is boxed in, the other takes up the slack.
				if a_ok and not b_ok:
					_shift(a, -half, wd, movers)
				elif b_ok and not a_ok:
					_shift(b, half, wd, movers)
				changed = changed or a_ok or b_ok
		if not changed:
			break
		moved = true
	return moved


# The welded clusters among the movers. A block that is routing or holding
# square is not carried with its cluster.
static func make_clusters(movers: Array, welds: Array) -> Array:
	var by_id := {}
	for m: Mover in movers:
		by_id[m.id] = m
	var out: Array = []
	for w: Array in welds:
		var ids: Array = []
		for uid: int in w:
			if by_id.has(uid) and not Defs.is_routing(by_id[uid].u) and not Geometry.is_square(by_id[uid].u):
				ids.append(uid)
		if ids.size() < 2:
			continue
		ids.sort()
		var c := Cluster.new()
		c.anchor = by_id[ids[0]]
		c.anchor_pos = c.anchor.pos
		c.anchor_rot = c.anchor.rot
		for i in range(1, ids.size()):
			var m: Mover = by_id[ids[i]]
			c.members.append({"m": m, "pos": m.pos, "rot": m.rot})
		out.append(c)
	return out


static func _cluster_member_hit(m: Mover, want: Vector2, want_rot: float, wd: World, movers: Array, ids: Dictionary) -> int:
	var mw := Geometry.is_wedge(m.u)
	if not Geometry._shape_in_rect(wd.rect, want, want_rot, m.w, m.d, mw) and Geometry._shape_in_rect(wd.rect, m.pre_pos, m.pre_rot, m.w, m.d, mw):
		return HIT_TERRAIN
	if Terrain.hits_impassable(wd, want, want_rot, m.w, m.d, mw,m.access) and not Terrain.hits_impassable(wd, m.pre_pos, m.pre_rot, m.w, m.d, mw,m.access):
		return HIT_TERRAIN
	for o: Mover in movers:
		if o == m or ids.has(o.id):
			continue
		if not Types.friends(wd, o, m) and _can_overrun(m) and Defs.is_routing(o.u):
			continue
		var ow := Geometry.is_wedge(o.u)
		if not Geometry._shapes_overlap(want, want_rot, m.w, m.d, mw, o.pos, o.rot, o.w, o.d, ow):
			continue
		if Types.friends(wd, o, m) and _leeway(m, want, want_rot, o, wd.ppm):
			continue
		if not Types.friends(wd, o, m) and skims(m, o, wd.ppm):
			continue
		if not Types.friends(wd, o, m) and not mw and Geometry._shapes_overlap(m.pre_pos, m.pre_rot, m.w, m.d, mw, o.pos, o.rot, o.w, o.d, ow):
			continue
		wd.hit_other = o
		return HIT_UNIT
	return HIT_NONE


# Keeps every cluster rigid while it moves, checks collisions/terrain/bounds
# for dragged members, and stops the whole cluster together with no drift.
static func hold_clusters(clusters: Array, wd: World = null, movers: Array = []) -> void:
	for c: Cluster in clusters:
		var a: Mover = c.anchor
		var ids := {a.id: true}
		for e: Dictionary in c.members:
			ids[e["m"].id] = true
		var any_halt := a.halted
		var any_block := a.blocked
		for e: Dictionary in c.members:
			var m: Mover = e["m"]
			any_halt = any_halt or m.halted
			any_block = any_block or m.blocked
		if any_halt or any_block:
			a.pos = a.pre_pos
			a.rot = a.pre_rot
			a.moved = a.pre_moved
			a.moved_fwd = a.pre_moved_fwd
			a.stam = a.pre_stam
			a.halted = any_halt
			a.blocked = any_block
			a.done = true
			for e: Dictionary in c.members:
				var m: Mover = e["m"]
				m.pos = m.pre_pos
				m.rot = m.pre_rot
				m.moved = m.pre_moved
				m.moved_fwd = m.pre_moved_fwd
				m.stam = m.pre_stam
				m.halted = any_halt
				m.blocked = any_block
				m.done = true
			continue
		var turn := angle_difference(c.anchor_rot, a.rot)
		var wants: Array = []
		var hit_kind := HIT_NONE
		var hit_other: Mover = null
		for e: Dictionary in c.members:
			var m: Mover = e["m"]
			var want: Vector2 = a.pos + (Vector2(e["pos"]) - c.anchor_pos).rotated(turn)
			var want_rot := float(e["rot"]) + turn
			wants.append([m, want, want_rot])
			if wd != null and (m.pre_pos.distance_to(want) > 0.001 or absf(angle_difference(m.pre_rot, want_rot)) > 0.0001):
				var hk := _cluster_member_hit(m, want, want_rot, wd, movers, ids)
				if hk != HIT_NONE:
					hit_kind = hk
					hit_other = wd.hit_other
					break
		if hit_kind != HIT_NONE:
			var is_enemy := hit_kind == HIT_UNIT and hit_other != null and not Types.friends(wd, hit_other, a)
			a.pos = a.pre_pos
			a.rot = a.pre_rot
			a.moved = a.pre_moved
			a.moved_fwd = a.pre_moved_fwd
			a.stam = a.pre_stam
			a.done = true
			if is_enemy:
				a.halted = true
				if not (_can_overrun(hit_other) and Defs.is_routing(a.u)):
					hit_other.halted = true
			else:
				a.blocked = true
			for e: Dictionary in c.members:
				var m: Mover = e["m"]
				m.pos = m.pre_pos
				m.rot = m.pre_rot
				m.moved = m.pre_moved
				m.moved_fwd = m.pre_moved_fwd
				m.stam = m.pre_stam
				m.done = true
				if is_enemy:
					m.halted = true
				else:
					m.blocked = true
			continue
		for item: Array in wants:
			var m: Mover = item[0]
			var want: Vector2 = item[1]
			var want_rot: float = item[2]
			var changed := m.pos.distance_to(want) > 0.001 or absf(angle_difference(m.rot, want_rot)) > 0.0001
			if changed:
				m.pos = want
				m.rot = want_rot
				m.dirty = true
				if wd != null:
					var net := want.distance_to(m.pre_pos) / wd.ppm
					m.moved = m.pre_moved + net
					if (want - m.pre_pos).dot(Geometry.fwd(want_rot)) > 0.0 and not m.rout:
						m.moved_fwd = m.pre_moved_fwd + net
					m.stam = m.pre_stam + net * float(m.ti["stam"])
			if wd != null:
				m.ti = Terrain.terrain_info(wd, m.pos, m.u)
				var h := float(m.ti["h"])
				if h > m.height:
					m.stam += float(m.ti["climb"])
				m.height = h


# Ends the movement: everything has stopped, blocks that turned through
# their neighbours slide apart, and the playback follows them to their
# final places. Returns the new total time.
static func _finish(wd: World, movers: Array, overlapped: Dictionary, t: float) -> float:
	for m: Mover in movers:
		m.done = true
		if m.dirty:
			_record(m, t)
	var placed := {}
	for m: Mover in movers:
		placed[m.id] = m.pos
	var moved := _rout_pushes(wd, movers)
	if _settle(movers, wd, overlapped):
		moved = true
	if moved:
		for m: Mover in movers:
			var from: Vector2 = placed[m.id]
			if from.distance_to(m.pos) > 0.01:
				m.frames.append_array(PackedFloat32Array([t, from.x, from.y, m.rot, t + SETTLE_TIME, m.pos.x, m.pos.y, m.rot]))
		t += SETTLE_TIME
	return t
