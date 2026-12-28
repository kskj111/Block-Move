extends RefCounted

const Defs = preload("../defs.gd")
const Sim = preload("../sim.gd")
const StateSync = preload("state_sync.gd")
const RankSync = preload("rank_sync.gd")

# Compute sight on a private board. A unit visible at one instant does not
# grant access to its preceding route, later destination or unseen shots.
static func prepare(state: Dictionary, tl: Dictionary, team: String, ranks) -> Dictionary:
	var result := tl.duplicate(false)
	var history: Array = ranks.history if ranks!=null else []
	if team not in Defs.TEAMS or state.map.spot_mu<=0:
		RankSync.attach(result,history,state.units)
		return result
	var board := state.duplicate(false)
	board.units = {}
	var tracks := {}
	var enemies := {}
	for id in state.units:
		var unit: Dictionary = state.units[id]
		board.units[id] = unit.duplicate(false)
		if Defs.allied(state.allies,team,unit.team):
			if tl.frames.has(id): tracks[id] = tl.frames[id]
		else:
			enemies[id] = true
	var world := Sim.make_world(board)
	var roster_units: Dictionary = board.units.duplicate(false)
	var sight := []
	var roster := {}
	var first := maxi(0,int(tl.get("offset",0.0)*30))
	var samples: Array = ranks.sight_samples if ranks!=null else []
	# With no authoritative sample, fail closed for enemies. This also
	# handles fog being enabled during an existing fog-free playback.
	for tick in history.size():
		var seen := {}
		sight.append(seen)
		if tick<first: continue
		var poses: Dictionary = samples[tick] if tick<samples.size() else {}
		# Missing observers must not spot from their last known positions.
		board.units.clear()
		for id in poses:
			if not roster_units.has(id): continue
			var sample: Array = poses[id]
			var u: Dictionary = roster_units[id]
			board.units[id] = u
			u.pos = sample[0]
			u.rot = sample[1]
			if sample[2]==null: u.erase("garrison")
			else: u.garrison = sample[2]
		var visible := StateSync.visible_in_world(board,team,world,state.map.spot_mu)
		for id in visible:
			seen[id] = true
			if not enemies.has(id) or not poses.has(id): continue
			var u: Dictionary = visible[id]
			if not roster.has(id):
				# Only rendering fields, never a final pose or garrison.
				roster[id] = {"team":u.team,"role":u.role,"w":u.w,"d":u.d,"formation":u.formation}
				tracks[id] = PackedFloat32Array()
			tracks[id].append_array(PackedFloat32Array([tick/30.0,u.pos.x,u.pos.y,u.rot]))
	result.frames = tracks
	result["visible_enemies"] = roster
	result.shots = []
	for shot: Array in tl.shots:
		var tick := roundi(shot[0]*30)
		if tick>=0 and tick<sight.size() and sight[tick].has(shot[1]) and sight[tick].has(shot[2]):
			result.shots.append(shot)
	RankSync.attach(result,history,state.units,sight)
	return result
