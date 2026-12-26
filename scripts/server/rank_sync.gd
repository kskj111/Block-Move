extends RefCounted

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

static func attach(timeline: Dictionary, history: Array, allowed: Dictionary) -> void:
	# Stay below the decoder's 64 MiB limit. For exceptionally long turns
	# thin visual samples only. The server still simulates every tick.
	if history.is_empty(): return
	var start := clampi(int(float(timeline.get("offset",0.0))*30),0,history.size()-1)
	timeline["rank_start"] = start
	var room := 60*1024*1024 - var_to_bytes(timeline).size()
	var stride := 1
	var frames := []
	var used := 0
	for i in range(start,history.size()):
		if (i-start)%stride!=0: continue
		var frame := visible(history[i],allowed)
		frames.append(frame)
		var est := 64
		for uid in frame:
			var row: Dictionary = frame[uid]
			est += 128 + (row.p as PackedVector2Array).size() * 16
		used += est
		while used>room:
			if frames.size()<2: return
			stride *= 2
			frames = frames.slice(0,frames.size(),2)
			used = 0
			for f_row: Dictionary in frames:
				used += 64
				for uid in f_row:
					used += 128 + (f_row[uid].p as PackedVector2Array).size() * 16
	timeline["rank_frames"] = frames
	timeline["rank_stride"] = stride

# A saved layout is reusable only if the solver's slot and radius checks
# also pass. Validate indices before it can be used by the solver or board.
static func restore_positions(saved: Dictionary, units: Dictionary) -> Dictionary:
	var result := {}
	for uid in units:
		var row: Variant = saved.get(uid)
		if not row is Dictionary: continue
		if not row.get("slots") is PackedVector2Array or not row.get("offsets") is PackedVector2Array: continue
		if row.slots.size()!=row.offsets.size() or row.slots.size()!=units[uid].get("soldiers",30): continue
		if not row.get("r") is float or not is_finite(row.r) or row.r<=0: continue
		var valid := true
		for point: Vector2 in row.offsets:
			if not point.is_finite():
				valid = false
				break
		if valid:
			result[uid] = {"slots":row.slots,"offsets":row.offsets,"r":row.r,"loose":row.get("loose")==true}
	return result
