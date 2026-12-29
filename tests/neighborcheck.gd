extends SceneTree

# Compare cross-group lists to an ordered scan, including exact reach ties.
const Soldiers = preload("res://scripts/simulation/soldiers.gd")

func _initialize():
	var ranks := Soldiers.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 18904
	for trial in 60:
		ranks.groups.clear()
		ranks.p.clear()
		ranks.radius.clear()
		ranks.ids.clear()
		for id in [7,2,9,1]:
			var n := 1 if id == 7 else 12
			ranks.groups[id] = {"start":ranks.p.size(),"n":n}
			for k in n:
				var at := Vector2(rng.randf_range(-15,15),rng.randf_range(-15,15))
				var r := rng.randf_range(0.25,2.0)
				if k == 0:
					at = Vector2.ZERO if id == 7 else Vector2(10,0)
					r = 2.0
				if k == 1 and id == 9 and trial%2 == 0:
					at = Vector2(100000,-100000)
				ranks.ids.append(id)
				ranks.p.append(at)
				ranks.radius.append(r)
		ranks.dead = {1:true} if trial%3 == 0 else {}
		var skip := {2:true} if trial%5 == 0 else {}
		var near := ranks.neighbors(skip,trial%2 == 1)
		var touching := {}
		for i in ranks.p.size():
			var expected := []
			var actual := []
			for j in near[i]:
				if ranks.ids[i] != ranks.ids[j]: actual.append(j)
			for j in ranks.p.size():
				var a := ranks.ids[i]
				var b := ranks.ids[j]
				if a == b or skip.has(a) or skip.has(b) or ranks.dead.has(a) or ranks.dead.has(b): continue
				var dx := ranks.p[i].x-ranks.p[j].x
				var dy := ranks.p[i].y-ranks.p[j].y
				var reach := (ranks.radius[i]+ranks.radius[j])*2.5
				if dx*dx+dy*dy <= reach*reach:
					expected.append(j)
					touching[a] = true
			if actual != expected:
				push_error("Cross-group order mismatch on trial %d soldier %d" % [trial,i])
				quit(1)
				return
		if ranks._touching_groups != touching:
			push_error("Contact flags differ on trial %d" % trial)
			quit(1)
			return
	print("PASS ordered cross-group neighbors and contact flags")
	quit()
