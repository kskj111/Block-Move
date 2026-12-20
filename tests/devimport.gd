extends SceneTree

# Development aid: runs the advanced map importer (TerrainImportMap) on a
# chosen image and saves two views next to each other, so its reading of a map
# can be looked at without opening the game: a colour-coded classification of
# every pixel, and the traced areas drawn over a dimmed copy of the map.
#   Godot_console.exe --headless --path E:\BlockMove -s res://tests/devimport.gd -- <image> <outdir>
# The image goes in whatever format the importer takes; the views come out as
# classify.png and zones.png in outdir.

const TerrainImportMap = preload("res://scripts/terrain_import_map.gd")

const COLORS := {
	TerrainImportMap.GROUND: Color(0.98, 0.98, 0.98),
	TerrainImportMap.WOOD: Color(0.05, 0.35, 0.08),
	TerrainImportMap.WATER: Color(0.15, 0.45, 0.95),
	TerrainImportMap.ROOF: Color(0.85, 0.2, 0.1),
	TerrainImportMap.STONE: Color(0.55, 0.55, 0.62),
	TerrainImportMap.FIELD: Color(0.85, 0.75, 0.2),
	TerrainImportMap.PALE: Color(0.9, 0.85, 0.55),
	TerrainImportMap.INK: Color(0.05, 0.05, 0.05),
}


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var path := args[0] if args.size() > 0 else "C:/Users/Neon Jesus/Downloads/lavoro48 (2).jpg"
	var out := args[1] if args.size() > 1 else "C:/Users/Neon Jesus/AppData/Local/Temp/opencode/maps"
	DirAccess.make_dir_recursive_absolute(out)
	var bytes := FileAccess.get_file_as_bytes(path)
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	match path.get_extension().to_lower():
		"png": err = img.load_png_from_buffer(bytes)
		"jpg", "jpeg": err = img.load_jpg_from_buffer(bytes)
		"webp": err = img.load_webp_from_buffer(bytes)
		"bmp": err = img.load_bmp_from_buffer(bytes)
	if err != OK or img.is_empty():
		print("could not read ", path)
		quit(1)
		return
	print("image %dx%d" % [img.get_width(), img.get_height()])

	var t0 := Time.get_ticks_msec()
	var res := TerrainImportMap.build(img, Vector2(2000.0, 2000.0))
	print("build took %d ms" % (Time.get_ticks_msec() - t0))
	if res.has("error"):
		print("error: ", res["error"])
		quit(1)
		return
	print("zones: %d  %s" % [res["zones"].size(), str(res["counts"])])
	_histo(img)

	var size := 1000
	_class_view(img, size, out.path_join("classify.png"))
	_zone_view(res["zones"], img, size, out.path_join("zones.png"))
	print("saved views in ", out)
	quit()


func _histo(img: Image) -> void:
	var s := img.duplicate() as Image
	s.convert(Image.FORMAT_RGBA8)
	if maxi(s.get_width(), s.get_height()) > 500:
		var f := 500.0 / float(maxi(s.get_width(), s.get_height()))
		s.resize(maxi(8, int(s.get_width() * f)), maxi(8, int(s.get_height() * f)), Image.INTERPOLATE_BILINEAR)
	var bins := {}
	var total := 0
	for y in s.get_height():
		for x in s.get_width():
			var c := s.get_pixel(x, y)
			if c.a < 0.5:
				continue
			var h := int(c.h * 36.0) * 10
			var sat := int(round(c.s * 10.0))
			var val := int(round(c.v * 10.0))
			var key := "%3d %d %d" % [h, sat, val]
			bins[key] = int(bins.get(key, 0)) + 1
			total += 1
	var keys: Array = bins.keys()
	keys.sort_custom(func(a: String, b: String) -> bool: return int(bins[a]) > int(bins[b]))
	print("palette (hue s v, share):")
	for i in mini(28, keys.size()):
		print("   %s  %5.2f%%" % [keys[i], 100.0 * float(bins[keys[i]]) / float(total)])


func _class_view(img: Image, size: int, path: String) -> void:
	var s := img.duplicate() as Image
	s.convert(Image.FORMAT_RGBA8)
	s.resize(size, size, Image.INTERPOLATE_BILINEAR)
	var out := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var c := s.get_pixel(x, y)
			var k: int = TerrainImportMap.GROUND if c.a < 0.5 else TerrainImportMap.classify(Color(c.r, c.g, c.b))
			out.set_pixel(x, y, COLORS[k])
	out.save_png(path)


func _zone_view(zones: Array, img: Image, size: int, path: String) -> void:
	var out := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var s := img.duplicate() as Image
	s.convert(Image.FORMAT_RGBA8)
	s.resize(size, size, Image.INTERPOLATE_BILINEAR)
	for y in size:
		for x in size:
			var c := s.get_pixel(x, y)
			out.set_pixel(x, y, Color(c.r * 0.3 + 0.7, c.g * 0.3 + 0.7, c.b * 0.3 + 0.7))
	var scale := float(size) / 2000.0
	for z: Dictionary in zones:
		var col: Color = Color(1.0, 0.5, 0.05, 0.55) if z["type"] == "rough" else Color(0.05, 0.15, 0.9, 0.65)
		var poly := PackedVector2Array()
		for p: Vector2 in z["poly"]:
			poly.append(p * scale)
		var bb := Rect2(poly[0], Vector2.ZERO)
		for p: Vector2 in poly:
			bb = bb.expand(p)
		var x0 := maxi(0, int(bb.position.x))
		var y0 := maxi(0, int(bb.position.y))
		var x1 := mini(size - 1, int(bb.end.x) + 1)
		var y1 := mini(size - 1, int(bb.end.y) + 1)
		for y in range(y0, y1 + 1):
			for x in range(x0, x1 + 1):
				if Geometry2D.is_point_in_polygon(Vector2(x + 0.5, y + 0.5), poly):
					var c := out.get_pixel(x, y)
					out.set_pixel(x, y, c.lerp(col, col.a))
	out.save_png(path)
