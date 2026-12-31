extends SceneTree

# Headless rules check:
#   Godot_console.exe --headless --path E:\BlockMove -s res://tests/test_sim.gd

const ScenarioData = preload("res://scripts/core/scenario_data.gd")
const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Contours = preload("res://scripts/simulation/contours.gd")
const TerrainImport = preload("res://scripts/terrain_import.gd")
const TerrainImportMap = preload("res://scripts/terrain_import_map.gd")

var fails := 0
var checks := 0


func check(name: String, ok: bool, detail: String = "") -> void:
	checks += 1
	if ok:
		print("  ok    ", name)
	else:
		fails += 1
		print("  FAIL  ", name, "  ", detail)


# 2000 px wide, 100 MU across -> 20 px per MU. Default unit is 6 x 4 MU = 120 x 80 px.
func fresh() -> Dictionary:
	return Defs.new_state()


# The rules checks below were written around a 6 x 4 MU block with 12 MU of
# movement and 8/16/24 MU ranges, so they set those explicitly. The real
# defaults are checked separately in "Defaults".
func legacy(u: Dictionary) -> void:
	u["w"] = 6.0
	u["d"] = 4.0
	for k: String in ["org", "org_max", "morale", "morale_max", "stamina", "stamina_max"]:
		u[k] = 100.0
	u["move"] = 12.0
	u["speed"] = 3.0
	u["ms_short_range"] = 8.0
	u["ms_medium_range"] = 16.0
	u["ms_long_range"] = 24.0
	var dmg := {"short": [12.0, 8.0, 6.0, 4.0], "medium": [8.0, 5.0, 4.0, 2.0], "long": [4.0, 2.0, 2.0, 1.0]}
	for b: String in dmg:
		u["ms_%s_org" % b] = dmg[b][0]
		u["ms_%s_mor" % b] = dmg[b][1]
		u["ma_%s_org" % b] = dmg[b][2] - dmg[b][0]
		u["ma_%s_mor" % b] = dmg[b][3] - dmg[b][1]


func add(st: Dictionary, team: String, pos: Vector2, rot: float) -> Dictionary:
	var id: int = st["next_id"]
	st["next_id"] = id + 1
	var u := Defs.new_unit(id, team, pos)
	u["rot"] = rot
	legacy(u)
	st["units"][id] = u
	return u


func order(st: Dictionary, u: Dictionary, steps: Array, fire: Dictionary = {"mode": "none"}) -> void:
	st["orders"][u["id"]] = {"steps": steps, "fire": fire}


func step(p: Vector2, back: bool = false, face: Variant = null) -> Dictionary:
	return {"p": p, "back": back, "face": face}


func rect_poly(r: Rect2) -> PackedVector2Array:
	return PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])


func check_terrain_polygons() -> void:
	print("Terrain polygons")
	var left := rect_poly(Rect2(0, 0, 4, 4))
	var right := rect_poly(Rect2(6, 0, 4, 4))
	var bridge := rect_poly(Rect2(3, 0, 4, 4))
	var short_ring := PackedVector2Array([Vector2.ZERO, Vector2.ONE])
	check("one valid outline cannot merge", Sim.merge_polys([left, short_ring]).is_empty())
	check("separate areas cannot merge", Sim.merge_polys([left, right]).is_empty())
	var pieces := [left, right, short_ring, bridge]
	var original := pieces.duplicate(true)
	var joined := Sim.merge_polys(pieces)
	check("a later bridge joins both areas", Defs.polys_same_ring(joined, rect_poly(Rect2(0, 0, 10, 4))))
	check("merging preserves input rings and order", pieces == original)
	var outer := rect_poly(Rect2(0, 0, 10, 10))
	var inner := rect_poly(Rect2(2, 2, 2, 2))
	check("an enclosed area keeps the outer boundary", Defs.polys_same_ring(Sim.merge_polys([inner, outer]), outer))
	check("full erasure leaves no pieces", Contours.clip_polygon(inner, outer).is_empty())
	var cut := Contours.clip_polygon(outer, inner)
	check("interior cut leaves the outline intact", cut.size() == 1 and Defs.polys_same_ring(cut[0], outer))
	var strip := rect_poly(Rect2(4, -1, 2, 12))
	var split := Contours.clip_polygon(outer, strip)
	check("split preserves piece order for zone IDs", split.size() == 2 and split == Geometry2D.clip_polygons(outer, strip))
	check("degenerate rings are discarded", Contours.outer_contours([short_ring, left]) == [left])


func check_shared_helpers() -> void:
	print("Shared helpers")
	check("scenario header accepts unversioned state", ScenarioData.has_valid_header({"magic":"BlockMove", "state":{}}))
	for bad in [null, [], {}, {"magic":"BlockMove", "state":[]}, {"magic":"other", "state":{}}]:
		check("invalid scenario header %s" % str(bad), not ScenarioData.has_valid_header(bad))
	var source := Image.create(3, 2, false, Image.FORMAT_RGB8)
	source.fill(Color.RED)
	for ext in ["PNG", "unknown"]:
		var decoded := Image.new()
		check("PNG with extension " + ext, Defs.decode_image_bytes(decoded, source.save_png_to_buffer(), ext)
			and decoded.get_size() == source.get_size() and decoded.get_data() == source.get_data())
	check("JPEG alias", Defs.decode_image_bytes(Image.new(), source.save_jpg_to_buffer(), "JPEG"))
	check("WebP decoding", Defs.decode_image_bytes(Image.new(), source.save_webp_to_buffer(), "webp"))
	check("integer rounding", Defs.fmt_num(-2.004) == "-2" and Defs.fmt_num(0.004) == "0")
	check("decimal precision", Defs.fmt_num(1.204) == "1.2" and Defs.fmt_num(1.206) == "1.21")
	check("finite numeric fields", Defs.num_valid(0) and Defs.num_valid(-1.5))
	for bad in [INF, -INF, NAN, true, "1", null]:
		check("invalid numeric field %s" % str(bad), not Defs.num_valid(bad))
	var p := Vector2(5, 4)
	var rect := PackedVector2Array([Vector2(6, 2), Vector2(6, 6), Vector2(4, 6), Vector2(4, 2)])
	check("line corner order", Sim.form_poly(p, 0, 4, 2, {}) == rect)
	check("square uses larger dimension", Sim.form_poly(p, 0, 4, 2, {"formation":"square"})[0] == Vector2(7, 2))
	var wedge := Sim.form_poly(p, PI / 2, 4, 2, {"formation":"wedge"})
	check("rotated wedge", wedge.size() == 3 and wedge[0].is_equal_approx(Vector2(5, 6))
		and wedge[1].is_equal_approx(Vector2(3.32, 2)))
	check("touching boxes do not overlap", not Sim.obb_overlap(p, 0, 4, 2, p + Vector2(2, 0), 0, 4, 2))
	check("edge included", Sim.seg_hits_box(Vector2(4, 1), Vector2(4, 7), p, 0, 4, 2))
	var reversed := PackedVector2Array([rect[1], rect[0], rect[3], rect[2]])
	check("ring rotation and reversal", Defs.polys_same_ring(rect, reversed))
	check("legacy sight rules", Defs.los_modes({"blocks_los":true}) == ["always"]
		and Defs.los_modes({"blocks_los":["outside", "deep", "always", "unknown"]}) == ["hiding", "always"])
	var cav := {"branch":"cavalry", "heavy":true}
	check("cavalry terrain columns", Sim.class_key(cav, "pen") == "pen_cav"
		and Sim.class_key(cav, "dmg") == "dmg_cav" and Sim.class_key(cav, "stam") == "stam_heavy")
	check("slope elevation", Defs.zone_elevation({"type":"slope", "height":3}) == 2.5)
	check("terrain label", Defs.zone_label(Defs.new_zone(2, "height", rect)) == "Height (level 1)")
	for i in Defs.TEAMS.size():
		var team := Defs.TEAMS[i]
		var u := Defs.new_unit(9, team, p)
		check(team + " defaults", u["name"] == Defs.TEAM_NAMES[team] + " 9" and u["pos"] == p
			and u["rot"] == (0.0 if i % 2 == 0 else PI) and u["move"] == 7.0 and u["speed"] == 3.0)
		Defs.apply_unit_field(u, "branch", "cavalry")
		check(team + " cavalry", u["move"] == 14.0 and u["speed"] == 6.0)
		u["speed"] = 5.0
		Defs.apply_unit_field(u, "branch", "infantry")
		check(team + " custom speed preserved", u["move"] == 14.0 and u["speed"] == 5.0)


func check_unit_fields() -> void:
	var u := Defs.new_unit(1, "red", Vector2.ZERO)
	var keys := []
	var missing := []
	for field: Dictionary in Defs.unit_fields():
		for column in ["k", "k2"]:
			if field.has(column):
				keys.append(field[column])
				if not u.has(field[column]):
					missing.append(field[column])
	check("editor keys exist on a new unit", missing.is_empty(), str(missing))
	check("editor preserves paired fields", keys.slice(0, 10) == ["name", "team", "branch", "heavy", "shielded", "role", "formation", "w", "d", "initiative"])
	check("editor preserves supply fields", keys.slice(-4) == ["supply", "supply_radius", "surplus", "surplus_max"])
	check("damage levels retain ruling order", Defs.DMG_LEVELS == ["overwhelming", "winning", "neutral", "losing", "negligible"])
	check("range bands retain report order", Defs.BANDS == ["short", "medium", "long"])


func check_terrain_effects() -> void:
	var st := fresh()
	var poly := rect_poly(Rect2(100, 100, 80, 80))
	var rough := Defs.new_zone(1, "rough", poly)
	rough["pen_light"] = 200.0
	var low := Defs.new_zone(2, "slope", poly)
	var high := Defs.new_zone(3, "height", poly)
	high["height"] = 3
	st["zones"] = [rough, low, high]
	var wd: Sim.World = Sim.make_world(st)
	var pos := Vector2(130, 130)
	var u := Defs.new_unit(1, "red", pos)
	var info := Sim.terrain_info(wd, pos, u)
	check("stacked terrain caps movement and uses highest climb", info == {"pen":0.9, "stam":0.5, "h":3.0, "climb":2.0})
	check("advantage applies across zone boundary", Sim.defend_bonus(wd, pos, Vector2.ZERO) == 3.0 and Sim.defend_bonus(wd, pos, pos) == 0.0)
	check("height reach uses highest overlapping level", Sim.height_reach(wd, u) == 6.0)
	check("world keeps sight and defence lists separate", wd.blocks.size() == 1 and wd.adv.size() == 2)


func check_supply_tie() -> void:
	var st := fresh()
	var wagon := add(st, "red", Vector2(100, 100), 0)
	wagon["role"] = "wagon"
	wagon["surplus"] = 1.0
	wagon["supply_radius"] = 5.0
	var first := add(st, "red", Vector2(200, 100), 0)
	var second := add(st, "red", first["pos"], 0)
	for u in [first, second]:
		u["role"] = "missile"
		u["ammo"] = 0.0
		u["ammo_max"] = 4.0
	st["units"].erase(first["id"])
	st["units"][first["id"]] = first
	var rows := Sim.run_supply(st)
	check("last supply goes to lowest ID at radius boundary", rows == [{"w":wagon["id"], "u":first["id"], "ammo":4.0, "refilled":false, "left":0.0}])
	check("supply shortage persists", second["ammo"] == 0.0 and Sim.run_supply(st).is_empty())


func check_visibility() -> void:
	var st := fresh()
	var observer := add(st, "red", Vector2(100, 100), 0)
	var target := add(st, "blue", Vector2(200, 100), PI)
	target["role"] = "missile"
	target["ammo"] = 1.0
	var woods := Defs.new_zone(1, "rough", rect_poly(Rect2(180, 80, 40, 40)))
	woods["vision"] = -1.0
	st["zones"] = [woods]
	var wd := Sim.make_world(st)
	var orders := {target["id"]:{"fire":{"mode":"at_will"}}}
	check("hidden target stays concealed without firing", not Sim.can_see(wd, observer, target, 6.0))
	check("firing reveals target at reduced range", Sim.can_see(wd, observer, target, 6.0, orders)
		and not Sim.can_see(wd, observer, target, 5.99, orders))
	target["ammo"] = 0.0
	check("empty quiver cannot reveal a hidden unit", not Sim.can_see(wd, observer, target, 6.0, orders))


func check_scenario_upgrade() -> void:
	const Manager = preload("res://scripts/server/scenario_manager.gd")
	check("empty scenario rejected", Manager.decode(PackedByteArray()).has("error"))
	var file := {"magic":"BlockMove", "version":2, "state":{}}
	var buf := StreamPeerBuffer.new()
	buf.put_var(file)
	check("newer scenario rejected", Manager.decode(buf.data_array).get("error") == "That scenario file is from a newer version of BlockMove.")
	file.erase("version")
	buf = StreamPeerBuffer.new()
	buf.put_var(file)
	check("unversioned scenario accepted", Manager.decode(buf.data_array).has("scenario"))
	var old := {"units":{7:{"team":"blue", "ammo":2.5}}, "phase":"move", "zones":[{"id":12, "poly":rect_poly(Rect2(0, 0, 3, 4)), "blocks_los":true}]}
	var upgraded := Manager.upgrade(old)
	check("legacy state retains unit data", upgraded["units"][7]["ammo"] == 2.5 and upgraded["units"][7]["team"] == "blue")
	var legacy_unit: Dictionary = upgraded["units"][7]
	check("older scenarios get route avoidance defaults", not legacy_unit["avoid_friendly"] and not legacy_unit["avoid_enemy"]
		and legacy_unit["avoid_impassable"] and not legacy_unit["avoid_difficult"])
	legacy_unit["avoid_friendly"] = true
	legacy_unit["avoid_enemy"] = true
	legacy_unit["avoid_impassable"] = false
	legacy_unit["avoid_difficult"] = true
	var restored := Manager.upgrade(bytes_to_var(var_to_bytes(upgraded)))
	check("saved avoidance overrides survive upgrade", restored["units"][7] == legacy_unit)
	check("legacy state resumes in plot with unique ID", upgraded["phase"] == "plot" and upgraded["next_id"] == 13)
	check("legacy sight flag upgraded", upgraded["zones"][0]["blocks_los"] == ["always"])


