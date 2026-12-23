extends RefCounted

# Rules engine. Everything here is plain data in, plain data out, so the same
# code drives the order preview on every client and the turn resolution on the host.
# All positions are in map pixels; unit stats are in movement units (MU).

const Geometry = preload("res://scripts/simulation/geometry.gd")
const TerrainData = preload("res://scripts/core/terrain_data.gd")
const Contours = preload("res://scripts/simulation/contours.gd")
const Terrain = preload("res://scripts/simulation/terrain_effects.gd")
const Supply = preload("res://scripts/simulation/supply.gd")
const Visibility = preload("res://scripts/simulation/visibility.gd")
const Shooting = preload("res://scripts/simulation/shooting.gd")
const Melee = preload("res://scripts/simulation/melee.gd")
const Movement = preload("res://scripts/simulation/movement.gd")
const TurnResolution = preload("res://scripts/simulation/turn_resolution.gd")
const Defs = preload("res://scripts/defs.gd")
const Types = preload("res://scripts/simulation/sim_types.gd")
const Mover = Types.Mover
const ShotHit = Shooting.ShotHit
const World = Types.World
const MoveCtx = Types.MoveCtx
const Cluster = Types.Cluster

const DT := Movement.DT
const MAX_TIME := Movement.MAX_TIME
const OVERLAP_EPS := Movement.OVERLAP_EPS
const LINK_GAP := Movement.LINK_GAP
const SETTLE_TIME := Movement.SETTLE_TIME
const SETTLE_PASSES := Movement.SETTLE_PASSES
const FRIEND_SLACK := Movement.FRIEND_SLACK
const SLACK_EPS := Movement.SLACK_EPS
const CREEP_EPS := Movement.CREEP_EPS
const ROUT_SHOVE := Movement.ROUT_SHOVE
const HIT_NONE := Movement.HIT_NONE
const HIT_UNIT := Movement.HIT_UNIT
const HIT_TERRAIN := Movement.HIT_TERRAIN


# ---------------------------------------------------------------- geometry

static func fwd(rot: float) -> Vector2:
	return Geometry.fwd(rot)


static func side(rot: float) -> Vector2:
	return Geometry.side(rot)


static func unit_poly(pos: Vector2, rot: float, w: float, d: float) -> PackedVector2Array:
	return Geometry.unit_poly(pos, rot, w, d)


static func wedge_poly(pos: Vector2, rot: float, w: float, d: float) -> PackedVector2Array:
	return Geometry.wedge_poly(pos, rot, w, d)


static func form_poly(pos: Vector2, rot: float, w: float, d: float, u: Dictionary) -> PackedVector2Array:
	return Geometry.form_poly(pos, rot, w, d, u)


static func point_in_unit(p: Vector2, pos: Vector2, rot: float, w: float, d: float) -> bool:
	return Geometry.point_in_unit(p, pos, rot, w, d)


static func point_in_shape(p: Vector2, pos: Vector2, rot: float, w: float, d: float, u: Dictionary) -> bool:
	return Geometry.point_in_shape(p, pos, rot, w, d, u)


static func _shape_poly(pos: Vector2, rot: float, w: float, d: float, as_wedge: bool) -> PackedVector2Array:
	return Geometry._shape_poly(pos, rot, w, d, as_wedge)


static func _poly_area(poly: PackedVector2Array) -> float:
	return Geometry._poly_area(poly)


static func _shapes_overlap(p1: Vector2, r1: float, w1: float, d1: float, w1_wedge: bool,
		p2: Vector2, r2: float, w2: float, d2: float, w2_wedge: bool) -> bool:
	return Geometry._shapes_overlap(p1, r1, w1, d1, w1_wedge, p2, r2, w2, d2, w2_wedge)


static func _shape_in_rect(r: Rect2, pos: Vector2, rot: float, w: float, d: float, as_wedge: bool) -> bool:
	return Geometry._shape_in_rect(r, pos, rot, w, d, as_wedge)


static func _seg_hits_poly(a: Vector2, b: Vector2, poly: PackedVector2Array) -> bool:
	return Geometry._seg_hits_poly(a, b, poly)


static func obb_overlap(p1: Vector2, r1: float, w1: float, d1: float, p2: Vector2, r2: float, w2: float, d2: float) -> bool:
	return Geometry.obb_overlap(p1, r1, w1, d1, p2, r2, w2, d2)


