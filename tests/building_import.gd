extends RefCounted
# --solo --building_import [--source=path/to/a/map.jpg] [--advanced]
var main: Node
var failed := false

func run(node: Node, args: Dictionary):
	main = node
	start.call_deferred(args)

func check(ok: bool, label: String):
	if not ok:
		failed = true
		push_error(label)

func start(args: Dictionary):
	var tree := main.get_tree()
	await tree.process_frame
	var path: String = args.get("source","")
	if args.has("join"):
		for i in 200:
			if Game.role==args.side: break
			await tree.create_timer(0.05).timeout
		if Game.role=="gm": print(await Game.load_terrain_from_map(path,true))
		var expected := int(args.expected)
		for i in 400:
			if Game.state.zones.size()==expected: break
			await tree.create_timer(0.05).timeout
		check(Game.role==args.side and Game.state.zones.size()==expected,"network batch count")
		for z in Game.state.zones:
			check(z.type=="building" and z.frontage==2 and z.height==1,"network building record")
		print("BUILDING IMPORT NET ",Game.role," ",Game.state.zones.size()," ", "FAIL" if failed else "PASS")
		tree.quit(int(failed))
		return
	if path.is_empty():
		var img := Image.create(512,512,false,Image.FORMAT_RGBA8)
		img.fill(Color.WHITE)
		img.fill_rect(Rect2i(80,100,24,24),Color("ad472c"))
		img.fill_rect(Rect2i(108,100,24,24),Color("ad472c"))
		img.fill_rect(Rect2i(320,150,100,100),Color("174116"))
		var folder := OS.get_environment("BLOCKMOVE_TEST_DIR")
		path = ("user://" if folder.is_empty() else folder).path_join("building-import-check.png")
		check(img.save_png(path)==OK,"test image")
	if args.has("trees"):
		print(await Game.load_terrain_from_map(path,false,true))
		var n: int = Game.state.zones.size()
		check(n>0,"vegetation detected")
		for zone in Game.state.zones:
			check(zone.type in ["woods","brush"],"vegetation only")
			check(zone.blocks_los==(["hiding"] if zone.type=="woods" else []),"visibility defaults")
		await Game.load_terrain_from_map(path,false,true)
		check(Game.state.zones.size()==n,"vegetation reimport")
		print("VEGETATION IMPORT ", "FAIL" if failed else "PASS")
		tree.quit(int(failed))
		return
	var only := not args.has("advanced")
	var before: int = Game.state.zones.size()
	var start_time := Time.get_ticks_msec()
	var result := await Game.load_terrain_from_map(path,only)
	print(result," ",Time.get_ticks_msec()-start_time,"ms")
	var buildings := []
	var other := []
	for zone in Game.state.zones.slice(before):
		if zone.type=="building":
			buildings.append(zone)
			check(zone.height==1 and zone.frontage==2,"building defaults")
			check(not Geometry2D.triangulate_polygon(zone.poly).is_empty(),"valid outline")
		else: other.append(zone)
	check(not buildings.is_empty(),"detected buildings")
	if only: check(other.is_empty(),"buildings only")
	if not args.has("source"):
		check(buildings.size()==2,"two neighbouring houses")
		var point := Vector2(92,112)*Vector2(Game.state.map.w,Game.state.map.h)/512.0
		check(buildings.any(func(z): return Geometry2D.is_point_in_polygon(point,z.poly)),"board scaling")
		if not only: check(not other.is_empty(),"advanced terrain preserved")
	var overlap := 0
	for zone in buildings:
		var center := Server.Soldiers.Buildings.anchor(zone.poly)
		for z in other:
			if Geometry2D.is_point_in_polygon(center,z.poly):
				overlap += 1
				print("overlap at ",center," with ",z.type)
	check(overlap==0,"roof anchors clear of imported terrain")
	print("Buildings ",buildings.size()," with overlapping terrain at anchor ",overlap)
	if only:
		var n: int = Game.state.zones.size()
		await Game.load_terrain_from_map(path,true)
		check(Game.state.zones.size()==n,"exact reimport adds no duplicates")
	print("BUILDING IMPORT ", "FAIL" if failed else "PASS")
	tree.quit(int(failed))