func check_shooting_bands() -> void:
	var u := Defs.new_unit(1, "red", Vector2.ZERO)
	u["ms_short_on"] = false
	check("disabled band does not fall through", Sim.band_for(u, 6.0) == -1 and Sim.band_for(u, 6.01) == 1)
	check("maximum range inclusive", Sim.band_for(u, 18.0) == 2 and Sim.band_for(u, 18.01) == -1)
	u["shielded"] = true
	var target: Sim.Mover = Sim.make_mover(Sim.make_world(fresh()), u, [])
	check("shield protects front only in line", Sim.armoured_against(Vector2.RIGHT, target) and not Sim.armoured_against(Vector2.LEFT, target))
	target.u["formation"] = "square"
	check("square shield protects rear", Sim.armoured_against(Vector2.LEFT, target))


func check_melee_order() -> void:
	var units := {1:{"initiative":-2.0}, 2:{"initiative":3.0}, 3:{"initiative":3.0}, 4:{"initiative":7.0}}
	var fights := [{"a":3, "b":2}, {"a":3, "b":1}, {"a":2, "b":1}, {"a":1, "b":4}]
	Sim.sort_engagements(fights, units)
	check("initiative ties use both IDs without swapping attackers", fights == [{"a":1, "b":4}, {"a":2, "b":1}, {"a":3, "b":1}, {"a":3, "b":2}])
	check("missing initiative defaults to zero", Sim.initiative_of(units, 5) == 0.0)


func check_movement_preview() -> void:
	var st := fresh()
	var u := add(st, "red", Vector2(500, 500), 0)
	var path := [step(Vector2(600, 500))]
	var original := u.duplicate(true)
	var wd: Sim.World = Sim.make_world(st)
	var preview := Sim.walk(wd, u, path)
	var limited := Sim.walk(wd, u, path, 0.0)
	check("preview preserves unit dictionary", u == original)
	check("empty movement budget stays put", limited["end_pos"] == u["pos"] and not limited["complete"])
	order(st, u, path)
	var result := Sim.run(st)
	check("unopposed preview matches resolution", preview["complete"] and preview["end_pos"].is_equal_approx(result["final"][u["id"]]["pos"]))


func check_turn_resolution() -> void:
	var st := fresh()
	var u := add(st, "red", Vector2(300, 300), 0)
	order(st, u, [step(Vector2(430, 300))])
	var expected := Sim.run(st.duplicate(true))
	var ctx: Sim.MoveCtx = Sim.start_move(st)
	var partial := Sim.step_move(ctx, false, Sim.DT * 3)
	check("partial resolution stops after three ticks", partial.is_empty() and ctx.tick == 3)
	var result := Sim.step_move(ctx)
	check("resumed turn matches uninterrupted resolution", result == expected)


func check_filtered_views() -> void:
	const Views = preload("res://scripts/server/state_sync.gd")
	var st := fresh()
	st["map"]["spot_mu"] = 5.0
	add(st, "red", Vector2(100, 100), 0)
	add(st, "green", Vector2(300, 100), 0)
	add(st, "blue", Vector2(380, 100), 0)
	add(st, "blue", Vector2(900, 100), 0)
	st["allies"] = [["red", "green"]]
	st["phase"] = "paused"
	st["budgets"] = {1:0.5, 2:0.7, 3:0.1, 4:0.2}
	st["editing"] = {1:true, 2:true, 4:true}
	st["orders"] = {1:{}, 2:{}, 3:{}, 4:{}}
	st["log"] = ["public", "seen", "hidden"]
	var meta := [{}, {"units":[1, 3]}, {"units":[3, 4]}]
	var original := st.duplicate(true)
	var view := Views.state_for(st, meta, "red")
	check("allies spot nearby enemies only", view["units"].size() == 3 and view["units"].has(3) and not view["units"].has(4))
	check("paused player receives only own orders and budgets", view["orders"] == {1:{}} and view["budgets"] == {1:0.5} and view["editing"] == {1:true})
	check("log drops events involving concealed units", view["log"] == ["public", "seen"])
	check("spectator receives no orders", Views.state_for(st, meta, "spectator")["orders"].is_empty())
	check("GM view preserves authoritative state", Views.state_for(st, meta, "gm") == original and st == original)


func check_charges() -> void:
	var st := fresh()
	var a := Defs.new_unit(1, "red", Vector2(300, 500))
	var b := Defs.new_unit(2, "blue", Vector2(850, 500))
	st["units"] = {1:a, 2:b}
	a["move"] = 60.0
	a["speed"] = 8.0
	a["turn_speed"] = 180.0
	st["orders"][1] = {"steps":[], "charge":2, "fire":{"mode":"none"}}
	var ctx := Sim.start_move(st)
	check("open charge goes straight to the enemy", ctx.by_id[1].steps.size() == 1)
	var wall := Defs.new_zone(1, "impassable", rect_poly(Rect2(500, 420, 60, 250)))
	st["zones"] = [wall]
	ctx = Sim.start_move(st)
	var path: Array = ctx.by_id[1].steps
	check("charge takes shorter side around wall", path.size() >= 3 and path[0]["p"].y < 420, str(path))
	var result := Sim.step_move(ctx)
	var end: Vector2 = result["final"][1]["pos"]
	check("detour reaches target without passing through it", end.x > 750 and end.x < 850 and result["final"][1]["halted"], str(end))
	var frames: PackedFloat32Array = result["frames"][1]
	var clear := true
	for i in range(0, frames.size(), 4):
		if Sim.hits_impassable(ctx.wd, Vector2(frames[i+1], frames[i+2]), frames[i+3], 60, 40):
			clear = false
	check("charge footprint stays clear of wall", clear)
	wall["poly"] = rect_poly(Rect2(500, 0, 60, 1400))
	check("sealed route holds position", Sim.run(st)["final"][1]["pos"] == a["pos"])
	var mud := Defs.new_zone(3, "rough", rect_poly(Rect2(400, 440, 320, 120)))
	mud["pen_light"] = 90.0
	st["zones"] = [mud]
	ctx = Sim.start_move(st)
	check("fast detour beats crossing slow ground", ctx.by_id[1].steps.size() > 1)
	mud["pen_light"] = 1.0
	check("slight slowdown does not warrant detour", Sim.start_move(st).by_id[1].steps.size() == 1)
	st["zones"] = [Defs.new_zone(4, "impassable", rect_poly(Rect2(872, 300, 50, 350)))]
	a["d"] = 5.0
	check("larger attacker can reach enemy against a wall", Sim.run(st)["final"][1]["halted"])
	a["d"] = 2.0
	st["zones"] = []
	a["move"] = 4.0
	result = Sim.run(st)
	check("charge respects movement allowance", absf(result["final"][1]["moved"] - 4.0) < 0.01)
	a["move"] = 60.0
	st["map"]["spot_mu"] = 28.0
	ctx = Sim.start_move(st)
	ctx.by_id[2].pos = Vector2(1200, 900)
	Sim.step_move(ctx, false, 0.5)
	check("charge does not track a concealed target", ctx.by_id[1].charge_goal == Vector2(850, 500))
	st["map"]["spot_mu"] = 0.0
	b["rot"] = PI / 2
	order(st, b, [step(Vector2(850, 600))])
	ctx = Sim.start_move(st)
	var saved := Sim.checkpoint(ctx)
	Sim.step_move(ctx, false, 1.0)
	check("charge tracks lateral movement", ctx.by_id[1].charge_goal.y > 530)
	var ahead: Vector2 = ctx.by_id[1].pos
	Sim.rewind_to(ctx, saved, 1.0)
	check("charge rewind reproduces moving target", ctx.by_id[1].pos.is_equal_approx(ahead))
	result = Sim.step_move(ctx)
	check("moving enemy intercepted", result["final"][1]["halted"] and result["final"][1]["pos"].y > 565, str(result["final"][1]))
	st["allies"] = [["red", "blue"]]
	check("new alliance invalidates charge", Sim.start_move(st).by_id[1].done)
	st["allies"] = []
	a["formation"] = "square"
	check("square cannot charge", Sim.start_move(st).by_id[1].done)
	a["formation"] = "line"
	a["role"] = "missile"
	check("missile cannot charge", Sim.start_move(st).by_id[1].done)


func check_avoidance() -> void:
	const Charge = preload("res://scripts/simulation/charge.gd")
	var st := fresh()
	var a := Defs.new_unit(1, "red", Vector2(300, 500))
	var target := Defs.new_unit(2, "blue", Vector2(850, 500))
	var block := Defs.new_unit(3, "green", Vector2(550, 500))
	block["rot"] = PI / 4.0
	st["units"] = {1:a, 2:target, 3:block}
	st["allies"] = [["red", "green"]]
	st["orders"][1] = {"steps":[], "charge":2, "fire":{"mode":"none"}}
	a["move"] = 60.0
	a["speed"] = 8.0
	a["turn_speed"] = 180.0
	for friendly in [true, false]:
		block["team"] = "green" if friendly else "blue"
		var key := "avoid_friendly" if friendly else "avoid_enemy"
		a[key] = false
		var ctx := Sim.start_move(st)
		check(key + " off plots straight through", ctx.by_id[1].steps.size() == 1)
		var result := Sim.step_move(ctx)
		check(key + " off keeps collision rules", result["final"][1]["pos"].x < 550)
		a[key] = true
		ctx = Sim.start_move(st)
		var preview := Charge.preview(ctx.wd, ctx.by_id[1], 2, st["units"])
		check(key + " preview matches server detour", preview.size() > 1 and preview == ctx.by_id[1].steps)
		result = Sim.step_move(ctx)
		check(key + " gets past blocker to chosen target", result["final"][1]["pos"].x > 750 and result["final"][1]["halted"], str(result["final"][1]))
	block["pos"] = Vector2(550, 200)
	var live := Sim.start_move(st)
	Sim.step_move(live, false, 0.1)
	live.by_id[3].pos = Vector2(550, 500)
	Sim.step_move(live, false, 0.3)
	check("moving obstacle changes charge despite stationary target", live.by_id[1].steps.size() > 1)
	live.by_id[3].pos = Vector2(550, 200)
	Sim.step_move(live, false, 0.5)
	check("cleared lane restores direct charge", live.by_id[1].steps.size() == 1)
	block["pos"] = Vector2(550, 500)
	st["map"]["spot_mu"] = 40.0
	var woods := Defs.new_zone(1, "rough", rect_poly(Rect2(500, 430, 100, 140)))
	woods["pen_light"] = 0.0
	st["zones"] = [woods]
	# The allied spotter sees the target from the far side of the wood.
	st["units"][4] = Defs.new_unit(4, "green", Vector2(900, 750))
	check("hidden enemy cannot influence a charge", Sim.start_move(st).by_id[1].steps.size() == 1)
	st["map"]["spot_mu"] = 0.0
	st["units"].erase(3)
	st["units"].erase(4)
	a["avoid_difficult"] = true
	check("rough ground avoided even without slowdown", Sim.start_move(st).by_id[1].steps.size() > 1)
	st["zones"] = [Defs.new_zone(1, "slope", woods["poly"])]
	check("stamina-cost terrain avoided", Sim.start_move(st).by_id[1].steps.size() > 1)
	a["avoid_difficult"] = false
	check("optional difficult ground crossed normally", Sim.start_move(st).by_id[1].steps.size() == 1)
	st["zones"] = [Defs.new_zone(1, "impassable", woods["poly"])]
	a["avoid_impassable"] = false
	var direct := Sim.start_move(st)
	check("impassable avoidance off removes detour", direct.by_id[1].steps.size() == 1)
	check("impassable terrain remains solid", Sim.step_move(direct)["final"][1]["pos"].x < 500)
	a["avoid_impassable"] = true
	check("impassable avoidance on plots detour", Sim.start_move(st).by_id[1].steps.size() > 1)


func check_close_detour() -> void:
	var st := fresh()
	var a := Defs.new_unit(1, "red", Vector2(300, 500))
	var b := Defs.new_unit(2, "red", Vector2(342, 500))
	st["units"] = {1:a, 2:b}
	a["avoid_friendly"] = true
	var goal := Vector2(430, 500)
	var steps := [step(goal)]
	order(st, a, steps)
	var preview := Sim.walk(Sim.make_world(st), a, steps)
	var result := Sim.run(st)
	check("tight detour pays for backing up before turning", preview["ghost_back"][0] and preview["ghosts"][0][0].x < 300 and not preview["complete"])
	check("tight detour matches the server at normal allowance", result["final"][1]["pos"].is_equal_approx(preview["end_pos"]) and result["final"][2]["pos"] == b["pos"])
	a["move"] = 80.0
	result = Sim.run(st)
	check("tight detour reaches the far side with sufficient allowance", result["final"][1]["pos"] == goal and result["final"][2]["pos"] == b["pos"])
	a["back"] = 0.0
	check("no free reverse when backing is disabled", not Sim.walk(Sim.make_world(st), a, steps)["detoured"])


func check_pending_routes() -> void:
	var st := fresh()
	var a := Defs.new_unit(1, "red", Vector2(300, 500))
	var b := Defs.new_unit(2, "red", Vector2(550, 500))
	st["units"] = {1:a, 2:b}
	a["avoid_friendly"] = true
	a["move"] = 80.0
	a["speed"] = 8.0
	var goal: Vector2 = b["pos"]
	var steps := [step(goal)]
	order(st, a, steps)
	var preview := Sim.walk(Sim.make_world(st), a, steps)
	var ctx := Sim.start_move(st)
	var end: Vector2 = Sim.step_move(ctx)["final"][1]["pos"]
	check("occupied destination stays queued with a safe approach", preview["route_pending"] and end == preview["end_pos"]
		and end.x > a["pos"].x and end.x < goal.x and steps[0]["p"] == goal and ctx.by_id[1].waiting_route)
	b["move"] = 40.0
	b["rot"] = PI / 2
	order(st, b, [step(Vector2(550, 850))])
	check("manual route resumes when the ally vacates the goal", Sim.run(st)["final"][1]["pos"] == goal)
	st["zones"] = [Defs.new_zone(1, "rough", rect_poly(Rect2(475, 400, 150, 200)))]
	a["avoid_difficult"] = true
	b["team"] = "blue"
	var beyond := Vector2(850, 500)
	preview = Sim.walk(Sim.make_world(st), a, [step(goal), step(beyond)])
	check("a waypoint in avoided ground bends around it to the next point", preview["detoured"] and preview["complete"] and preview["end_pos"] == beyond)
	st["orders"][1] = {"steps":[], "charge":2, "fire":{"mode":"none"}}
	ctx = Sim.start_move(st)
	var saved := Sim.checkpoint(ctx)
	check("charge waits while its target is in avoided ground", ctx.by_id[1].waiting_route)
	var result := Sim.step_move(ctx)
	check("charge replans when the target leaves avoided ground", result["final"][1]["halted"] and result["final"][1]["pos"] != a["pos"])
	Sim.rewind_to(ctx, saved, saved["t"])
	check("rewinding a pending charge repeats the interception", Sim.step_move(ctx)["final"] == result["final"])


