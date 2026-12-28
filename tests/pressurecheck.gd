extends SceneTree

const Soldiers = preload("res://scripts/simulation/soldiers.gd")

func _init():
	var ranks := Soldiers.new()
	ranks.ids = PackedInt32Array([1,2,2,2])
	ranks.radius = PackedFloat32Array([1,1,1,1])
	ranks.p = PackedVector2Array([Vector2.ZERO,Vector2(2,0),Vector2(4,0),Vector2(6,0)])
	ranks.groups = {
		1: {"loose":false,"momentum":5.0,"drive":Vector2.RIGHT,"forward":Vector2.RIGHT,"march":3.0},
		2: {"r":1.0,"loose":false,"forward":Vector2.LEFT,"mass":5.0,"power":35.0,"march":0.0}
	}
	var near := [[1],[0,2],[1,3],[2]]
	var previous := 0.0
	for hundredths in range(600,1401):
		var a: Dictionary = ranks.groups[1]
		a.mass = hundredths/100.0
		a.power = 10*(a.mass+2)
		var force := ranks._impact(0,1,near)
		if force<=previous or (hundredths>600 and force-previous>0.002):
			push_error("Discontinuous impact at mass "+str(a.mass))
			quit(1)
			return
		previous = force
	var next := PackedVector2Array()
	next.resize(4)
	ranks._press_file(0,1,previous,next,near)
	var ok := next[1].x>next[2].x and next[2].x>0 and next[1].y==0 and next[3]==Vector2.ZERO
	print("Continuous pressure and local transmission ",ok)
	quit(int(not ok))
