extends SceneTree
const Map = preload("res://scripts/terrain_import_map.gd")
const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
var failed := false
func check(ok: bool, label: String):
	if not ok:
		failed = true
		push_error(label)

func _initialize():
	var state := Defs.new_state()
	var a := Defs.new_unit(1,"red",Vector2(100,200))
	var b := Defs.new_unit(2,"blue",Vector2(300,200))
	for kind in ["woods","brush"]:
		var zone := Defs.new_zone(3,kind,PackedVector2Array([Vector2(180,100),Vector2(220,100),Vector2(220,300),Vector2(180,300)]))
		state.zones = [zone]
		var wd := Sim.make_world(state)
		check(Sim.can_see(wd,a,b,100)==(kind=="brush"),kind+" visibility")
		check(zone.pen_heavy==50 and zone.pen_light==30 and zone.adv_defend==1,kind+" rough defaults")
	for path in OS.get_cmdline_user_args():
		var result := Map.vegetation(Image.load_from_file(path),Vector2(3200,3200))
		print(result.counts)
		var invalid := 0
		var overlaps := 0
		for zone in result.zones:
			if Geometry2D.triangulate_polygon(zone.poly).is_empty(): invalid += 1
			if zone.type=="brush" and result.zones.any(func(z): return z.type=="woods" and Geometry2D.is_point_in_polygon(zone.poly[0],z.poly)): overlaps += 1
		check(invalid==0,"valid outlines")
		for sample in [[300,200,"woods"],[124,180,"woods"],[2310,259,"woods"],[1472,16,"brush"],[1360,260,"brush"],[1650,74,"brush"],[780,657,""],[200,940,""],[1405,219,""],[2000,2600,""]]:
			var kinds := []
			for z in result.zones:
				if Geometry2D.is_point_in_polygon(Vector2(sample[0],sample[1]),z.poly): kinds.append(z.type)
			print(sample,kinds)
			check(kinds==([] if sample[2]=="" else [sample[2]]),"sample "+str(sample))
	quit(int(failed))
