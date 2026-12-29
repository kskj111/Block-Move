extends "res://tests/envelopcheck.gd"

# Project onto the initial line so forward travel on the diagonal
# cannot count as either tip turning inward.
func tips_lead(frames: Array) -> bool:
	var lateral := Vector2.DOWN.rotated(deg_to_rad(30))
	for n in range(frames.size()-1):
		var row: Dictionary = frames[n][1]
		if not row.depths.slice(6,12).has(1): continue
		var next: PackedVector2Array = frames[n+1][1].p
		for tip in [0,17]:
			var inside := 1 if tip==0 else 16
			var axis := lateral if tip==0 else -lateral
			var lead := (next[tip]-row.p[tip]).dot(axis) as float
			var follow := (next[inside]-row.p[inside]).dot(axis) as float
			if lead<=maxf(0.0,follow)+0.05: return false
		return true
	return false

func _init():
	var traces := {}
	var failures := 0
	for mode in [1,3,5,7]:
		var peaks := {}
		var rear_ticks := {}
		for c in [1,3,5,7,10]:
			var frames := []
			if mode & 4:
				var ctx = preload("anglecheck.gd").crossing(mode & 3,30.0,c)
				Sim.step_move(ctx)
				frames = ctx.ranks.history
				if not tips_lead(frames):
					push_error("Wing tips did not lead on first tick after centre contact at cohesion %d" % c)
					failures+=1
			else:
				trial(mode,false,false,c,frames)
				# Track the two original end soldiers, not whichever file
				# eventually wins a reservation at the far corner.
				var first: PackedVector2Array = frames.front()[1].p
				var last: PackedVector2Array = frames.back()[1].p
				var r: float = frames.back()[1].r
				for tip in [0,17]:
					var inside := 2 if tip==0 else 15
					var inward := (last[tip].y-first[tip].y)*signf(first[inside].y-first[tip].y)
					if c==10 and last[tip].x-last[inside].x<r:
						push_error("Flat outer wing at maximum cohesion")
						failures+=1
					if c<=5 and inward<4*r:
						push_error("Outer file stayed behind at cohesion %d" % c)
						failures+=1
			var trace := []
			var peak := 0
			var total := 0
			var rear := 0
			for frame in frames:
				var count := 0
				for i in frame[2].depths.size():
					if frame[2].depths[i]!=1: continue
					if frame[2].sides[i]>0: count+=1
					if frame[2].sides[i]==3: rear+=1
				total+=count
				peak=maxi(peak,count)
				if OS.get_cmdline_user_args().size()>0:
					var row := []
					for id in [1,2]:
						for i in frame[id].p.size():
							var pt: Vector2 = frame[id].p[i]
							row.append([snappedf(pt.x,0.1),snappedf(pt.y,0.1),int(frame[id].depths[i]==1)])
					trace.append(row)
			peaks[c] = peak
			rear_ticks[c] = rear
			print(mode," cohesion ",c," peak ",peak," total ",total," rear ",rear)
			traces[str(mode)+"-"+str(c)] = trace
		if mode & 4:
			if peaks.values().min()<1:
				push_error("No flank contact in moving encounter")
				failures+=1
			continue
		if not (peaks[10]>0 and peaks[10]<peaks[7] and peaks[7]<peaks[5] and peaks[5]<peaks[1]):
			push_error("Expected a shallow corner at 10 and increasing flank coverage as cohesion falls")
			failures+=1
		if not (rear_ticks[1]>rear_ticks[3] and rear_ticks[3]>rear_ticks[10]):
			push_error("Low cohesion wings did not reach the rear")
			failures+=1
	if OS.get_cmdline_user_args().size()>0:
		FileAccess.open(OS.get_cmdline_user_args()[0],FileAccess.WRITE).store_string(JSON.stringify(traces))
	print("COHESION failures ",failures)
	quit(int(failures>0))

