extends SceneTree

const Defs = preload("res://scripts/defs.gd")

const Sync = preload("res://scripts/net_sync.gd")

func _initialize() -> void:
	var st := Defs.new_state()
	var frames := {}
	for id in range(1, 201):
		st["units"][id] = Defs.new_unit(id, "red", Vector2(id * 5, 200))
		var path := PackedFloat32Array()
		for step in 120:
			path.append_array(PackedFloat32Array([step * 0.05, id * 5 + step, 200, 0]))
		frames[id] = path
	var original := st.duplicate(true)
	st["units"][17]["pos"] = Vector2(300, 500)
	var start := Time.get_ticks_usec()
	var full := PackedByteArray()
	for i in 25:
		full = var_to_bytes(st)
	print("200 units full bytes=", full.size(), " mean encoding us=", (Time.get_ticks_usec() - start) / 25)
	var tl := var_to_bytes({"frames":frames, "duration":6.0, "shots":[]})
	print("playback bytes=", tl.size())
	start = Time.get_ticks_usec()
	var packed := PackedByteArray()
	for i in 25:
		var delta := Sync.changes(original, st)
		packed = Sync.encode(var_to_bytes(delta))
		Sync.patched(original, delta.duplicate(true))
	print("delta bytes=", packed.size(), " mean diff/encode/cache us=", (Time.get_ticks_usec() - start) / 25)
	var playback := Sync.encode(tl)
	print("lossless playback bytes=", playback.size())
	var restored := Sync.patched(original, Sync.decode(packed))
	var ok: bool = original["units"][17]["pos"] == Vector2(85, 200) and restored == st and Sync.decode(playback) == bytes_to_var(tl)
	var hidden := st.duplicate(true)
	hidden["units"].erase(17)
	hidden["units"][18]["speed"] = 23.0
	hidden["units"][19].erase("role")
	hidden["units"][201] = Defs.new_unit(201, "blue", Vector2.ZERO)
	hidden["orders"][201] = {"steps":[]}
	hidden.erase("ask")
	var change := Sync.changes(st, hidden)
	ok = ok and not change["fields"].has("zones") and change["tables"]["units"][17] == null
	ok = ok and Sync.patched(st, Sync.decode(Sync.encode(var_to_bytes(change)))) == hidden
	ok = ok and Sync.patched(hidden, Sync.changes(hidden, st)) == st
	print("round trips: ", ok)
	quit(0 if ok else 1)
