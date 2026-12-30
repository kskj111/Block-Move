extends SceneTree

const Soldiers = preload("res://scripts/simulation/soldiers.gd")

func _init():
	var ranks := Soldiers.new()
	ranks.ids = PackedInt32Array([1,2,2,2])
	ranks.radius = PackedFloat32Array([1,1,1,1])
	ranks.p = PackedVector2Array([Vector2.ZERO,Vector2(2,0),Vector2(4,0),Vector2(6,0)])
	ranks.groups = {
		1: {"fill":1.0,"loose":false,"momentum":5.0,"drive":Vector2.RIGHT,"forward":Vector2.RIGHT,"march":3.0},
		2: {"fill":1.0,"r":1.0,"loose":false,"forward":Vector2.LEFT,"mass":5.0,"power":35.0,"march":0.0}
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
	# Put the rider farther from the centerline than the defender.
	# Their individual contact normal points inward on both flanks.
	for angle in [0.0,0.7,PI]:
		var drive := Vector2.RIGHT.rotated(angle)
		ranks.groups[1].drive = drive
		for flank in [-1,1]:
			var outward: Vector2 = drive.orthogonal()*flank
			ranks.p[0] = outward*2.0
			ranks.p[1] = outward+drive*sqrt(3.0)
			var normal := Soldiers._wedge_normal(drive,ranks.p[1],0.9,1.2)
			next.fill(Vector2.ZERO)
			ranks._press_file(0,1,previous,next,[[],[],[],[]],normal)
			if next[1].dot(outward)<=0 or next[1].dot(drive)<=0:
				push_error("Wedge drove defender inward or backward")
				ok = false
	quit(int(not ok))