static func seg_hits_box(a: Vector2, b: Vector2, pos: Vector2, rot: float, w: float, d: float) -> bool:
	return Geometry.seg_hits_box(a, b, pos, rot, w, d)


# ------------------------------------------------------------------ world

static func make_world(state: Dictionary) -> World:
	return Terrain.make_world(state)


static func zones_at(wd: World, p: Vector2) -> Array:
	return Terrain.zones_at(wd, p)


static func class_key(u: Dictionary, kind: String) -> String:
	return TerrainData.class_key(u, kind)


static func terrain_info(wd: World, p: Vector2, u: Dictionary) -> Dictionary:
	return Terrain.terrain_info(wd, p, u)


static func height_at(wd: World, p: Vector2) -> float:
	return Terrain.height_at(wd, p)


static func defend_bonus(wd: World, from: Vector2, to: Vector2) -> float:
	return Terrain.defend_bonus(wd, from, to)


static func hits_impassable(wd: World, pos: Vector2, rot: float, w: float, d: float, as_wedge: bool = false) -> bool:
	return Terrain.hits_impassable(wd, pos, rot, w, d, as_wedge)


# --------------------------------------------------------------- movement

static func make_mover(wd: World, u: Dictionary, steps: Array) -> Mover:
	return Movement.make_mover(wd, u, steps)


static func is_square(u: Dictionary) -> bool:
	return Geometry.is_square(u)


static func is_wedge(u: Dictionary) -> bool:
	return Geometry.is_wedge(u)


static func span(u: Dictionary) -> Vector2:
	return Geometry.span(u)


static func _can_overrun(m: Mover) -> bool:
	return Movement._can_overrun(m)


# True when these two blocks are on the same side, allies included.
static func _friends(wd: World, a: Mover, b: Mover) -> bool:
	return Types.friends(wd, a, b)


static func _linked(m: Mover, o: Mover, ppm: float) -> bool:
	return Movement._linked(m, o, ppm)


static func touching(wd: World, a: Dictionary, b: Dictionary) -> bool:
	return Movement.touching(wd, a, b)


static func all_touching(wd: World, units: Dictionary, ids: Array) -> bool:
	return Movement.all_touching(wd, units, ids)


static func _depth_into(m: Mover, pos: Vector2, rot: float, o: Mover) -> float:
	return Movement._depth_into(m, pos, rot, o)


static func _leeway(m: Mover, pos: Vector2, rot: float, o: Mover, ppm: float) -> bool:
	return Movement._leeway(m, pos, rot, o, ppm)


static func _wedge_may_enter(m: Mover, pos: Vector2, rot: float, o: Mover) -> bool:
	return Movement._wedge_may_enter(m, pos, rot, o)


static func _break_key(a: int, b: int) -> String:
	return Movement._break_key(a, b)


static func breakthrough_weight(u: Dictionary, other: Dictionary, doubled := false) -> float:
	return Movement.breakthrough_weight(u, other, doubled)


static func breakthrough_cost(wedge: Dictionary, foe: Dictionary, doubled := false) -> float:
	return Movement.breakthrough_cost(wedge, foe, doubled)


static func _hit(m: Mover, pos: Vector2, rot: float, wd: World, others: Array, rotating: bool = false) -> int:
	return Movement._hit(m, pos, rot, wd, others, rotating)


static func _resolve(m: Mover, to_pos: Vector2, to_rot: float, wd: World, others: Array, rotating: bool = false) -> float:
	return Movement._resolve(m, to_pos, to_rot, wd, others, rotating)


static func _blocked(m: Mover, wd: World) -> float:
	return Movement._blocked(m, wd)


static func _turn(m: Mover, want: float, time_left: float, wd: World, others: Array) -> float:
	return Movement._turn(m, want, time_left, wd, others)


static func _move(m: Mover, target: Vector2, back: bool, time_left: float, wd: World, others: Array) -> float:
	return Movement._move(m, target, back, time_left, wd, others)


static func _next_step(m: Mover) -> void:
	Movement._next_step(m)


static func advance(m: Mover, dt: float, wd: World, others: Array) -> void:
	Movement.advance(m, dt, wd, others)


static func _act(m: Mover, wd: World, others: Array) -> void:
	Movement._act(m, wd, others)