func check_manual_avoidance() -> void:
	var st := fresh()
	var a := Defs.new_unit(1, "red", Vector2(300, 500))
	var b := Defs.new_unit(2, "red", Vector2(550, 500))
	st["units"] = {1:a, 2:b}
	check("only impassable terrain checked by default", a["avoid_impassable"] and not a["avoid_friendly"] and not a["avoid_enemy"] and not a["avoid_difficult"])
	a["move"] = 80.0
	a["back"] = 80.0
	a["avoid_friendly"] = true
	var goal := Vector2(850, 500)
	var steps := [step(goal), step(Vector2(900, 500))]
	steps[1]["face"] = PI / 2.0
	order(st, a, steps)
	var preview := Sim.walk(Sim.make_world(st), a, steps)
	check("manual route detours and preserves two checkpoints", preview["detoured"] and preview["complete"] and steps.size() == 2 and preview["ghosts"][-2][0] == goal)
	var ctx := Sim.start_move(st)
	Sim.step_move(ctx, false, 0.5)
	var saved := Sim.checkpoint(ctx)
	var result := Sim.step_move(ctx)
	check("manual route ends at requested facing", result["final"][1]["pos"] == steps[1]["p"] and is_equal_approx(result["final"][1]["rot"], PI / 2))
	Sim.rewind_to(ctx, saved, saved["t"])
	check("rewound detour keeps remaining checkpoints", Sim.step_move(ctx)["final"] == result["final"])
	a["pos"] = Vector2(300, 500)
	a["rot"] = PI
	b["team"] = "blue"
	var reverse := [step(goal, true)]
	order(st, a, reverse)
	check("friendly setting leaves enemy contact possible", not Sim.walk(Sim.make_world(st), a, reverse)["detoured"])
	a["avoid_enemy"] = true
	preview = Sim.walk(Sim.make_world(st), a, reverse)
	result = Sim.run(st)
	check("reverse detours keep reverse movement on every leg", preview["detoured"] and not preview["ghost_back"].has(false)
		and result["final"][1]["pos"] == goal and result["final"][1]["moved_fwd"] == 0.0)
	st["units"].erase(2)
	var zone := Defs.new_zone(4, "impassable", rect_poly(Rect2(475, 400, 75, 200)))
	st["zones"] = [zone]
	check("manual move avoids wall by default", Sim.run(st)["final"][1]["pos"] == goal)
	a["avoid_impassable"] = false
	check("manual move stops against wall with detour disabled", Sim.run(st)["final"][1]["pos"].x < 475)
	zone["type"] = "rough"
	a["avoid_difficult"] = true
	check("manual detour avoids difficult terrain", Sim.walk(Sim.make_world(st), a, reverse)["detoured"])
	a["avoid_difficult"] = false
	check("manual move through optional terrain remains straight", not Sim.walk(Sim.make_world(st), a, reverse)["detoured"])
	st["zones"] = []
	st["units"][2] = b
	b["team"] = "red"
	b["pos"] = a["pos"] + Vector2(40, 0)
	st["welds"] = [[1, 2]]
	check("welded members move as one body", Sim.walk(Sim.make_world(st), a, reverse)["complete"])


func check_mutual_blockers() -> void:
	var a := Sim.Mover.new()
	var b := Sim.Mover.new()
	var ref_a: WeakRef = weakref(a)
	var ref_b: WeakRef = weakref(b)
	a.stopped_by = b
	b.stopped_by = a
	check("mutual blockers stay visible during movement",a.stopped_by==b and b.stopped_by==a)
	a = null
	b = null
	check("mutual blockers release after movement",ref_a.get_ref()==null and ref_b.get_ref()==null)


