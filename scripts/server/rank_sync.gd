extends RefCounted
const Fragments = preload("../simulation/fragments.gd")
const Formation = preload("../simulation/formation.gd")

# Always filter before serializing. Clients never simulate or receive hidden units.
static func visible(frame: Dictionary, allowed: Dictionary) -> Dictionary:
	var result := {}
	for uid in frame:
		if allowed.has(uid): result[uid] = frame[uid]
	return result

# Keep absolute times and one interpolation key at the cut. Shots are
# visible for 0.45 seconds, so retain only those still on screen or ahead.
static func segment(tl: Dictionary) -> Dictionary:
	var offset := float(tl.get("offset",0.0))
	if offset <= 0: return tl
	var result := tl.duplicate(false)
	var frames := {}
	for uid in tl.frames:
		var track: PackedFloat32Array = tl.frames[uid]
		var first := 0
		while first+4 < track.size() and track[first+4] <= offset:
			first += 4
		frames[uid] = track.slice(first)
	result.frames = frames
	result.shots = tl.shots.filter(func(shot): return shot[0] >= offset-0.45)
	return result

static func attach(timeline: Dictionary, history: Array, allowed: Dictionary, sight: Array = []) -> void:
	if history.is_empty(): return
	var start := clampi(int(float(timeline.get("offset",0.0))*30),0,history.size()-1)
	timeline["rank_start"] = start
	var stride := 1
	var frames := []
	# Bound the first allocation. The actual wire size is checked in serialize().
	var used := 0
	for i in range(start,history.size()):
		if (i-start)%stride!=0: continue
		var frame := visible(history[i],allowed if sight.is_empty() else sight[i])
		frames.append(frame)
		used += 64
		for row: Dictionary in frame.values():
			used += 256 + (row.p as PackedVector2Array).size() * (20 if row.has("angles") else 16)
		if used>60*1024*1024 and frames.size()>1:
			stride *= 2
			frames = frames.slice(0,frames.size(),2)
			used = 0
			for kept: Dictionary in frames:
				used += var_to_bytes(kept).size()
	timeline["rank_frames"] = frames
	timeline["rank_stride"] = stride


# Measure the complete payload before compression, including optional angles,
# frame keys, shot events and paths. Never thin the authoritative history.
static func serialize(timeline: Dictionary, limit := 64*1024*1024-4) -> PackedByteArray:
	var raw := var_to_bytes(timeline)
	while raw.size()>limit:
		var frames: Array = timeline.get("rank_frames",[])
		if frames.size()>1:
			timeline.rank_frames = frames.slice(0,frames.size(),2)
			timeline.rank_stride *= 2
		else:
			# A very large army can overflow on poses alone. Preserve each
			# path's first and last pose and all shot events.
			var changed := false
			var paths: Dictionary = timeline.frames.duplicate()
			for uid in paths:
				var path: PackedFloat32Array = paths[uid]
				if path.size()<=8: continue
				var reduced := PackedFloat32Array()
				for i in range(0,path.size()-4,8):
					reduced.append_array(path.slice(i,i+4))
				reduced.append_array(path.slice(path.size()-4))
				paths[uid] = reduced
				changed = true
			if not changed:
				push_error("Minimum playback exceeds the network limit")
				return PackedByteArray()
			timeline.frames = paths
		raw = var_to_bytes(timeline)
	return raw


# A saved layout is reusable only if the solver's slot and radius checks
# also pass. Validate indices before it can be used by the solver or board.
static func restore_positions(saved: Dictionary, units: Dictionary, ppm := 1.0) -> Dictionary:
	var result := {}
	for uid in units:
		var row: Variant = saved.get(uid)
		if not row is Dictionary: continue
		if not row.get("slots") is PackedVector2Array or not row.get("offsets") is PackedVector2Array: continue
		if row.slots.size()!=row.offsets.size() or row.slots.size()!=units[uid].get("soldiers",30): continue
		if not row.get("r") is float or not is_finite(row.r) or row.r<=0: continue
		var valid := true
		for i in row.offsets.size():
			if not row.offsets[i].is_finite() or not row.slots[i].is_finite():
				valid = false
				break
		if valid:
			result[uid] = {"slots":row.slots,"offsets":row.offsets,"r":row.r,"loose":row.get("loose")==true}
			if Fragments.valid(row.get("physical"),row.slots.size()):
				var data: Dictionary = row.physical
				# Disc diameter no longer encodes spacing. Rebuild with the
				# same pitch and rank widths as the live soldier solver.
				var g := Formation.layout(units[uid],ppm)
				g.n = row.slots.size()
				g.physical = {"main":data.main,"clock":data.clock,"ages":data.ages,"labels":data.labels}
				var points := PackedVector2Array()
				for offset in row.offsets: points.append(units[uid].pos+offset.rotated(units[uid].rot))
				if data.get("separation") is Dictionary:
					var timers := {}
					for pair in data.separation:
						var age = data.separation[pair]
						if pair is Vector2i and pair.x in data.labels and pair.y in data.labels and age is float and is_finite(age) and age>=0:
							timers[pair] = age
					g.physical.separation = timers
				Fragments.rebuild(g,points)
				result[uid].physical = g.physical
	return result