static func walk(wd: World, u: Dictionary, steps: Array, budget := 1.0, charge_preview := false) -> Dictionary:
	return Movement.walk(wd, u, steps, budget, charge_preview)


static func walk_rout(wd: World, units: Dictionary, u: Dictionary) -> Dictionary:
	return Movement.walk_rout(wd, units, u)


static func rout_direction(allies: Array, units: Dictionary, u: Dictionary) -> Vector2:
	return Movement.rout_direction(allies, units, u)


static func make_rout_mover(wd: World, units: Dictionary, u: Dictionary) -> Mover:
	return Movement.make_rout_mover(wd, units, u)


static func _walk_result(m: Mover, wd: World) -> Dictionary:
	return Movement._walk_result(m, wd)


static func _record(m: Mover, t: float) -> void:
	Movement._record(m, t)


# ---------------------------------------------------------------- missiles

static func band_for(u: Dictionary, dist_mu: float) -> int:
	return Shooting.band_for(u, dist_mu)


static func armoured_against(from: Vector2, target: Mover) -> bool:
	return Shooting.armoured_against(from, target)


static func shot_damage(u: Dictionary, band: int, armoured: bool) -> Vector2:
	return Shooting.shot_damage(u, band, armoured)


static func height_reach_at(h: float) -> float:
	return Terrain.height_reach_at(h)


static func height_reach(wd: World, u: Dictionary) -> float:
	return Terrain.height_reach(wd, u)


static func height_penalty(m: Mover, c: Mover) -> float:
	return Terrain.height_penalty(m, c)


static func _crosses(poly: PackedVector2Array, a: Vector2, b: Vector2) -> bool:
	return Geometry._crosses(poly, a, b)


static func _is_firing_dict(u: Dictionary, orders: Dictionary, routing: bool = false) -> bool:
	return Visibility._is_firing_dict(u, orders, routing)


static func _is_firing(m: Mover, orders: Dictionary) -> bool:
	return Visibility._is_firing(m, orders)


static func spot_range(wd: World, u: Dictionary, base: float) -> float:
	return Visibility.spot_range(wd, u, base)


static func can_see(wd: World, from: Dictionary, to: Dictionary, spot_mu: float, orders: Dictionary = {}) -> bool:
	return Visibility.can_see(wd, from, to, spot_mu, orders)


static func _mode_blocks(mode: String, poly: PackedVector2Array, m: Mover, c: Mover, orders: Dictionary) -> bool:
	return Visibility._mode_blocks(mode, poly, m, c, orders)


static func can_shoot(wd: World, m: Mover, c: Mover, movers: Array, orders: Dictionary = {}) -> int:
	return Shooting.can_shoot(wd, m, c, movers, orders)


static func _missile_tick(wd: World, movers: Array, by_id: Dictionary, orders: Dictionary, hits: Dictionary, shots: Array, t: float, rec: bool) -> void:
	Shooting._missile_tick(wd, movers, by_id, orders, hits, shots, t, rec)


# ---------------------------------------------------------------- supply

static func is_wagon(u: Dictionary) -> bool:
	return Supply.is_wagon(u)


static func is_supplier(u: Dictionary) -> bool:
	return Supply.is_supplier(u)


static func run_supply(state: Dictionary) -> Array:
	return Supply.run_supply(state)


# ------------------------------------------------------------- terrain

static func merge_polys(polys: Array) -> PackedVector2Array:
	return Contours.merge_polys(polys)


# ---------------------------------------------------------------- settling

static func _pair_key(a: int, b: int) -> String:
	return Movement._pair_key(a, b)


static func _overlapping_pairs(movers: Array) -> Dictionary:
	return Movement._overlapping_pairs(movers)


static func _push_vector(a: Mover, b: Mover) -> Vector2:
	return Movement._push_vector(a, b)


static func _shift(m: Mover, delta: Vector2, wd: World, movers: Array, solid: bool = false) -> bool:
	return Movement._shift(m, delta, wd, movers, solid)


static func _rout_pushes(wd: World, movers: Array) -> bool:
	return Movement._rout_pushes(wd, movers)


static func _settle(movers: Array, wd: World, before: Dictionary) -> bool:
	return Movement._settle(movers, wd, before)


# ------------------------------------------------------------ turn resolve