func _init() -> void:
	check_mutual_blockers()
	check_manual_avoidance()
	check_pending_routes()
	check_close_detour()
	check_avoidance()
	check_charges()
	check_filtered_views()
	check_turn_resolution()
	check_movement_preview()
	check_melee_order()
	check_shooting_bands()
	check_scenario_upgrade()
	check_visibility()
	check_supply_tie()
	check_terrain_effects()
	check_unit_fields()
	check_terrain_polygons()
	check_shared_helpers()
	print("Movement")
	var st := fresh()
	var a := add(st, "red", Vector2(500, 500), 0.0)
	order(st, a, [step(Vector2(700, 500))])
	var res := Sim.run(st)
	var fp: Vector2 = res["final"][a["id"]]["pos"]
	check("forward move reaches checkpoint", fp.distance_to(Vector2(700, 500)) < 0.6, str(fp))

	st = fresh()
	a = add(st, "red", Vector2(200, 500), 0.0)
	order(st, a, [step(Vector2(1900, 500))])
	res = Sim.run(st)
	fp = res["final"][a["id"]]["pos"]
	check("move is capped at 12 MU (240 px)", absf(fp.x - 440.0) < 1.0, str(fp))
	check("capped move takes 4 seconds at 3 MU/s", absf(float(res["duration"]) - 4.0) < 0.2, str(res["duration"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 900), 0.0)
	order(st, a, [step(Vector2(500, 100))])
	res = Sim.run(st)
	fp = res["final"][a["id"]]["pos"]
	check("90 degree turn costs 2 MU (10 MU left = 200 px)", absf(fp.y - 700.0) < 1.5, str(fp))
	check("unit now faces up", absf(angle_difference(res["final"][a["id"]]["rot"], -PI / 2)) < 0.01)

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	order(st, a, [step(Vector2(100, 500), true)])
	res = Sim.run(st)
	fp = res["final"][a["id"]]["pos"]
	check("backward move capped at 4 MU (80 px), no turn", absf(fp.x - 420.0) < 1.0 and absf(res["final"][a["id"]]["rot"]) < 0.01, str(fp))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	order(st, a, [step(Vector2(600, 500), false, PI / 2), step(Vector2(600, 560))])
	res = Sim.run(st)
	fp = res["final"][a["id"]]["pos"]
	check("checkpoint chain: move, turn, move", fp.distance_to(Vector2(600, 560)) < 0.6, str(fp))

	var wd := Sim.make_world(st)
	var wk := Sim.walk(wd, a, [step(Vector2(1900, 500))])
	check("walk preview clips to reach", not wk["complete"] and absf(wk["end_pos"].x - 740.0) < 1.0, str(wk["end_pos"]))

	print("Terrain")
	st = fresh()
	a = add(st, "red", Vector2(200, 500), 0.0)
	var z := Defs.new_zone(1, "rough", rect_poly(Rect2(0, 0, 2000, 1400)))
	z["pen_light"] = 50.0
	z["stam_light"] = 2.0
	st["zones"].append(z)
	order(st, a, [step(Vector2(1900, 500))])
	res = Sim.run(st)
	fp = res["final"][a["id"]]["pos"]
	check("50% movement penalty halves distance", absf(fp.x - 320.0) < 1.0, str(fp))
	check("stamina cost 2 per MU over 6 MU = 12", absf(float(res["final"][a["id"]]["stam"]) - 12.0) < 0.2, str(res["final"][a["id"]]["stam"]))

	st = fresh()
	a = add(st, "red", Vector2(200, 500), 0.0)
	st["zones"].append(Defs.new_zone(1, "impassable", rect_poly(Rect2(400, 0, 100, 1400))))
	order(st, a, [step(Vector2(700, 500))])
	res = Sim.run(st)
	fp = res["final"][a["id"]]["pos"]
	check("impassable terrain stops the block at its edge", absf(fp.x + 40.0 - 400.0) < 3.0, str(fp))

	st = fresh()
	a = add(st, "red", Vector2(200, 500), 0.0)
	z = Defs.new_zone(1, "height", rect_poly(Rect2(300, 0, 600, 1400)))
	z["climb_light"] = 7.0
	st["zones"].append(z)
	order(st, a, [step(Vector2(400, 500))])
	res = Sim.run(st)
	check("climbing onto height costs stamina once", absf(float(res["final"][a["id"]]["stam"]) - 7.0) < 0.01, str(res["final"][a["id"]]["stam"]))

	print("Collision and melee")
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	var b := add(st, "blue", Vector2(800, 500), PI)
	order(st, a, [step(Vector2(800, 500))])
	order(st, b, [step(Vector2(500, 500))])
	res = Sim.run(st)
	var fa: Dictionary = res["final"][a["id"]]
	var fb: Dictionary = res["final"][b["id"]]
	var gap: float = (fb["pos"].x - 40.0) - (fa["pos"].x + 40.0)
	check("head-on units deadlock", fa["halted"] and fb["halted"])
	check("deadlocked units touch without overlapping", gap > -0.1 and gap < 1.0, str(gap))
	check("they meet in the middle", absf(fa["pos"].x - 610.0) < 2.0, str(fa["pos"]))
	a["pos"] = fa["pos"]
	b["pos"] = fb["pos"]
	var eng := Sim.find_engagements(st)
	check("front to front is a mutual fight", eng.size() == 1 and eng[0]["mutual"], str(eng))

	st = fresh()
	a = add(st, "red", Vector2(500, 300), PI / 2)
	b = add(st, "blue", Vector2(500, 500), 0.0)
	order(st, a, [step(Vector2(500, 500))])
	res = Sim.run(st)
	a["pos"] = res["final"][a["id"]]["pos"]
	a["rot"] = res["final"][a["id"]]["rot"]
	eng = Sim.find_engagements(st)
	check("front into side is a one-sided flank attack", eng.size() == 1 and not eng[0]["mutual"] and eng[0]["kind"] == "flank" and eng[0]["a"] == a["id"], str(eng))

	st = fresh()
	a = add(st, "red", Vector2(300, 500), 0.0)
	b = add(st, "blue", Vector2(500, 500), 0.0)
	order(st, a, [step(Vector2(500, 500))])
	res = Sim.run(st)
	a["pos"] = res["final"][a["id"]]["pos"]
	eng = Sim.find_engagements(st)
	check("front into back is a one-sided rear attack", eng.size() == 1 and not eng[0]["mutual"] and eng[0]["kind"] == "rear" and eng[0]["a"] == a["id"], str(eng))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(500, 621), 0.0)
	eng = Sim.find_engagements(st)
	check("side by side units do not fight", eng.is_empty(), str(eng))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "red", Vector2(660, 500), 0.0)
	a["speed"] = 6.0
	order(st, a, [step(Vector2(740, 500))])
	order(st, b, [step(Vector2(900, 500))])
	res = Sim.run(st)
	check("friendly column follows without deadlock",
		not res["final"][a["id"]]["halted"] and res["final"][a["id"]]["pos"].distance_to(Vector2(740, 500)) < 1.0,
		str(res["final"][a["id"]]))

	# Allies may clip one another slightly, so a tight move does not jam.
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	var ally := add(st, "red", Vector2(800, 618), 0.0)
	order(st, a, [step(Vector2(740, 500))])
	res = Sim.run(st)
	check("an ally may overlap a little at the edges",
		absf(res["final"][a["id"]]["pos"].x - 740.0) < 1.0, str(res["final"][a["id"]]["pos"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	ally = add(st, "red", Vector2(700, 500), 0.0)
	order(st, a, [step(Vector2(900, 500))])
	res = Sim.run(st)
	check("but never through a friend squarely in the way",
		res["final"][a["id"]]["pos"].x < 640.0 and res["final"][ally["id"]]["pos"].x > 690.0,
		str([res["final"][a["id"]]["pos"], res["final"][ally["id"]]["pos"]]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(620, 500), PI)
	b["back_speed"] = 3.0
	order(st, a, [step(Vector2(560, 500))])
	order(st, b, [step(Vector2(700, 500), true)])
	res = Sim.run(st)
	check("a unit backing away fast enough is not pinned", not res["final"][b["id"]]["halted"], str(res["final"][b["id"]]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(585, 500), PI)
	z = Defs.new_zone(1, "height", rect_poly(Rect2(560, 0, 1000, 1400)))
	z["dmg_light"] = 5.0
	st["zones"].append(z)
	var z2 := Defs.new_zone(2, "rough", rect_poly(Rect2(0, 0, 560, 1400)))
	z2["name"] = "Forest"
	z2["dmg_light"] = 3.0
	st["zones"].append(z2)
	eng = Sim.find_engagements(st)
	check("uneven elevation is reported", eng.size() == 1 and eng[0]["a_elev"] == 0 and eng[0]["b_elev"] == 1, str(eng))
	check("rough terrain is reported for the unit in it", eng.size() == 1 and eng[0]["a_rough"] == ["Forest"] and eng[0]["b_rough"].is_empty(), str(eng))
	check("penalties: uphill + rough for red, none for blue", eng.size() == 1 and eng[0]["a_pen"] == 8.0 and eng[0]["b_pen"] == 0.0, str(eng))

	print("Missiles")
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(800, 500), PI)
	order(st, a, [], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	var rep: Array = res["missile"]
	check("target 15 MU away is hit at medium range", rep.size() == 1 and rep[0]["band"] == "medium" and rep[0]["org"] == 8.0, str(rep))

	order(st, b, [step(Vector2(640, 500))])
	res = Sim.run(st)
	rep = res["missile"]
	check("target that closes in takes short-range damage", rep.size() == 1 and rep[0]["band"] == "short", str(rep))

	st["orders"].erase(b["id"])
	var c := add(st, "red", Vector2(650, 500), 0.0)
	res = Sim.run(st)
	check("a block in the way screens the target", res["missile"].is_empty(), str(res["missile"]))

	z = Defs.new_zone(1, "height", rect_poly(Rect2(400, 400, 180, 200)))
	st["zones"].append(z)
	res = Sim.run(st)
	check("height lets the shooter fire over the screen", res["missile"].size() == 1, str(res["missile"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(500, 800), PI)
	order(st, a, [], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	check("front-arc unit cannot shoot sideways", res["missile"].is_empty(), str(res["missile"]))
	a["front_only"] = false
	res = Sim.run(st)
	check("all-round unit can", res["missile"].size() == 1, str(res["missile"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(800, 400), PI)
	c = add(st, "blue", Vector2(800, 600), PI)
	order(st, a, [], {"mode": "area", "rect": Rect2(700, 300, 300, 400)})
	res = Sim.run(st)
	rep = res["missile"]
	check("overwatch splits damage between targets in the area", rep.size() == 2 and rep[0]["org"] == 4.0 and rep[1]["org"] == 4.0, str(rep))

	order(st, a, [step(Vector2(520, 500))], {"mode": "area", "rect": Rect2(700, 300, 300, 400)})
	res = Sim.run(st)
	check("unit that cannot shoot while moving still fires once it has moved", res["missile"].size() == 2, str(res["missile"]))
	a["shoot_moving"] = true
	res = Sim.run(st)
	check("unit that can shoot while moving fires", res["missile"].size() == 2, str(res["missile"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(1100, 500), PI)
	order(st, a, [], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	check("target beyond long range is not hit", res["missile"].is_empty(), str(res["missile"]))
	order(st, a, [step(Vector2(740, 500))], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	check("moving block shoots at what has come into range after its move",
		res["missile"].size() == 1 and res["missile"][0]["band"] == "long", str(res["missile"]))
	a["shoot_moving"] = true
	res = Sim.run(st)
	check("same for a block that can shoot while moving", res["missile"].size() == 1 and res["missile"][0]["band"] == "long", str(res["missile"]))

	print("Slopes and defender's advantage")
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(585, 500), PI)
	z = Defs.new_zone(1, "slope", rect_poly(Rect2(560, 0, 1000, 1400)))
	z["height"] = 2
	z["dmg_light"] = 4.0
	st["zones"].append(z)
	eng = Sim.find_engagements(st)
	check("a slope sits half a level below its height", eng.size() == 1 and eng[0]["a_elev"] == 0.0 and eng[0]["b_elev"] == 1.5, str(eng))
	check("fighting up a slope carries its damage penalty", eng.size() == 1 and eng[0]["a_pen"] == 4.0 and eng[0]["b_pen"] == 0.0, str(eng))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(900, 500), PI)
	c = add(st, "blue", Vector2(650, 500), PI)
	order(st, a, [], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	check("a block on low ground screens the target", res["missile"].is_empty(), str(res["missile"]))
	z = Defs.new_zone(1, "slope", rect_poly(Rect2(400, 400, 200, 200)))
	st["zones"].append(z)
	res = Sim.run(st)
	check("a shooter on a slope fires over a screen", res["missile"].size() == 1, str(res["missile"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(585, 500), PI)
	z = Defs.new_zone(1, "rough", rect_poly(Rect2(400, 400, 160, 200)))
	z["adv_defend"] = 5.0
	st["zones"].append(z)
	eng = Sim.find_engagements(st)
	check("defender's advantage goes to the block inside the area only", eng.size() == 1 and eng[0]["a_adv"] == 5.0 and eng[0]["b_adv"] == 0.0, str(eng))
	b["pos"] = Vector2(545, 500)
	a["pos"] = Vector2(460, 500)
	eng = Sim.find_engagements(st)
	check("no advantage when both stand inside the area", eng.size() == 1 and eng[0]["a_adv"] == 0.0 and eng[0]["b_adv"] == 0.0, str(eng))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(800, 500), PI)
	z = Defs.new_zone(1, "rough", rect_poly(Rect2(400, 400, 200, 200)))
	z["adv_defend"] = 3.0
	st["zones"].append(z)
	order(st, a, [], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	rep = res["missile"]
	check("defender's terrain advantage adds only to organization damage (8 + 3)", rep.size() == 1 and rep[0]["org"] == 11.0 and rep[0]["mor"] == 5.0, str(rep))

	_check_supply_chain()
	print("Ammunition, fire at will and supply")
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(800, 500), PI)
	order(st, a, [], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	check("a missile block with ammo fires", res["missile"].size() == 1, str(res["missile"]))
	a["ammo"] = 0.0
	res = Sim.run(st)
	check("a block out of ammo does not, whatever its orders", res["missile"].is_empty(), str(res["missile"]))
	a["ammo"] = 1.0
	res = Sim.run(st)
	check("one point of ammo is enough for a shot", res["missile"].size() == 1, str(res["missile"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(800, 500), PI)
	c = add(st, "blue", Vector2(800, 580), PI)
	order(st, a, [], {"mode": "at_will"})
	res = Sim.run(st)
	rep = res["missile"]
	check("fire at will shoots every enemy in range", rep.size() == 2, str(rep))
	check("and splits the damage evenly between them",
		rep.size() == 2 and rep[0]["split"] == 2 and rep[1]["split"] == 2 and rep[0]["org"] == 4.0 and rep[0]["mor"] == 2.5, str(rep))
	c["pos"] = Vector2(200, 500)
	res = Sim.run(st)
	check("but not one behind the front arc", res["missile"].size() == 1, str(res["missile"]))
	a["front_only"] = false
	res = Sim.run(st)
	check("an all-round block shoots at the one behind as well", res["missile"].size() == 2, str(res["missile"]))

	var gun := add(st, "red", Vector2(500, 500), 0.0)
	var wagon := add(st, "red", Vector2(580, 500), 0.0)
	st = fresh()
	gun = add(st, "red", Vector2(500, 500), 0.0)
	gun["role"] = "missile"
	gun["ammo"] = 1.0
	wagon = add(st, "red", Vector2(580, 500), 0.0)
	wagon["role"] = "wagon"
	var rows := Sim.run_supply(st)
	check("a wagon refills a missile block in range to full", rows.size() == 1 and gun["ammo"] == 5.0, str([rows, gun["ammo"]]))
	check("and spends 1 surplus for it", wagon["surplus"] == 5.0, str(wagon["surplus"]))
	rows = Sim.run_supply(st)
	check("a block already full is left alone", rows.is_empty(), str(rows))
	gun["ammo"] = 0.0
	wagon["surplus"] = 0.0
	rows = Sim.run_supply(st)
	check("a wagon with no surplus gives nothing", rows.is_empty() and gun["ammo"] == 0.0, str([rows, gun["ammo"]]))
	wagon["surplus"] = 2.0
	wagon["pos"] = Vector2(1400, 500)
	rows = Sim.run_supply(st)
	check("a block out of the radius is not supplied", rows.is_empty() and gun["ammo"] == 0.0, str(rows))
	var carrier := add(st, "red", Vector2(440, 500), 0.0)
	carrier["supply"] = true
	carrier["surplus"] = 1.0
	rows = Sim.run_supply(st)
	check("a block ticked as carrying supplies can resupply too", rows.size() == 1 and gun["ammo"] == 5.0 and carrier["surplus"] == 0.0, str([rows, gun["ammo"]]))
	wagon["pos"] = Vector2(540, 500)
	rows = Sim.run_supply(st)
	check("a supply block's own surplus refills beside a wagon", rows.size() == 1 and carrier["surplus"] == 6.0 and wagon["surplus"] == 1.0, str([rows, carrier["surplus"]]))
	var carrier2 := add(st, "red", Vector2(400, 500), 0.0)
	carrier2["supply"] = true
	carrier2["surplus"] = 0.0
	wagon["pos"] = Vector2(1400, 500)
	rows = Sim.run_supply(st)
	check("a supply block does not refill another's surplus: only a wagon does", carrier2["surplus"] == 0.0, str([rows, carrier2["surplus"]]))
	carrier["supply_radius"] = 0.0
	rows = Sim.run_supply(st)
	check("a supply radius of 0 reaches nobody", rows.is_empty() and carrier2["surplus"] == 0.0, str(rows))

	print("Missile damage against cavalry")
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	a["mc_medium_org"] = 5.0
	a["mc_medium_mor"] = 3.0
	a["mc_short_org"] = 1.0
	a["mc_short_mor"] = 0.5
	b = add(st, "blue", Vector2(800, 500), PI)
	b["branch"] = "cavalry"
	order(st, a, [], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	rep = res["missile"]
	check("a cavalry target takes the medium-range cavalry damage", rep.size() == 1 and rep[0]["band"] == "medium" and rep[0]["org"] == 13.0 and rep[0]["mor"] == 8.0, str(rep))
	check("and the report carries the modifier", rep.size() == 1 and rep[0]["cav"] == Vector2(5.0, 3.0), str(rep[0].get("cav")))
	b["pos"] = Vector2(620, 500)
	res = Sim.run(st)
	rep = res["missile"]
	check("at short range it takes the short-range cavalry damage", rep.size() == 1 and rep[0]["band"] == "short" and rep[0]["org"] == 13.0 and rep[0]["mor"] == 8.5, str(rep))
	b["pos"] = Vector2(800, 500)
	b["branch"] = "infantry"
	res = Sim.run(st)
	rep = res["missile"]
	check("an infantry target does not", rep.size() == 1 and rep[0]["org"] == 8.0 and rep[0]["cav"] == Vector2.ZERO, str(rep))

	print("Unit terrain modifiers")
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(585, 500), PI)
	z = Defs.new_zone(1, "rough", rect_poly(Rect2(400, 400, 200, 200)))
	z["dmg_light"] = 3.0
	st["zones"].append(z)
	eng = Sim.find_engagements(st)
	check("rough terrain penalises the block in it", eng.size() == 1 and eng[0]["a_pen"] == 3.0, str(eng))
	a["terr_rough"] = 2.0
	eng = Sim.find_engagements(st)
	check("a block's own rough bonus cancels part of it", eng.size() == 1 and eng[0]["a_pen"] == 1.0, str(eng))
	a["terr_rough"] = -4.0
	eng = Sim.find_engagements(st)
	check("and a penalty of its own adds to it", eng.size() == 1 and eng[0]["a_pen"] == 7.0, str(eng))
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(585, 500), PI)
	st["zones"].append(Defs.new_zone(1, "height", rect_poly(Rect2(400, 400, 200, 200))))
	a["terr_height"] = 3.0
	eng = Sim.find_engagements(st)
	check("a block's own bonus applies in a height area it stands in", eng.size() == 1 and eng[0]["a_pen"] == -3.0, str(eng))

	print("Routing")
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(700, 500), PI)
	a["morale"] = 0.0
	res = Sim.run(st)
	fa = res["final"][a["id"]]
	check("a block with no morale turns and runs from the enemy", fa["pos"].x < 345.0 and fa["pos"].x > 335.0 and absf(absf(fa["rot"]) - PI) < 0.02, str(fa))
	check("it runs along a straight line", absf(fa["pos"].y - 500.0) < 1.0, str(fa["pos"]))

	order(st, a, [step(Vector2(700, 500))])
	res = Sim.run(st)
	check("a routing block ignores its orders", res["final"][a["id"]]["pos"].x < 345.0, str(res["final"][a["id"]]["pos"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(500, 300), PI)
	a["morale"] = 0.0
	res = Sim.run(st)
	check("it runs directly away, wherever the enemy is", res["final"][a["id"]]["pos"].y > 640.0 and absf(res["final"][a["id"]]["pos"].x - 500.0) < 1.0, str(res["final"][a["id"]]["pos"]))

	st = fresh()
	a = add(st, "red", Vector2(40, 500), 0.0)
	b = add(st, "blue", Vector2(300, 500), PI)
	a["morale"] = 0.0
	res = Sim.run(st)
	check("a routing block stops at the map edge", res["final"][a["id"]]["pos"].x >= -1.0, str(res["final"][a["id"]]["pos"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(700, 500), PI)
	var f := add(st, "red", Vector2(380, 500), 0.0)
	a["morale"] = 0.0
	res = Sim.run(st)
	fa = res["final"][a["id"]]
	var ff: Dictionary = res["final"][f["id"]]
	check("a block cannot rout through a friend", fa["pos"].x - 40.0 >= ff["pos"].x + 40.0 - 0.5 and fa["pos"].x < 499.0, str([fa["pos"], ff["pos"]]))

	# Packed against the friend behind it, the block swings into it as it turns.
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(800, 300), PI)
	f = add(st, "red", Vector2(420, 500), 0.0)
	a["morale"] = 0.0
	res = Sim.run(st)
	fa = res["final"][a["id"]]
	ff = res["final"][f["id"]]
	check("nor through one it is packed against, having turned into it",
		fa["pos"].distance_to(Vector2(500, 500)) < 30.0 and not Sim.obb_overlap(fa["pos"], fa["rot"], 120.0, 80.0, ff["pos"], ff["rot"], 120.0, 80.0),
		str([fa["pos"], ff["pos"]]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(585, 500), PI)
	f = add(st, "red", Vector2(420, 500), 0.0)
	a["morale"] = 0.0
	res = Sim.run(st)
	fa = res["final"][a["id"]]
	check("nor when the enemy at its front leaves it no room to turn", fa["pos"].distance_to(Vector2(500, 500)) < 5.0, str(fa["pos"]))

	# A block that cannot get past what is in its way shoves it a little.
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(700, 500), PI)
	f = add(st, "red", Vector2(380, 500), 0.0)
	a["morale"] = 0.0
	res = Sim.run(st)
	fa = res["final"][a["id"]]
	ff = res["final"][f["id"]]
	check("a blocked routing block shoves the friend in its way", absf(ff["pos"].x - 370.0) < 1.0, str(ff["pos"]))
	check("but not far enough to get through this turn",
		fa["pos"].x - 40.0 >= ff["pos"].x + 40.0 - 0.5 and fa["pos"].x < 499.0, str([fa["pos"], ff["pos"]]))

	# A friend that only clips the run is nudged out of the way, not straight back.
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(700, 500), PI)
	f = add(st, "red", Vector2(380, 590), 0.0)
	a["morale"] = 0.0
	res = Sim.run(st)
	ff = res["final"][f["id"]]
	check("a friend that only clips the run is nudged aside", ff["pos"].y > 591.0 and ff["pos"].x < 379.0, str(ff["pos"]))
	var free := false
	for i in 6:
		for uid: int in res["final"]:
			st["units"][uid]["pos"] = res["final"][uid]["pos"]
			st["units"][uid]["rot"] = res["final"][uid]["rot"]
		st["orders"] = {}
		res = Sim.run(st)
		free = free or res["final"][a["id"]]["pos"].x < 380.0
	check("and a few turns later it gets away", free, str(res["final"][a["id"]]["pos"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(700, 500), PI)
	f = add(st, "red", Vector2(500, 380), 0.0)
	a["morale"] = 0.0
	res = Sim.run(st)
	check("a friend beside the run is left alone", res["final"][f["id"]]["pos"] == Vector2(500, 380), str(res["final"][f["id"]]["pos"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(600, 500), PI)
	c = add(st, "blue", Vector2(340, 500), PI)
	a["morale"] = 0.0
	res = Sim.run(st)
	check("and shoves an enemy in its way just the same", absf(res["final"][c["id"]]["pos"].x - 330.0) < 1.0, str(res["final"][c["id"]]["pos"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(585, 500), PI)
	add(st, "red", Vector2(500, 380), 0.0)
	add(st, "red", Vector2(488, 620), 0.0)
	a["morale"] = 0.0
	res = Sim.run(st)
	check("friends at its sides do not hold it in the line", res["final"][a["id"]]["pos"].x < 345.0, str(res["final"][a["id"]]["pos"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(700, 500), PI)
	a["morale"] = 0.0
	order(st, a, [], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	check("a routing block does not shoot", res["missile"].is_empty(), str(res["missile"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(700, 500), PI)
	a["morale"] = 0.0
	var rw := Sim.walk_rout(Sim.make_world(st), st["units"], a)
	check("the rout preview matches", absf(rw["end_pos"].x - 340.0) < 6.0, str(rw["end_pos"]))

	print("Turning in a block")
	st = fresh()
	var line: Array = []
	for i in 3:
		var lu := add(st, "red", Vector2(500, 500 + 120 * i), 0.0)
		order(st, lu, [step(lu["pos"], false, PI / 2)])
		line.append(lu)
	res = Sim.run(st)
	var turned := true
	for lu: Dictionary in line:
		if absf(angle_difference(res["final"][lu["id"]]["rot"], PI / 2)) > 0.02:
			turned = false
	check("a line of blocks packed side by side turns together", turned, str(res["final"]))

	st = fresh()
	var col: Array = []
	for i in 3:
		var cu := add(st, "red", Vector2(500 + 80 * i, 500), 0.0)
		order(st, cu, [step(cu["pos"], false, PI / 2)])
		col.append(cu)
	res = Sim.run(st)
	turned = true
	for cu: Dictionary in col:
		if absf(angle_difference(res["final"][cu["id"]]["rot"], PI / 2)) > 0.02:
			turned = false
	check("so does a packed column, which would overlap if turned in place", turned, str(res["final"]))
	var clear := true
	for i in 3:
		for j in range(i + 1, 3):
			var pa: Dictionary = res["final"][col[i]["id"]]
			var pb: Dictionary = res["final"][col[j]["id"]]
			if Sim.obb_overlap(pa["pos"], pa["rot"], 120.0, 80.0, pb["pos"], pb["rot"], 120.0, 80.0):
				clear = false
	check("and the blocks are eased apart so none overlap afterwards", clear, str(res["final"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "red", Vector2(540, 500), 0.0)
	res = Sim.run(st)
	check("blocks the GM placed overlapping are left where they are",
		res["final"][a["id"]]["pos"] == Vector2(500, 500) and res["final"][b["id"]]["pos"] == Vector2(540, 500), str(res["final"]))

	print("Edge movement")
	for facing: float in [-PI / 2.0, PI / 2.0, PI]:
		st = fresh()
		a = add(st, "red", Vector2(300, 500), 0.0)
		a["branch"] = "cavalry"
		a["move"] = 30.0
		var offset := 112 if facing == PI else 92
		b = add(st, "blue", Vector2(500, 500 + offset), facing)
		order(st, a, [step(Vector2(700, 500))])
		res = Sim.step_move(Sim.start_move(st), true)
		var hits: Array = res.get("ride_bys", [])
		check("one ride by, correct face %s" % facing, hits.size() == 1 and hits[0].front == (facing < 0.0), str(hits))
		check("no edge melee", not res.has("contacts") and res.final[a.id].pos.x > 699.0)
		var fought_ctx := Sim.start_move(st)
		fought_ctx.fought[Sim._pair_key(a.id, b.id)] = true
		check("no ride by against an enemy already fought", Sim.step_move(fought_ctx, true).ride_bys.is_empty())
		fought_ctx.fought.clear()
		a["branch"] = "infantry"
		res = Sim.step_move(Sim.start_move(st), true)
		check("infantry can skim without damage", not res.has("contacts") and res.ride_bys.is_empty() and res.final[a.id].pos.x > 699.0)
	st = fresh()
	a = add(st, "red", Vector2(300, 500), 0.0)
	a["branch"] = "cavalry"
	b = add(st, "blue", Vector2(500, 608), PI)
	order(st, a, [step(Vector2(700, 500))])
	check("deeper collision still engages", Sim.step_move(Sim.start_move(st), true).has("contacts"))
	b["pos"] = Vector2(500, 612)
	b["team"] = "red"
	res = Sim.run(st)
	check("40 percent slower only during friendly overlap", absf(res.final[a.id].moved - 9.6) < 0.1 and res.ride_bys.is_empty(), str(res.final[a.id]))

	print("Breakthrough and pursuit")
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["branch"] = "cavalry"
	a["move"] = 20.0
	a["speed"] = 6.0
	b = add(st, "blue", Vector2(700, 500), PI)
	b["morale"] = 0.0
	order(st, a, [step(Vector2(1000, 500))])
	res = Sim.run(st)
	check("cavalry rides through a routed block and fights it",
		res["overruns"].size() == 1 and res["overruns"][0]["a"] == a["id"] and res["overruns"][0]["b"] == b["id"], str(res["overruns"]))
	check("routed overlap slows cavalry without a ride by", res.ride_bys.is_empty() and res.final[a.id].moved < 19.0)
	a["pass_penalty"] = 0.0
	res = Sim.run(st)
	check("and is not held up by it", not res["final"][a["id"]]["halted"] and res["final"][a["id"]]["pos"].x > 880.0, str(res["final"][a["id"]]))

	# The routed block is pinned against a friend, and the cavalry rides over it into that friend.
	st = fresh()
	a = add(st, "red", Vector2(300, 500), 0.0)
	a["branch"] = "cavalry"
	a["move"] = 30.0
	a["speed"] = 6.0
	b = add(st, "blue", Vector2(700, 500), PI)
	b["morale"] = 0.0
	c = add(st, "blue", Vector2(820, 500), PI)
	order(st, a, [step(Vector2(1100, 500))])
	res = Sim.run(st)
	fa = res["final"][a["id"]]
	fb = res["final"][b["id"]]
	check("cavalry does not shove a routed block through the friend behind it",
		fb["pos"].x < 745.0 + Sim.FRIEND_SLACK * 20.0 and res["final"][c["id"]]["pos"].x <= 830.5,
		str([fb["pos"], res["final"][c["id"]]["pos"]]))
	check("and still rides on to meet that friend", fa["halted"] and absf(fa["pos"].x - 740.0) < 2.0 and res["overruns"].size() == 1, str([fa, res["overruns"]]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["branch"] = "infantry"
	b = add(st, "blue", Vector2(700, 500), PI)
	b["morale"] = 0.0
	b["move"] = 0.0
	order(st, a, [step(Vector2(1000, 500))])
	res = Sim.run(st)
	check("infantry is stopped by a routed block as usual", res["final"][a["id"]]["halted"] and res["overruns"].is_empty(), str(res["final"][a["id"]]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(760, 500), PI)
	order(st, a, [step(Vector2(1000, 500))])
	res = Sim.run(st)
	check("a block held up by an enemy keeps the rest of its orders", res["leftover"].has(a["id"]) and res["leftover"][a["id"]]["steps"].size() == 1, str(res["leftover"]))
	var stopped: Vector2 = res["final"][a["id"]]["pos"]
	a["pos"] = stopped
	a["rot"] = res["final"][a["id"]]["rot"]
	b["morale"] = 0.0
	var follow := Sim.run_pursuit(st, res["leftover"], {})
	check("newly broken block waits for next movement", follow["final"][b["id"]]["pos"] == b.pos, str(follow["final"][b["id"]]))
	var cleared := st.duplicate(true)
	cleared.units.erase(b.id)
	var resumed := Sim.run_pursuit(cleared, res.leftover, {})
	check("once the enemy is gone it presses on in the pursuit step", resumed.moved and resumed.final[a.id].pos.x > stopped.x + 20.0, str(resumed.final))
	var simultaneous := Sim.start_move(st)
	Sim.step_move(simultaneous,false,0.2)
	check("routing and ordered movement start together", simultaneous.by_id[b.id].pos.x>b.pos.x and simultaneous.by_id[a.id].pos.x>stopped.x)
	var already := Sim.run_pursuit(st, {}, {b["id"]: true})
	check("a block that already ran this turn does not run again", already["final"][b["id"]]["pos"] == Vector2(760, 500), str(already["final"][b["id"]]))

	print("Touching")
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "red", Vector2(600, 500), 0.0)
	var wdt := Sim.make_world(st)
	check("blocks 100 px apart do not touch", not Sim.touching(wdt, a, b))
	check("so they are not one mass", not Sim.all_touching(wdt, st["units"], [a["id"], b["id"]]))
	b["pos"] = Vector2(590, 500)
	check("blocks within the link gap touch", Sim.touching(wdt, a, b))
	check("and form one mass", Sim.all_touching(wdt, st["units"], [a["id"], b["id"]]))
	st = fresh()
	var c1 := add(st, "red", Vector2(400, 500), 0.0)
	var c2 := add(st, "red", Vector2(490, 500), 0.0)
	var c3 := add(st, "red", Vector2(580, 500), 0.0)
	check("a touching chain is one mass", Sim.all_touching(wdt, st["units"], [c1["id"], c2["id"], c3["id"]]))
	c3["pos"] = Vector2(900, 500)
	check("a block away from the chain breaks the mass", not Sim.all_touching(wdt, st["units"], [c1["id"], c2["id"], c3["id"]]))

	print("Welded clusters on the move")
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "red", Vector2(500, 600), 0.0)
	a["speed"] = 6.0
	b["speed"] = 1.5
	st["welds"] = [[a["id"], b["id"]]]
	order(st, a, [step(Vector2(740, 500))])
	order(st, b, [step(Vector2(740, 600))])
	res = Sim.run(st)
	var fr_a: PackedFloat32Array = res["frames"][a["id"]]
	var fr_b: PackedFloat32Array = res["frames"][b["id"]]
	var gap_at := func(fr: PackedFloat32Array, t: float) -> Vector2:
		var at := Vector2(fr[1], fr[2])
		var i := 0
		while i < fr.size() and fr[i] <= t:
			at = Vector2(fr[i + 1], fr[i + 2])
			i += 4
		return at
	var mid_gap: float = absf(gap_at.call(fr_a, 1.0).x - gap_at.call(fr_b, 1.0).x)
	check("a welded cluster holds its shape all the way, at the speed of the leading block", mid_gap < 1.0, str(mid_gap))
	check("and both blocks arrive", absf(res["final"][a["id"]]["pos"].x - 740.0) < 1.0 and absf(res["final"][b["id"]]["pos"].x - 740.0) < 1.0, str(res["final"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "red", Vector2(500, 600), 0.0)
	var wall := add(st, "blue", Vector2(760, 600), PI)
	st["welds"] = [[a["id"], b["id"]]]
	order(st, a, [step(Vector2(900, 500))])
	order(st, b, [step(Vector2(900, 600))])
	res = Sim.run(st)
	check("a welded cluster stops as one when a block of it is held up",
		res["final"][a["id"]]["halted"] and res["final"][b["id"]]["halted"]
		and absf(res["final"][a["id"]]["pos"].x - res["final"][b["id"]]["pos"].x) < 1.0
		and res["final"][a["id"]]["pos"].x < 700.0,
		str([res["final"][a["id"]], res["final"][b["id"]]]))
	check("and the block that was stopped is the one that met the enemy", res["final"][b["id"]]["pos"].x < 700.0, str(res["final"][b["id"]]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "red", Vector2(500, 600), 0.0)
	add(st, "blue", Vector2(500, 200), PI)
	st["welds"] = [[a["id"], b["id"]]]
	b["morale"] = 0.0
	order(st, a, [step(Vector2(740, 500))])
	res = Sim.run(st)
	check("a block of a weld that is routing runs on its own",
		res["final"][b["id"]]["pos"].y > 640.0 and absf(res["final"][a["id"]]["pos"].x - 740.0) < 1.0,
		str([res["final"][a["id"]]["pos"], res["final"][b["id"]]["pos"]]))

	print("Terrain from a marker image")
	check("a gold road counts as impassable", TerrainImport.marker_index(200, 170, 0) == 0, str(TerrainImport.marker_index(200, 170, 0)))
	check("white counts as a height", TerrainImport.marker_index(255, 255, 255) == 4, str(TerrainImport.marker_index(255, 255, 255)))
	check("grey and black count as nothing",
		TerrainImport.marker_index(128, 128, 128) == -1 and TerrainImport.marker_index(0, 0, 0) == -1)
	# A 40 x 40 marker, painted on nothing: green on the left, blue on the
	# right, a red stripe cutting the green in two, white in the blue corner.
	var mark := Image.create(40, 40, false, Image.FORMAT_RGBA8)
	mark.fill(Color(0, 0, 0, 0))
	for y in 40:
		for x in 40:
			if x < 15:
				mark.set_pixel(x, y, Color(0.2, 0.75, 0.2))
			elif x > 25:
				mark.set_pixel(x, y, Color(0.15, 0.3, 0.85))
	for x in range(2, 13):
		mark.set_pixel(x, 20, Color(0.85, 0.1, 0.1))
	for y in range(30, 38):
		for x in range(28, 38):
			mark.set_pixel(x, y, Color(1, 1, 1, 1))
	var built := TerrainImport.build(mark, Vector2(2000, 2000))
	check("the marker image is traced into zones", not built.has("error") and built["zones"].size() >= 4, str(built.get("counts")))
	var kinds := {}
	for zn: Dictionary in built["zones"]:
		kinds[zn["type"]] = int(kinds.get(zn["type"], 0)) + 1
	check("green becomes rough and blue becomes slope", kinds.get("rough", 0) >= 1 and kinds.get("slope", 0) >= 1, str(kinds))
	check("red becomes horrible", kinds.get("horrible", 0) >= 1, str(kinds))
	check("white becomes a height", kinds.get("height", 0) >= 1, str(kinds))
	check("and the unpainted background is left alone", not kinds.has("impassable"), str(kinds))
	var scaled := true
	for zn: Dictionary in built["zones"]:
		for p: Vector2 in zn["poly"]:
			if p.x < 0.0 or p.x > 2000.0 or p.y < 0.0 or p.y > 2000.0:
				scaled = false
	check("the zones come back in map coordinates", scaled, str(built["zones"][0]["poly"]))

	print("Terrain from a painted map")
	# A small painted map: white paper with a wood, a lone tree, a ploughed
	# field, a house, a boulder and a river on it. Everything painted is a
	# feature and the white is open ground.
	var paint := Image.create(1200, 900, false, Image.FORMAT_RGBA8)
	paint.fill(Color(1, 1, 1))
	paint.fill_rect(Rect2i(100, 100, 200, 200), Color(0.09, 0.25, 0.08))
	paint.fill_rect(Rect2i(360, 120, 7, 7), Color(0.09, 0.25, 0.08))
	paint.fill_rect(Rect2i(100, 500, 300, 200), Color(0.85, 0.77, 0.62))
	paint.fill_rect(Rect2i(600, 500, 24, 24), Color(0.67, 0.27, 0.16))
	paint.fill_rect(Rect2i(750, 300, 8, 8), Color(0.45, 0.47, 0.52))
	paint.fill_rect(Rect2i(900, 100, 60, 400), Color(0.70, 0.83, 0.95))
	var built_map := TerrainImportMap.build(paint, Vector2(1200, 900))
	check("the painted map reads", not built_map.has("error") and not built_map["zones"].is_empty(), str(built_map.get("error")))
	var covers := func(p: Vector2, t: String) -> bool:
		for zn: Dictionary in built_map["zones"]:
			if zn["type"] == t and Geometry2D.is_point_in_polygon(p, zn["poly"]):
				return true
		return false
	check("a wood reads as Woods", covers.call(Vector2(200, 200), "woods"), str(built_map["counts"]))
	check("a lone painted tree reads as Woods", covers.call(Vector2(363, 123), "woods"), str(built_map["counts"]))
	check("a ploughed field reads as rough", covers.call(Vector2(250, 600), "rough"), str(built_map["counts"]))
	check("a house reads as a building without rough ground", covers.call(Vector2(612, 512), "building") and not covers.call(Vector2(612, 512), "rough"), str(built_map["counts"]))
	check("a boulder reads as impassable", covers.call(Vector2(754, 304), "impassable"), str(built_map["counts"]))
	check("a river reads as impassable", covers.call(Vector2(930, 300), "impassable"), str(built_map["counts"]))
	check("and the white paper is left open",
		not covers.call(Vector2(700, 800), "rough") and not covers.call(Vector2(700, 800), "impassable"), str(built_map["counts"]))

	print("Missile range from high ground")
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(1000, 500), PI)
	order(st, a, [], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	check("a target just beyond long range is out of reach", res["missile"].is_empty(), str(res["missile"]))
	z = Defs.new_zone(1, "height", rect_poly(Rect2(400, 400, 200, 200)))
	z["height"] = 2
	st["zones"].append(z)
	res = Sim.run(st)
	check("standing two levels up adds 4 MU of reach", res["missile"].size() == 1 and res["missile"][0]["band"] == "long", str(res["missile"]))
	check("and the sheet says where the reach came from", res["missile"].size() == 1 and float(res["missile"][0]["reach"]) == 4.0, str(res["missile"][0].get("reach")))

	# Shooting up at a target on higher ground loses reach, level for level.
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(800, 500), PI)
	order(st, a, [], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	check("before any ground is involved, 15 MU is medium range", res["missile"].size() == 1 and res["missile"][0]["band"] == "medium" and float(res["missile"][0]["up"]) == 0.0, str(res["missile"]))
	z = Defs.new_zone(1, "height", rect_poly(Rect2(700, 300, 300, 400)))
	z["height"] = 1
	st["zones"].append(z)
	res = Sim.run(st)
	check("shooting one level up costs 2 MU of reach, so 15 MU is long range", res["missile"].size() == 1 and res["missile"][0]["band"] == "long", str(res["missile"]))
	check("and the sheet says where the reach went", float(res["missile"][0]["up"]) == 2.0, str(res["missile"][0].get("up")))
	b["pos"] = Vector2(780, 500)
	res = Sim.run(st)
	check("one level up, 14 MU is exactly on the medium edge", res["missile"].size() == 1 and res["missile"][0]["band"] == "medium", str(res["missile"]))
	z["height"] = 2
	res = Sim.run(st)
	check("two levels up it falls to long range", res["missile"].size() == 1 and res["missile"][0]["band"] == "long" and float(res["missile"][0]["up"]) == 4.0, str(res["missile"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(820, 500), PI)
	order(st, a, [], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	check("16 MU is medium range on the flat", res["missile"].size() == 1 and res["missile"][0]["band"] == "medium", str(res["missile"]))
	z = Defs.new_zone(1, "slope", rect_poly(Rect2(700, 300, 300, 400)))
	z["height"] = 1
	st["zones"].append(z)
	res = Sim.run(st)
	check("a slope half a level up costs 1 MU, enough to drop it to long range", res["missile"].size() == 1 and res["missile"][0]["band"] == "long" and float(res["missile"][0]["up"]) == 1.0, str(res["missile"]))

	st = fresh()
	a = add(st, "red", Vector2(800, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(1300, 500), PI)
	order(st, a, [], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	check("a target at 25 MU is beyond reach from low ground", res["missile"].is_empty(), str(res["missile"]))
	z = Defs.new_zone(1, "height", rect_poly(Rect2(700, 300, 300, 400)))
	z["height"] = 2
	st["zones"].append(z)
	res = Sim.run(st)
	check("but standing on a height shooting down gets the reach, with no penalty", res["missile"].size() == 1 and res["missile"][0]["band"] == "long" and float(res["missile"][0]["up"]) == 0.0, str(res["missile"]))

	print("Terrain that blocks line of sight")
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(900, 500), PI)
	order(st, a, [], {"mode": "target", "target": b["id"]})
	z = Defs.new_zone(1, "impassable", rect_poly(Rect2(650, 400, 60, 200)))
	st["zones"].append(z)
	res = Sim.run(st)
	check("impassable terrain blocks sight from both sides by default", res["missile"].is_empty(), str(res["missile"]))
	z["blocks_los"] = []
	res = Sim.run(st)
	check("and with that switched off the shot goes through", res["missile"].size() == 1, str(res["missile"]))
	z["blocks_los"] = "always"
	res = Sim.run(st)
	check("marking it as blocking stops the shot", res["missile"].is_empty(), str(res["missile"]))
	var high := Defs.new_zone(2, "height", rect_poly(Rect2(400, 400, 150, 200)))
	high["height"] = 2
	st["zones"].append(high)
	res = Sim.run(st)
	check("but not from high ground", res["missile"].size() == 1, str(res["missile"]))
	st["zones"].erase(high)
	# A block inside an area that blocks the outside can shoot out of it.
	z["blocks_los"] = "hiding"
	z["poly"] = rect_poly(Rect2(400, 400, 160, 200))
	res = Sim.run(st)
	check("a block inside can shoot out of an area that blocks from outside", res["missile"].size() == 1, str(res["missile"]))
	b["pos"] = Vector2(680, 500)
	z["poly"] = rect_poly(Rect2(640, 400, 60, 200))
	res = Sim.run(st)
	check("but nothing outside can shoot in", res["missile"].is_empty(), str(res["missile"]))
	z["blocks_los"] = "none"
	res = Sim.run(st)
	check("and with it switched off the shot is allowed", res["missile"].size() == 1, str(res["missile"]))

	print("Areas that block the outside")
	st = fresh()
	a = add(st, "red", Vector2(600, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(900, 500), PI)
	b["role"] = "missile"
	z = Defs.new_zone(1, "rough", rect_poly(Rect2(400, 400, 400, 200)))
	z["blocks_los"] = "hiding"
	st["zones"].append(z)
	order(st, a, [], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	check("a block inside shoots out through it", res["missile"].size() == 1, str(res["missile"]))
	st = fresh()
	a = add(st, "red", Vector2(400, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(800, 500), PI)
	z = Defs.new_zone(1, "rough", rect_poly(Rect2(550, 400, 100, 200)))
	z["blocks_los"] = "hiding"
	st["zones"].append(z)
	order(st, a, [], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	check("and two blocks outside it are cut off from each other", res["missile"].is_empty(), str(res["missile"]))
	z["poly"] = rect_poly(Rect2(550, 900, 100, 100))
	res = Sim.run(st)
	check("and once it is out of the way they see each other", res["missile"].size() == 1, str(res["missile"]))

	print("Areas a block can hide in while it keeps quiet")
	st = fresh()
	a = add(st, "red", Vector2(400, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(700, 500), PI)
	b["role"] = "missile"
	z = Defs.new_zone(1, "rough", rect_poly(Rect2(650, 400, 150, 200)))
	z["blocks_los"] = "hiding"
	st["zones"].append(z)
	order(st, a, [], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	check("a block keeping quiet inside is hidden", res["missile"].is_empty(), str(res["missile"]))
	order(st, b, [], {"mode": "target", "target": a["id"]})
	res = Sim.run(st)
	var seen := false
	for row: Dictionary in res["missile"]:
		if row["s"] == a["id"] and row["t"] == b["id"]:
			seen = true
	check("but once it shoots back it can be seen", seen, str(res["missile"]))
	order(st, b, [], {"mode": "none"})
	res = Sim.run(st)
	check("and keeping quiet again it disappears", res["missile"].is_empty(), str(res["missile"]))

	print("Reading the ways an area blocks sight")
	check("an area can carry more than one way of blocking",
		Defs.los_modes({"blocks_los": ["always", "hiding"]}).size() == 2, str(Defs.los_modes({"blocks_los": ["always", "hiding"]})))
	check("an old single answer is read, with the retired ones folded in",
		Defs.los_modes({"blocks_los": "deep"}) == ["hiding"] and Defs.los_modes({"blocks_los": "outside"}) == ["hiding"],
		str(Defs.los_modes({"blocks_los": "deep"})))
	check("an old tick box is read",
		Defs.los_modes({"blocks_los": true}) == ["always"] and Defs.los_modes({"blocks_los": false}) == [])
	check("and nothing means nothing",
		Defs.los_modes({"blocks_los": "none"}) == [] and Defs.los_modes({}) == [])

	print("Fog of war")
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(700, 500), PI)
	var wdf := Sim.make_world(st)
	check("a block is seen inside the spotting range", Sim.can_see(wdf, a, b, 12.0))
	check("and not beyond it", not Sim.can_see(wdf, a, b, 8.0))
	z = Defs.new_zone(1, "rough", rect_poly(Rect2(580, 400, 40, 200)))
	z["blocks_los"] = ["always"]
	st["zones"].append(z)
	wdf = Sim.make_world(st)
	check("an area that blocks sight hides what is behind it", not Sim.can_see(wdf, a, b, 12.0))
	a["pos"] = Vector2(600, 500)
	check("but a block inside it sees past it", Sim.can_see(wdf, a, b, 12.0))
	a["pos"] = Vector2(500, 500)
	z = Defs.new_zone(2, "height", rect_poly(Rect2(400, 400, 150, 200)))
	z["vision"] = 6.0
	st["zones"].append(z)
	wdf = Sim.make_world(st)
	check("high ground stretches the range a block can spot over",
		absf(Sim.spot_range(wdf, a, 4.0) - 10.0) < 0.01, str(Sim.spot_range(wdf, a, 4.0)))
	var wood := Defs.new_zone(3, "rough", rect_poly(Rect2(450, 450, 60, 60)))
	wood["vision"] = -3.0
	st["zones"].append(wood)
	wdf = Sim.make_world(st)
	check("and a wood shortens it", absf(Sim.spot_range(wdf, a, 4.0) - 7.0) < 0.01, str(Sim.spot_range(wdf, a, 4.0)))
	check("and it never goes below nothing", Sim.spot_range(wdf, a, 0.0) >= 0.0, str(Sim.spot_range(wdf, a, 0.0)))

	print("Formations")
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(700, 500), PI)
	order(st, a, [step(Vector2(1200, 500))])
	res = Sim.run(st)
	check("a block in line is stopped against the enemy", absf(res["final"][a["id"]]["pos"].x - 620.0) < 2.0, str(res["final"][a["id"]]["pos"]))
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["formation"] = "wedge"
	b = add(st, "blue", Vector2(700, 500), PI)
	order(st, a, [step(Vector2(1200, 500))])
	# A wedge is only let through a block the Game Master has ruled on.
	# Use a non-infantry defender for the unobstructed traversal checks.
	b["branch"] = "cavalry"
	st["breakthroughs"] = {"%d:%d" % [a["id"], b["id"]]: "through"}
	res = Sim.run(st)
	check("a wedge ruled through is not held at the block's back edge, but drives on",
		res["final"][a["id"]]["pos"].x > 700.0, str(res["final"][a["id"]]["pos"]))
	# Given room to move, it comes right out the far side rather than being left
	# stuck inside the block, which is what used to happen whatever was ruled.
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["formation"] = "wedge"
	a["move"] = 40.0
	b = add(st, "blue", Vector2(700, 500), PI)
	b["branch"] = "cavalry"
	order(st, a, [step(Vector2(1400, 500))])
	st["breakthroughs"] = {"%d:%d" % [a["id"], b["id"]]: "through"}
	res = Sim.run(st)
	var through_pos: Vector2 = res["final"][a["id"]]["pos"]
	var wd_b := Sim.make_world(st)
	var span_a := Sim.span(a)
	var span_b := Sim.span(b)
	var clear_of_block := not Sim.obb_overlap(
		through_pos, 0.0, span_a.x * wd_b.ppm, span_a.y * wd_b.ppm,
		res["final"][b["id"]]["pos"], PI, span_b.x * wd_b.ppm, span_b.y * wd_b.ppm)
	check("given room, a wedge ruled through comes out the far side of the block",
		through_pos.x > 740.0 and clear_of_block, "%s clear %s" % [through_pos, clear_of_block])
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["formation"] = "square"
	order(st, a, [step(Vector2(740, 500))])
	res = Sim.run(st)
	check("a square holds its ground and does not move",
		res["final"][a["id"]]["pos"] == Vector2(500, 500), str(res["final"][a["id"]]["pos"]))
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["formation"] = "square"
	b = add(st, "blue", Vector2(420, 500), 0.0)
	eng = Sim.find_engagements(st)
	check("a square is struck on every side as a front",
		eng.size() == 1 and eng[0]["mutual"] and eng[0]["kind"] == "front", str(eng))
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["formation"] = "square"
	a["shielded"] = true
	var wds := Sim.make_world(st)
	check("a square is armoured from every side",
		Sim.armoured_against(Vector2(500, 700), Sim.make_mover(wds, a, [])))
	a["formation"] = "line"
	check("while a line block is only armoured from the front",
		not Sim.armoured_against(Vector2(500, 700), Sim.make_mover(wds, a, [])))
	var sq_span := Sim.span({"w": 6.0, "d": 4.0, "formation": "square"})
	check("a square takes up a square of ground", absf(sq_span.x - 6.0) < 0.01 and absf(sq_span.y - 6.0) < 0.01, str(sq_span))
	var wg_span := Sim.span({"w": 6.0, "d": 4.0, "formation": "wedge"})
	check("a wedge takes up a long, narrow footprint", absf(wg_span.x - 5.04) < 0.01 and absf(wg_span.y - 6.0) < 0.01, str(wg_span))
	var ln_span := Sim.span({"w": 6.0, "d": 4.0, "formation": "line"})
	check("and a line block keeps its own size", ln_span == Vector2(6.0, 4.0), str(ln_span))
	a["formation"] = "square"
	var msq := Sim.make_mover(wds, a, [])
	check("a square is fought as the square it is drawn as",
		absf(msq.w - msq.d) < 0.01 and absf(msq.d - 6.0 * wds.ppm) < 0.01, "%f x %f" % [msq.w, msq.d])
	a["formation"] = "line"
	var wp := Sim.wedge_poly(Vector2(1000, 1000), 0.0, 60.0, 40.0)
	check("a wedge is drawn as a triangle, its point to the front",
		wp.size() == 3 and wp[0].is_equal_approx(Vector2(1030, 1000))
			and wp[1].is_equal_approx(Vector2(970, 1025.2)) and wp[2].is_equal_approx(Vector2(970, 974.8)),
		str(wp))
	check("made longer than the block and a little narrower at the back",
		absf(wp[0].x - wp[1].x) > 40.0 and absf(wp[1].y - wp[2].y) < 60.0, str(wp))
	wp = Sim.wedge_poly(Vector2(1000, 1000), PI * 0.5, 60.0, 40.0)
	check("and its point follows the block's facing",
		wp[0].is_equal_approx(Vector2(1000, 1030)), str(wp[0]))
	var sq := Sim.form_poly(Vector2(1000, 1000), 0.0, 60.0, 40.0, {"formation": "square"})
	check("a square is drawn as a square",
		absf(sq[0].distance_to(sq[1]) - 60.0) < 0.01 and absf(sq[1].distance_to(sq[2]) - 60.0) < 0.01,
		str(sq))
	var plain := Sim.form_poly(Vector2(1000, 1000), 0.0, 60.0, 40.0, {"formation": "line"})
	check("and a line block keeps its rectangle",
		absf(plain[0].distance_to(plain[1]) - 60.0) < 0.01 and absf(plain[1].distance_to(plain[2]) - 40.0) < 0.01,
		str(plain))

	print("Where a wedge fights")
	for wedge_first: bool in [true, false]:
		st = fresh()
		var first := add(st, "red", Vector2.ZERO, 0.0)
		var second := add(st, "blue", Vector2.ZERO, 0.0)
		var target := first if wedge_first else second
		var attacker := second if wedge_first else first
		target.formation = "wedge"
		target.pos = Vector2(700, 500)
		attacker.pos = Vector2(500, 500)
		order(st, attacker, [step(target.pos)])
		res = Sim.step_move(Sim.start_move(st), true)
		check("rear charge stops at the wedge base", res.has("contacts") and absf(res.final[attacker.id].pos.x - 600.0) <= 2.1)
		attacker.pos = res.final[attacker.id].pos
		eng = Sim.find_engagements(st)
		check("wedge rear charge identifies the actual attacker", eng.size() == 1 and eng[0].a == attacker.id and eng[0].kind == "rear" and not eng[0].mutual, str(eng))
		target.rot = PI / 2.0
		attacker.rot = PI / 2.0
		attacker.pos = Vector2(700, 400)
		eng = Sim.find_engagements(st)
		check("rotated wedge base is still the rear", eng.size() == 1 and eng[0].a == attacker.id and eng[0].kind == "rear", str(eng))
		target.rot = 0.0
		attacker.w = 1.0
		attacker.pos = Vector2(740, 420)
		check("empty corner beside a wedge tip cannot fight", Sim.find_engagements(st).is_empty())
		attacker.pos = Vector2(710, 435)
		eng = Sim.find_engagements(st)
		check("sloping wedge edge is a flank", eng.size() == 1 and eng[0].kind == "flank" and eng[0].a == attacker.id, str(eng))
	# A 6 x 4 wedge has a 6 MU long footprint, so its point reaches 3 MU past
	# its centre. The 6 x 4 block faces -X with its front edge at 660 and its
	# back at 740; 7.5 MU of movement leaves the point at 710, short of the
	# back, which is where a front puncture used to be read as a rear attack.
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["formation"] = "wedge"
	a["move"] = 7.5
	b = add(st, "blue", Vector2(700, 500), PI)
	order(st, a, [step(Vector2(1400, 500))])
	res = Sim.run(st)
	st["units"][a["id"]]["pos"] = res["final"][a["id"]]["pos"]
	var wworld := Sim.make_world(st)
	var wedge_at := {"pos": res["final"][a["id"]]["pos"], "rot": 0.0, "w": 6.0, "d": 4.0, "formation": "wedge"}
	var block_at := {"pos": b["pos"], "rot": PI, "w": 6.0, "d": 4.0, "formation": "line"}
	check("a wedge that punched in through the front strikes the front, not the rear",
		Sim.front_contact(wworld, wedge_at, block_at) == "front", Sim.front_contact(wworld, wedge_at, block_at))
	eng = Sim.find_engagements(st)
	check("so the fight is mutual, front to front",
		eng.size() == 1 and eng[0]["mutual"] and eng[0]["kind"] == "front", str(eng))
	# Driven right in, with its point out at the block's back, it still fights
	# the front it came in through.
	st["units"][a["id"]]["pos"] = Vector2(690, 500)
	wworld = Sim.make_world(st)
	wedge_at["pos"] = Vector2(690, 500)
	check("a wedge that has driven clean through still strikes the front",
		Sim.front_contact(wworld, wedge_at, block_at) == "front", Sim.front_contact(wworld, wedge_at, block_at))
	# The shape the report came from: a wedge shorter than the block is deep,
	# which stops with its point still inside the block, so its front edge is
	# no guide at all - it used to be read as a one-sided rear attack.
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["formation"] = "wedge"
	a["move"] = 9.0
	b = add(st, "blue", Vector2(700, 500), PI)
	b["d"] = 8.0
	order(st, a, [step(Vector2(1400, 500))])
	res = Sim.run(st)
	st["units"][a["id"]]["pos"] = res["final"][a["id"]]["pos"]
	wworld = Sim.make_world(st)
	wedge_at = {"pos": res["final"][a["id"]]["pos"], "rot": 0.0, "w": 6.0, "d": 4.0, "formation": "wedge"}
	block_at = {"pos": b["pos"], "rot": PI, "w": 6.0, "d": 8.0, "formation": "line"}
	check("a wedge stopped short inside a deep block strikes the front, not the rear",
		Sim.front_contact(wworld, wedge_at, block_at) == "front", Sim.front_contact(wworld, wedge_at, block_at))
	eng = Sim.find_engagements(st)
	check("and the deep block strikes back, so there is no free rear attack",
		eng.size() == 1 and eng[0]["mutual"] and eng[0]["kind"] == "front", str(eng))
	# Swallowed whole by a deep block, it fights all the same.
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["formation"] = "wedge"
	a["move"] = 20.0
	b = add(st, "blue", Vector2(700, 500), PI)
	b["d"] = 8.0
	order(st, a, [step(Vector2(1400, 500))])
	res = Sim.run(st)
	st["units"][a["id"]]["pos"] = res["final"][a["id"]]["pos"]
	wworld = Sim.make_world(st)
	wedge_at = {"pos": res["final"][a["id"]]["pos"], "rot": 0.0, "w": 6.0, "d": 4.0, "formation": "wedge"}
	block_at = {"pos": b["pos"], "rot": PI, "w": 6.0, "d": 8.0, "formation": "line"}
	check("a wedge swallowed whole by a deep block still strikes its front",
		Sim.front_contact(wworld, wedge_at, block_at) == "front", Sim.front_contact(wworld, wedge_at, block_at))
	eng = Sim.find_engagements(st)
	check("and is still fought, front to front", eng.size() == 1 and eng[0]["mutual"], str(eng))
	# Coming in at the flank or the rear, the face it drove into still stands.
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["formation"] = "wedge"
	a["move"] = 12.0
	b = add(st, "blue", Vector2(700, 500), PI * 0.5)
	order(st, a, [step(Vector2(1400, 500))])
	res = Sim.run(st)
	st["units"][a["id"]]["pos"] = res["final"][a["id"]]["pos"]
	wworld = Sim.make_world(st)
	wedge_at = {"pos": res["final"][a["id"]]["pos"], "rot": 0.0, "w": 6.0, "d": 4.0, "formation": "wedge"}
	block_at = {"pos": b["pos"], "rot": PI * 0.5, "w": 6.0, "d": 4.0, "formation": "line"}
	check("a wedge that drove in through a flank strikes the flank",
		Sim.front_contact(wworld, wedge_at, block_at) == "flank", Sim.front_contact(wworld, wedge_at, block_at))
	eng = Sim.find_engagements(st)
	check("one-sided, with no reply", eng.size() == 1 and not eng[0]["mutual"] and eng[0]["kind"] == "flank", str(eng))
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["formation"] = "wedge"
	a["move"] = 12.0
	b = add(st, "blue", Vector2(700, 500), 0.0)
	order(st, a, [step(Vector2(1400, 500))])
	res = Sim.run(st)
	st["units"][a["id"]]["pos"] = res["final"][a["id"]]["pos"]
	wworld = Sim.make_world(st)
	wedge_at = {"pos": res["final"][a["id"]]["pos"], "rot": 0.0, "w": 6.0, "d": 4.0, "formation": "wedge"}
	block_at = {"pos": b["pos"], "rot": 0.0, "w": 6.0, "d": 4.0, "formation": "line"}
	check("a wedge that took a block from behind still strikes the rear",
		Sim.front_contact(wworld, wedge_at, block_at) == "rear", Sim.front_contact(wworld, wedge_at, block_at))
	eng = Sim.find_engagements(st)
	check("and that stays a one-sided rear attack",
		eng.size() == 1 and not eng[0]["mutual"] and eng[0]["kind"] == "rear", str(eng))
	# A wedge with movement to spare goes clean through and out the far side, so
	# the fight has to be recorded on the way past or it never happens at all.
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["formation"] = "wedge"
	a["move"] = 40.0
	b = add(st, "blue", Vector2(700, 500), 0.0)
	order(st, a, [step(Vector2(1400, 500))])
	st["breakthroughs"] = {"%d:%d" % [a["id"], b["id"]]: "through"}
	res = Sim.run(st)
	var passed: Array = res["overruns"]
	check("a wedge that pierces a rear leaves a pass-through fight behind",
		passed.size() == 1 and passed[0]["kind"] == "rear" and not passed[0]["mutual"]
			and passed[0]["by"] == "wedge" and passed[0]["a"] == a["id"] and passed[0]["b"] == b["id"],
		str(passed))
	check("and it really did leave the block behind",
		float(res["final"][a["id"]]["pos"].x) > 740.0, str(res["final"][a["id"]]["pos"]))

	print("Allies")
	check("a side is its own ally", Defs.allied([], "red", "red"))
	check("and any unticked pair are enemies", not Defs.allied([], "red", "green"))
	check("a ticked pair are allies, either way round",
		Defs.allied([["red", "green"]], "red", "green") and Defs.allied([["red", "green"]], "green", "red"))

	st = fresh()
	st["allies"] = [["red", "green"]]
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "green", Vector2(585, 500), PI)
	eng = Sim.find_engagements(st)
	check("allied blocks do not come to blows", eng.is_empty(), str(eng))
	st["allies"] = []
	eng = Sim.find_engagements(st)
	check("and fight the moment the alliance is off", eng.size() == 1, str(eng))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "green", Vector2(800, 500), PI)
	order(st, a, [], {"mode": "target", "target": b["id"]})
	st["allies"] = [["red", "green"]]
	res = Sim.run(st)
	check("a missile block will not shoot an ally", res["missile"].is_empty(), str(res["missile"]))
	st["allies"] = []
	res = Sim.run(st)
	check("and shoots as soon as the alliance is off", res["missile"].size() == 1, str(res["missile"]))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "green", Vector2(700, 500), 0.0)
	order(st, a, [step(Vector2(900, 500))])
	st["allies"] = [["red", "green"]]
	res = Sim.run(st)
	check("an ally in the way is not a deadlock",
		not res["final"][a["id"]]["halted"] and res["final"][a["id"]]["pos"].x < 640.0, str(res["final"][a["id"]]))
	st["allies"] = []
	res = Sim.run(st)
	check("without the alliance the two halt against each other",
		res["final"][a["id"]]["halted"] and res["final"][b["id"]]["halted"], str(res["final"]))

	# A routing block runs from its enemies, and not from its friends.
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["morale"] = 0.0
	b = add(st, "green", Vector2(300, 500), 0.0)
	add(st, "blue", Vector2(900, 500), PI)
	st["allies"] = [["red", "green"]]
	res = Sim.run(st)
	check("a routing block does not run from an ally", res["final"][a["id"]]["pos"].x < 440.0, str(res["final"][a["id"]]["pos"]))
	st["allies"] = []
	res = Sim.run(st)
	check("with no alliance it runs from both", res["final"][a["id"]]["pos"].x > 600.0, str(res["final"][a["id"]]["pos"]))

	# A wagon feeds its friends and nobody else.
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	a["ammo"] = 0.0
	b = add(st, "green", Vector2(560, 500), 0.0)
	b["role"] = "wagon"
	rows = Sim.run_supply(st)
	check("a supply wagon will not feed an enemy", rows.is_empty() and a["ammo"] == 0.0, str(rows))
	st["allies"] = [["red", "green"]]
	rows = Sim.run_supply(st)
	check("but feeds an ally like one of its own", rows.size() == 1 and a["ammo"] == 5.0, str(rows))

	print("Initiative")
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	b = add(st, "blue", Vector2(560, 500), PI)
	var slow_red := a
	var slow_blue := b
	a = add(st, "red", Vector2(500, 800), 0.0)
	a["initiative"] = 9.0
	b = add(st, "blue", Vector2(560, 800), PI)
	var quick_red := a
	eng = Sim.find_engagements(st)
	check("the quickest block's fight is settled first",
		eng.size() == 2 and eng[0]["a"] == quick_red["id"], str(eng))
	check("a fight settles at the quicker block in it",
		absf(Sim.fight_initiative(st["units"], eng[0]) - 9.0) < 0.01, str(Sim.fight_initiative(st["units"], eng[0])))
	check("and a fight between two slow blocks settles at nothing",
		absf(Sim.fight_initiative(st["units"], eng[1]) - 0.0) < 0.01, str(Sim.fight_initiative(st["units"], eng[1])))
	slow_blue["initiative"] = 12.0
	eng = Sim.find_engagements(st)
	check("a quick opponent drags its fight to the front",
		eng.size() == 2 and eng[0]["b"] == slow_blue["id"], str(eng))
	slow_blue["initiative"] = 0.0
	quick_red["initiative"] = 0.0
	eng = Sim.find_engagements(st)
	check("fights that settle at the same initiative keep their old order",
		eng.size() == 2 and eng[0]["a"] == slow_red["id"] and eng[1]["a"] == quick_red["id"], str(eng))

	print("Breakthroughs")
	var br_heavy := Defs.new_unit(900, "red", Vector2.ZERO)
	var br_light := Defs.new_unit(901, "blue", Vector2.ZERO)
	br_heavy["heavy"] = true
	check("a fresh block weighs its density plus its condition",
		absf(Sim.breakthrough_weight(br_light, br_light) - 12.0) < 0.01,
		str(Sim.breakthrough_weight(br_light, br_light)))
	check("a heavy block doubles its density against a light one",
		absf(Sim.breakthrough_weight(br_heavy, br_light) - 15.0) < 0.01,
		str(Sim.breakthrough_weight(br_heavy, br_light)))
	check("and a light block does not double against a heavy one",
		absf(Sim.breakthrough_weight(br_light, br_heavy) - 12.0) < 0.01,
		str(Sim.breakthrough_weight(br_light, br_heavy)))
	check("so a light wedge breaking a heavy block loses 3 MU",
		absf(Sim.breakthrough_cost(br_light, br_heavy) - 3.0) < 0.01,
		str(Sim.breakthrough_cost(br_light, br_heavy)))

	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["formation"] = "wedge"
	a["move"] = 12.0
	b = add(st, "blue", Vector2(700, 500), PI)
	order(st, a, [step(Vector2(1100, 500))])
	var br_key := "%d:%d" % [a["id"], b["id"]]
	for remaining: float in [1.0, 0.5, 0.49]:
		var impact := Sim.start_move(st)
		impact.by_id[b.id].budget = remaining
		var attempt := Sim.step_move(impact, true)
		check("front defense at remaining budget %s" % remaining, attempt.attempts[br_key].doubled == (remaining >= 0.5))
	for facing: float in [0.0, PI / 2.0]:
		b.rot = facing
		check("no infantry doubling at rear or flank", not Sim.run(st).attempts[br_key].doubled)
	b.rot = PI
	b.branch = "cavalry"
	check("no cavalry doubling at front", not Sim.run(st).attempts[br_key].doubled)
	b.branch = "infantry"
	res = Sim.run(st)
	check("a wedge driving into a block is put to the Game Master",
		res["attempts"].has(br_key), str(res["attempts"]))
	check("and its run of continuous movement is reported",
		float(res["final"][a["id"]]["moved"]) > 0.0, str(res["final"][a["id"]]["moved"]))
	var chase := Sim.run_pursuit(st, {a["id"]: {"steps": [step(Vector2(1100, 500))], "budget": 1.0}}, {})
	check("pursuing wedges stop at an unruled enemy without requesting a ruling",
		chase["attempts"].is_empty() and absf(chase["final"][a["id"]]["pos"].x - 600.0) < 2.0,
		str(chase["final"]))
	st["breakthroughs"] = {br_key: "stop"}
	res = Sim.run(st)
	# These are 6 x 4 blocks: the wedge is 6 MU long, so it halts when its
	# point reaches the enemy's front edge at x 660, i.e. centred on 600.
	check("ruled against, the wedge stops against the block",
		absf(res["final"][a["id"]]["pos"].x - 600.0) < 2.0, str(res["final"][a["id"]]["pos"]))
	check("and nothing is left to rule on", res["attempts"].is_empty(), str(res["attempts"]))
	st["breakthroughs"] = {br_key: "through"}
	b["density"] = 12.0
	res = Sim.run(st)
	check("full infantry weight doubles before subtracting the wedge", is_equal_approx(res.final[a.id].broke, 2.0 * Sim.breakthrough_weight(b, a) - Sim.breakthrough_weight(a, b)))
	check("ruled through a denser block, it pays for it in movement",
		float(res["final"][a["id"]]["broke"]) > 0.0, str(res["final"][a["id"]]["broke"]))
	check("and it is bogged down inside the block rather than sailing through",
		res["final"][a["id"]]["pos"].x > 600.0 and res["final"][a["id"]]["pos"].x < 660.0,
		str(res["final"][a["id"]]["pos"]))

	# A wedge that has broken and is running is a fleeing mass, not a wedge
	# driving in, so a block stops it like anything else.
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["formation"] = "wedge"
	b = add(st, "blue", Vector2(700, 500), PI)
	var wd_r := Sim.make_world(st)
	var m_wedge := Sim.make_mover(wd_r, a, [])
	var m_block := Sim.make_mover(wd_r, b, [])
	var at_block := Vector2(640, 500)
	var driving := Sim._hit(m_wedge, at_block, 0.0, wd_r, [m_wedge, m_block])
	check("a wedge driving in is let through, and put to the Game Master",
		driving == Sim.HIT_NONE and wd_r.held_up, "%s held %s" % [driving, wd_r.held_up])
	var wd_q := Sim.make_world(st)
	var m_rout := Sim.make_mover(wd_q, a, [])
	var m_foe := Sim.make_mover(wd_q, b, [])
	m_rout.rout = true
	var rout_kind := Sim._hit(m_rout, at_block, 0.0, wd_q, [m_rout, m_foe])
	check("but a wedge that has broken is stopped by the block, not let through it",
		rout_kind == Sim.HIT_UNIT and not wd_q.held_up, "%s held %s" % [rout_kind, wd_q.held_up])

	print("Armour")
	st = fresh()
	a = add(st, "red", Vector2(500, 500), 0.0)
	a["role"] = "missile"
	b = add(st, "blue", Vector2(800, 500), PI)
	order(st, a, [], {"mode": "target", "target": b["id"]})
	res = Sim.run(st)
	rep = res["missile"]
	check("an ordinary target takes the normal profile (medium 8 / 5)", rep.size() == 1 and rep[0]["org"] == 8.0 and rep[0]["mor"] == 5.0 and not rep[0]["armoured"], str(rep))
	b["shielded"] = true
	res = Sim.run(st)
	rep = res["missile"]
	check("a shielded target facing the shooter takes the armour profile (medium 4 / 2)", rep.size() == 1 and rep[0]["org"] == 4.0 and rep[0]["mor"] == 2.0 and rep[0]["armoured"], str(rep))
	b["rot"] = 0.0
	res = Sim.run(st)
	rep = res["missile"]
	check("a shielded target shot in the back takes the normal profile", rep.size() == 1 and rep[0]["org"] == 8.0 and not rep[0]["armoured"], str(rep))
	b["rot"] = PI / 2
	res = Sim.run(st)
	rep = res["missile"]
	check("a shielded target shot in the flank takes the normal profile", rep.size() == 1 and rep[0]["org"] == 8.0, str(rep))
	b["rot"] = PI + 0.5
	res = Sim.run(st)
	rep = res["missile"]
	check("the front covers 45 degrees either side", rep.size() == 1 and rep[0]["org"] == 4.0, str(rep))
	b["rot"] = PI + 1.0
	res = Sim.run(st)
	rep = res["missile"]
	check("and no more", rep.size() == 1 and rep[0]["org"] == 8.0, str(rep))
	b["shielded"] = false
	b["heavy"] = true
	b["rot"] = 0.0
	res = Sim.run(st)
	rep = res["missile"]
	check("a heavy target takes the armour profile from behind", rep.size() == 1 and rep[0]["org"] == 4.0 and rep[0]["armoured"], str(rep))
	b["rot"] = PI / 2
	res = Sim.run(st)
	check("and from the side", res["missile"].size() == 1 and res["missile"][0]["org"] == 4.0, str(res["missile"]))
	b["heavy"] = false
	a["ma_medium_org"] = 1.5
	a["ma_medium_mor"] = 0.5
	b["shielded"] = true
	b["rot"] = PI
	res = Sim.run(st)
	rep = res["missile"]
	check("positive armour modifiers add to medium damage", rep.size() == 1 and rep[0].org == 9.5 and rep[0].mor == 5.5, str(rep))
	a.ma_medium_org = -1.0
	a.ma_medium_mor = -6.0
	rep = Sim.run(st).missile
	check("armour subtracts from base with a zero floor", rep.size() == 1 and rep[0].org == 7 and rep[0].mor == 0 and rep[0].armour == Vector2(-1,-6), str(rep))
	b.branch = "cavalry"
	a.mc_medium_org = 0.5
	a.mc_medium_mor = 2.0
	rep = Sim.run(st).missile
	check("armour and cavalry stack before clamping", rep.size() == 1 and rep[0].org == 7.5 and rep[0].mor == 1, str(rep))

	print("Defaults")
	var d := Defs.new_unit(1, "red", Vector2.ZERO)
	check("blocks are 3 x 2 MU", d["w"] == 3.0 and d["d"] == 2.0, "%s x %s" % [d["w"], d["d"]])
	check("organization, morale and stamina start at 3", d["org"] == 3.0 and d["org_max"] == 3.0 and d["morale"] == 3.0 and d["morale_max"] == 3.0 and d["stamina"] == 3.0 and d["stamina_max"] == 3.0)
	check("infantry moves 7 MU at speed 3", d["move"] == 7.0 and d["speed"] == 3.0, "%s %s" % [d["move"], d["speed"]])
	check("cavalry moves 14 MU at speed 6", Defs.branch_move("cavalry") == Vector2(14.0, 6.0), str(Defs.branch_move("cavalry")))
	check("missile ranges are 6 / 12 / 18", d["ms_short_range"] == 6.0 and d["ms_medium_range"] == 12.0 and d["ms_long_range"] == 18.0)
	check("missile damage defaults are 2/1, 2/0, 1/0",
		d["ms_short_org"] == 2.0 and d["ms_short_mor"] == 1.0
		and d["ms_medium_org"] == 2.0 and d["ms_medium_mor"] == 0.0
		and d["ms_long_org"] == 1.0 and d["ms_long_mor"] == 0.0)
	check("default armour modifiers halve base damage", Sim.shot_damage(d,0,true) == Vector2(1,0.5)
		and Sim.shot_damage(d,1,true) == Vector2(1,0)
		and Sim.shot_damage(d,2,true) == Vector2(0.5,0))
	check("blocks are not shielded by default", d["shielded"] == false)
	check("missile blocks start with 5 ammo", d["ammo"] == 5.0 and d["ammo_max"] == 5.0)
	check("a fresh block has a 6 MU supply radius and 6 surplus, and does not carry supplies",
		d["supply_radius"] == 6.0 and d["surplus"] == 6.0 and d["surplus_max"] == 6.0 and d["supply"] == false)

	print("Terrain defaults")
	var tzone := Defs.new_zone(1, "rough", PackedVector2Array())
	check("rough terrain hides what is inside until it fires by default",
		Defs.los_modes(tzone) == ["hiding"], str(tzone["blocks_los"]))
	check("and slows blocks of every kind, with a point back when defending",
		tzone["pen_light"] == 30.0 and tzone["pen_heavy"] == 50.0 and tzone["pen_cav"] == 50.0
		and tzone["dmg_light"] == 0.0 and tzone["dmg_heavy"] == 0.0 and tzone["dmg_cav"] == 0.0
		and tzone["adv_defend"] == 1.0, str(tzone))
	tzone = Defs.new_zone(1, "impassable", PackedVector2Array())
	check("impassable terrain blocks sight from both sides by default",
		Defs.los_modes(tzone) == ["always"], str(tzone["blocks_los"]))
	tzone = Defs.new_zone(1, "height", PackedVector2Array())
	check("a height costs 2 stamina to climb and gives 2 when defending by default",
		tzone["climb_heavy"] == 2.0 and tzone["climb_light"] == 2.0 and tzone["adv_defend"] == 2.0, str(tzone))
	tzone = Defs.new_zone(1, "slope", PackedVector2Array())
	check("a slope charges half a stamina per MU moved by default",
		tzone["stam_heavy"] == 0.5 and tzone["stam_light"] == 0.5, str(tzone))
	tzone = Defs.new_zone(1, "horrible", PackedVector2Array())
	check("horrible ground costs a point of damage from inside it, and another defending, by default",
		tzone["dmg_light"] == 1.0 and tzone["dmg_heavy"] == 1.0 and tzone["dmg_cav"] == 1.0
		and tzone["adv_defend"] == -1.0, str(tzone))
	check("melee damage defaults are 3/1, 2/0, 1/0, 0.5/0, 0/0",
		d["dmg_overwhelming_org"] == 3.0 and d["dmg_overwhelming_mor"] == 1.0
		and d["dmg_winning_org"] == 2.0 and d["dmg_winning_mor"] == 0.0
		and d["dmg_neutral_org"] == 1.0 and d["dmg_neutral_mor"] == 0.0
		and d["dmg_losing_org"] == 0.5 and d["dmg_losing_mor"] == 0.0
		and d["dmg_negligible_org"] == 0.0 and d["dmg_negligible_mor"] == 0.0)

	print("")
	print("%d checks, %d failed" % [checks, fails])
	quit(1 if fails > 0 else 0)


func _check_supply_chain() -> void:
	for wagon_first in [false, true]:
		var st := fresh()
		var first := add(st, "red", Vector2.ZERO, 0.0)
		var second := add(st, "red", Vector2.ZERO, 0.0)
		var wagon := first if wagon_first else second
		var carrier := second if wagon_first else first
		wagon["pos"] = Vector2(700, 500)
		wagon["role"] = "wagon"
		wagon["surplus"] = 1.0
		carrier["pos"] = Vector2(600, 500)
		carrier["role"] = "missile"
		carrier["ammo"] = 0.0
		carrier["supply"] = true
		carrier["surplus"] = 0.0
		var gun := add(st, "red", Vector2(500, 500), 0.0)
		gun["role"] = "missile"
		gun["ammo"] = 0.0
		var rows := Sim.run_supply(st)
		check("a wagon tops up ammo and surplus for one point",
			wagon["surplus"] == 0.0 and carrier["ammo"] == carrier["ammo_max"] and rows.size() == 2, str(rows))
		check("a newly supplied carrier distributes immediately in either creation order",
			gun["ammo"] == gun["ammo_max"] and carrier["surplus"] == carrier["surplus_max"] - 1.0, str(rows))
