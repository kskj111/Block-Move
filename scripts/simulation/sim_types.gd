extends RefCounted

const Defs = preload("res://scripts/defs.gd")


class Mover:
	extends RefCounted
	var id := 0
	var u: Dictionary
	var team := ""
	var fired := false
	var shooting_profile := {}
	var pos := Vector2.ZERO
	var rot := 0.0
	var w := 0.0
	var d := 0.0
	var rad := 0.0
	var steps: Array = []
	var charge := -1
	var frontage := {}
	var joined := false
	var charge_goal := Vector2.INF
	var route_blocks: Array = []
	var via: Array = []
	var planned_step := -1
	var partial_route := false
	var waiting_route := false
	var detoured := false
	var preview_charge := false
	var mark_back: Array = []
	var si := 0
	var stage := 0
	var budget := 1.0
	var pace := 1.0
	var stam := 0.0
	# Breakthroughs already paid for, MU lost to them, and how far this block
	# has travelled in one continuous run.
	var paid := {}
	var broke := 0.0
	var moved := 0.0
	var moved_fwd := 0.0
	var pre_pos := Vector2.ZERO
	var pre_rot := 0.0
	var pre_moved := 0.0
	var pre_moved_fwd := 0.0
	var pre_stam := 0.0
	var height := 0.0
	var runner := false # Individual planning footprint, independent of unit facing.
	var rout := false
	var rout_dir := Vector2.ZERO
	var stopped_by: Mover = null
	var skip_turn := false
	var ti: Dictionary = {}
	var halted := false
	var done := false
	var blocked := false
	var progressed := false
	var acted := false
	var acting := false
	var dirty := false
	var marks: Array = []
	var frames := PackedFloat32Array()
	var last_t := 0.0
	var last_pos := Vector2.ZERO
	var last_rot := 0.0

	func rushing() -> bool:
		return si<steps.size() and steps[si].get("rush",false)

	func allowance(back := false) -> float:
		return float(u.back if back else u.move)*pace

	func speed(back := false) -> float:
		return float(u.back_speed if back else u.speed)*pace


class World:
	extends RefCounted
	var spot_mu := 0.0
	var units: Dictionary = {}
	var weld_by_unit: Dictionary = {}
	var ppm := 1.0
	var rect := Rect2()
	var zones: Array = []
	var imp: Array = []
	var adv: Array = []
	var blocks: Array = []
	# The pairs of sides the Game Master has allied; everyone else is an enemy.
	var allies: Array = []
	var hit_kind := 0
	var hit_other: Mover = null
	# The Game Master's rulings on wedges breaking through, keyed "wedge:foe":
	# "through" or "stop". A wedge driving into a block with no ruling yet is
	# noted in attempts so the Game Master can be asked about it.
	var rulings := {}
	# Pre-damage breakthrough MU costs shown to the Game Master, keyed "wedge:foe",
	# so applying breakthrough damage before resuming never changes the cost.
	var preset_costs := {}
	var attempts := {}
	# Set the moment a wedge meets a block nobody has ruled on yet, so the
	# movement stops there and the Game Master can be asked.
	var held_up := false
	# False while the movement is a follow-through rather than the ordered
	# movement itself, where there is nobody to ask and nothing should stall.
	var asks := true


class MoveCtx:
	extends RefCounted
	var frontage_state := {}
	var wd: World
	var movers: Array = []
	var by_id := {}
	var orders := {}
	var hits := {}
	var shots: Array = []
	var overlapped := {}
	var clusters: Array = []
	var found := {}
	var rides := {}
	var fought := {}
	var ranks: RefCounted
	var idle_rulings := false
	var t := 0.0
	var tick := 0


# A welded cluster on the move: the leading block carries the rest, so the
# cluster keeps its shape, and anything that stops one block stops them all.
class Cluster:
	extends RefCounted
	var anchor: Mover
	var anchor_pos := Vector2.ZERO
	var anchor_rot := 0.0
	var members: Array = []


static func friends(wd: World, a: Mover, b: Mover) -> bool:
	return Defs.allied(wd.allies, a.team, b.team)