static func make_clusters(movers: Array, welds: Array) -> Array:
	return Movement.make_clusters(movers, welds)


static func _cluster_member_hit(m: Mover, want: Vector2, want_rot: float, wd: World, movers: Array, ids: Dictionary) -> int:
	return Movement._cluster_member_hit(m, want, want_rot, wd, movers, ids)


static func hold_clusters(clusters: Array, wd: World = null, movers: Array = []) -> void:
	Movement.hold_clusters(clusters, wd, movers)


static func start_move(state: Dictionary) -> MoveCtx:
	return TurnResolution.start_move(state)


static func _new_contacts(ctx: MoveCtx) -> Dictionary:
	return TurnResolution._new_contacts(ctx)


static func _awaiting_wedge(ctx: MoveCtx, a: Mover, b: Mover) -> bool:
	return TurnResolution._awaiting_wedge(ctx, a, b)


const MOTION_FIELDS := TurnResolution.MOTION_FIELDS


static func checkpoint(ctx: MoveCtx) -> Dictionary:
	return TurnResolution.checkpoint(ctx)


static func rewind_to(ctx: MoveCtx, saved: Dictionary, elapsed: float) -> void:
	TurnResolution.rewind_to(ctx, saved, elapsed)


static func step_move(ctx: MoveCtx, interruptible := false, stop_at := INF) -> Dictionary:
	return TurnResolution.step_move(ctx, interruptible, stop_at)


static func _build_missile_report(ctx: MoveCtx) -> Array:
	return Shooting._build_missile_report(ctx)


static func run(state: Dictionary) -> Dictionary:
	return TurnResolution.run(state)


static func start_pursuit(state: Dictionary, leftover: Dictionary, fled: Dictionary) -> MoveCtx:
	return TurnResolution.start_pursuit(state, leftover, fled)


static func step_pursuit(ctx: MoveCtx, state: Dictionary, interruptible := true) -> Dictionary:
	return TurnResolution.step_pursuit(ctx, state, interruptible)


static func run_pursuit(state: Dictionary, leftover: Dictionary, fled: Dictionary) -> Dictionary:
	return TurnResolution.run_pursuit(state, leftover, fled)


static func _leftover(movers: Array) -> Dictionary:
	return TurnResolution._leftover(movers)


static func _collect(movers: Array) -> Dictionary:
	return TurnResolution._collect(movers)


static func _finish(wd: World, movers: Array, overlapped: Dictionary, t: float) -> float:
	return Movement._finish(wd, movers, overlapped, t)


static func _note_pass_throughs(wd: World, movers: Array, found: Dictionary) -> void:
	TurnResolution._note_pass_throughs(wd, movers, found)


# ------------------------------------------------------------------ melee

static func _wedge_face(wd: World, a: Dictionary, b: Dictionary) -> String:
	return Melee._wedge_face(wd, a, b)


static func front_contact(wd: World, a: Dictionary, b: Dictionary) -> String:
	return Melee.front_contact(wd, a, b)


static func _all_round_contact(wd: World, a: Dictionary, b: Dictionary) -> bool:
	return Melee._all_round_contact(wd, a, b)


static func _zone_names(wd: World, p: Vector2, type: String) -> Array:
	return Terrain._zone_names(wd, p, type)


static func damage_penalty(wd: World, u: Dictionary, foe: Dictionary) -> float:
	return Terrain.damage_penalty(wd, u, foe)


static func initiative_of(units: Dictionary, uid: int) -> float:
	return Melee.initiative_of(units, uid)


static func fight_initiative(units: Dictionary, e: Dictionary) -> float:
	return Melee.fight_initiative(units, e)


static func sort_engagements(engs: Array, units: Dictionary) -> void:
	Melee.sort_engagements(engs, units)


static func _engagement(wd: World, a: Dictionary, b: Dictionary, mutual: bool, kind: String) -> Dictionary:
	return Melee._engagement(wd, a, b, mutual, kind)


static func pass_through_engagement(wd: World, units: Dictionary, o: Dictionary) -> Dictionary:
	return Melee.pass_through_engagement(wd, units, o)


static func _pair_fight(wd: World, a: Dictionary, b: Dictionary) -> Dictionary:
	return Melee._pair_fight(wd, a, b)


static func find_engagements(state: Dictionary) -> Array:
	return Melee.find_engagements(state)
