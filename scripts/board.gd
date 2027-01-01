extends Node2D

# The map view: draws everything and turns mouse and keyboard input into
# orders (players) or edits (Game Master).

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Charge = preload("res://scripts/simulation/charge.gd")
const IconDraw = preload("res://scripts/icon_draw.gd")

signal selection_changed
signal inspect_requested

const DRAG_THRESHOLD := 6.0
const PANEL_W := 350.0
var side_open := false
const BAND_COLORS: Array[Color] = [Color(1.0, 0.35, 0.3), Color(1.0, 0.7, 0.2), Color(1.0, 0.95, 0.4)]

var cam: Camera2D
var show_terrain := true
var mode := "orders"
var fragment_debug := false
var skirmish_hint := {}
var sel_unit := -1
var sel_ids: Array = []
var sel_zone := -1
var sel_zones: Array = []
var zone_tool := "select"
var zone_type := "rough"
var fire_pick := ""
var playing := false

var _drag := ""
var _press_screen := Vector2.ZERO
var _front_start := Vector2.ZERO
var break_ranks: bool:
	get:
		return sel_unit>=0 and _units().has(sel_unit) and _breaks_ranks(sel_unit)
	set(value):
		var edits := {}
		for id in group(): edits[id] = {"maintain_formation":not value}
		Game.edit_orders(edits)
var _previews := {}
var _collapse_to := -1
var _box_add := false
var _shift_hit := -1
var selected_shooters: Array = []
var reviewing_shots := false
var _zone_add := false
var _zone_pts := PackedVector2Array()
var _rect_a := Vector2.ZERO
var _rect_b := Vector2.ZERO
var _grab := Vector2.ZERO
var _drag_preview_key: Array = []
var _redraw_key: Array = []
var _background_key: Array = []
var _background: Node2D
var _edit_poses := {}
var _panning := false
var _pan_last := Vector2.ZERO
var _mouse := Vector2.ZERO

var _world: Sim.World = null
var _world_rev := -1
var _walks := {}
var _rout_walks := {}
var _fill_ok := {}
var _hatches := {}
var _font: Font

var _tl := {}
var _tl_t := 0.0
var _tl_idx := {}
var _last_focus := ""
const ALTER := 0
const CHARGE := 1
const ATTACH := 2
const DETACH := 3
const INSPECT := 4
const REFORM := 5
const CHASE := 6
const CANCEL_CHASE := 7
const ENGAGE := 8
const CANCEL_ENGAGE := 9
const HARASS := 101
const ADD_HARASS := 102
const REMOVE_HARASS := 103
const CANCEL_HARASS := 104
const HARASS_AUTO := 105
const HARASS_HEAVY := 108
const CHANGE_STRIKE := 109
const STRIKE_MENU := ["Harass — Automatic","Light strike — Ride By","Medium strike — Flank or rear","Heavy strike — Breakthrough"]
const STRIKES := ["Automatic","Light","Medium","Heavy"]
var _raid_hints := {}
var _raid_ready := false
var _charge_paths := {}
var _charge_lanes := {}
const Buildings = preload("simulation/buildings.gd")
const OrderPopup = preload("ui/order_popup.gd")
var _building_menu := OrderPopup.new()
var _building_ids := []
var _building_unit := -1
var _defender := -1
var _alter_menu := OrderPopup.new()
var _attach_uid := -1
var _alter_uid := -1
var _alter_pause := -1
var _cam_before: Variant = null
var _focus_tween: Tween


func _ready() -> void:
	# Canvas draw commands persist until queue_redraw. Keep the expensive
	# map/terrain commands separate from the moving soldier overlay.
	_background = Node2D.new()
	_background.show_behind_parent = true
	add_child(_background)
	_background.draw.connect(_draw_background)
	var commands := CanvasLayer.new()
	commands.layer = 5
	add_child(commands)
	_building_menu.theme = preload("res://scripts/ui/theme.gd").make()
	_alter_menu.theme = _building_menu.theme
	commands.add_child(_building_menu)
	commands.add_child(_alter_menu)
	_building_menu.id_pressed.connect(_enter_buildings)
	_alter_menu.id_pressed.connect(_order_action)
	_font = ThemeDB.fallback_font
	cam = Camera2D.new()
	add_child(cam)
	cam.make_current()
	Game.state_changed.connect(_on_state)
	Game.map_changed.connect(fit_view)
	Game.timeline_started.connect(_on_timeline)
	fit_view()


# ---------------------------------------------------------------- helpers

func _units() -> Dictionary:
	return Game.state["units"]


func _ppm() -> float:
	return _get_world().ppm


func _zoom() -> float:
	return cam.zoom.x


func s2w(sp: Vector2) -> Vector2:
	return cam.position + (sp - get_viewport_rect().size * 0.5) / _zoom()


func _get_world() -> Sim.World:
	if _world == null or _world_rev != Game.rev:
		_world = Sim.make_world(Game.state)
		_world_rev = Game.rev
		_charge_paths.clear()
		_raid_hints.clear()
		_raid_ready = false
		_charge_lanes.clear()
		_walks.clear()
		_rout_walks.clear()
	return _world


func _budget(uid: int) -> float:
	return Game.state.get("budgets", {}).get(uid, 1.0)


func _walk(uid: int, steps: Array) -> Dictionary:
	var wd := _get_world()
	var charging := not _previews.has(uid) and (Game.get_orders(uid).has("charge") or Game.get_orders(uid).has("attach"))
	var key := hash([steps, charging])
	var c: Variant = _walks.get(uid)
	if c != null and c["key"] == key:
		return c["res"]
	var res := Sim.walk(wd, _units()[uid], steps, _budget(uid), charging)
	_walks[uid] = {"key": key, "res": res}
	return res


func _steps_of(uid: int) -> Array:
	if _previews.has(uid):
		return _previews[uid]
	var order := Game.get_orders(uid)
	var target: int = order.get("charge", order.get("attach",-1))
	if target >= 0 and (Charge.eligible(Game.state, uid, target) or Server.Commanders.eligible(Game.state,uid,target)):
		var wd := _get_world()
		if not _charge_paths.has(uid):
			var mover := Sim.make_mover(wd, _units()[uid], [])
			if order.has("charge"):
				var key := "%s:%d" % [mover.team,target]
				if not _charge_lanes.has(key):
					var orders := {}
					for id in _units(): orders[id] = Game.get_orders(id)
					_charge_lanes[key] = Charge.reservations(wd,Game.state,orders,mover.team,target)
				mover.frontage = _charge_lanes[key].get(uid,{})
			_charge_paths[uid] = Charge.preview(wd, mover, target, _units())
		return _charge_paths[uid]
	return order["steps"]


func _pose(uid: int) -> Array:
	if playing:
		return _tl_pose(uid)
	if _edit_poses.has(uid):
		return _edit_poses[uid]
	var u: Dictionary = _units()[uid]
	return [u["pos"], float(u["rot"])]


func reset_session() -> void:
	_building_menu.hide()
	_alter_menu.hide()
	selected_shooters.clear()
	reviewing_shots = false
	_kill_focus_tween()
	_cam_before = null
	_last_focus = ""
	playing = false
	_tl = {}
	_tl_idx = {}
	_tl_t = 0.0
	_panning = false
	_cancel_drag()
	sel_ids = []
	sel_unit = -1
	sel_zones = []
	sel_zone = -1
	fire_pick = ""
	_hatches.clear()
	_fill_ok.clear()
	_world = null
	_redraw_key = []


func fit_view() -> void:
	_kill_focus_tween()
	var vs := get_viewport_rect().size
	var mw := float(Game.state["map"]["w"])
	var mh := float(Game.state["map"]["h"])
	var reserved := PANEL_W if side_open else 0.0
	var z := minf((vs.x - reserved - 20.0) / mw, (vs.y - 70.0) / mh)
	z = clampf(z, 0.02, 8.0)
	cam.zoom = Vector2(z, z)
	cam.position = Vector2(mw * 0.5 + reserved * 0.5 / z, mh * 0.5 - 20.0 / z)


func select(uid: int) -> void:
	if uid!=_building_unit: _building_ids.clear()
	if uid < 0:
		if sel_ids.is_empty() and sel_unit == -1:
			return
		sel_ids = []
		sel_unit = -1
	else:
		var ids := _formation(uid)
		if sel_ids == ids and sel_unit == uid:
			return
		sel_ids = ids
		sel_unit = uid
	fire_pick = ""
	selection_changed.emit()


func is_selected(uid: int) -> bool:
	return uid in sel_ids


func toggle_select(uid: int) -> void:
	var ids := _formation(uid)
	var had := false
	for i: int in ids:
		if i in sel_ids:
			had = true
	if had:
		for i: int in ids:
			sel_ids.erase(i)
		if sel_unit in ids:
			sel_unit = sel_ids.back() if not sel_ids.is_empty() else -1
	else:
		for i: int in ids:
			if not (i in sel_ids):
				sel_ids.append(i)
		sel_unit = uid
	fire_pick = ""
	selection_changed.emit()


# Adds to the current selection when "additive", otherwise replaces it.
func select_many(ids: Array, additive: bool) -> void:
	var out: Array = sel_ids.duplicate() if additive else []
	for id: int in ids:
		for uid: int in _formation(id):
			if not (uid in out):
				out.append(uid)
	sel_ids = out
	sel_unit = out.back() if not out.is_empty() else -1
	fire_pick = ""
	selection_changed.emit()


# Every block of one side that the player may give orders to.
func select_all_of_side() -> void:
	var team := ""
	if sel_unit >= 0 and _units().has(sel_unit):
		team = _units()[sel_unit]["team"]
	elif Game.role in Defs.TEAMS:
		team = Game.role
	else:
		team = "red"
	var ids: Array = []
	var all: Array = _units().keys()
	all.sort()
	for uid: int in all:
		if _units()[uid]["team"] == team and Game.can_control(uid):
			ids.append(uid)
	select_many(ids, false)


# The selected blocks whose orders can be changed right now.
func group() -> Array:
	var out: Array = []
	for uid: int in sel_ids:
		if _units().has(uid) and Game.can_control(uid):
			out.append(uid)
	return out


# ------------------------------------------------------------- formations

# A grouped block is ordered as part of its formation, so a move keeps the
# shape the group was set up in. Touching one member picks up the whole
# formation.
func _formation(uid: int) -> Array:
	var out: Array = [uid]
	if mode != "orders":
		return out
	for mid: int in Game.group_members(uid):
		if mid != uid and Game.can_control(mid) and not (mid in out):
			out.append(mid)
	return out


func in_formation(uid: int) -> bool:
	return Game.group_members(uid).size() >= 2


# Groups the selected blocks together, or breaks the group they already form.
func toggle_group() -> void:
	if mode != "orders":
		return
	var ids := group()
	if ids.size() < 2:
		return
	Game.toggle_group(ids)


func planned_unit(uid: int) -> Dictionary:
	var u: Dictionary = _units()[uid]
	return Server.Soldiers.planned(u,Game.get_orders(uid).steps,_ppm())


func _move_group() -> Array:
	var grp := group()
	var out: Array = grp.filter(func(uid: int) -> bool: return not Sim.is_square(planned_unit(uid)))
	return out


# Sets the formation of every selected block.
func set_formation(f: String) -> void:
	for uid: int in group():
		Game.set_formation(uid, f)


# True when two blocks are in the same formation.
func _same_body(a: int, b: int) -> bool:
	if a == b:
		return true
	var g: Array = Game.group_members(a)
	if not g.is_empty() and b in g:
		return true
	return false


func _group_ref(grp: Array) -> int:
	return sel_unit if sel_unit in grp else grp[0]


func select_zone(zid: int) -> void:
	sel_zone = zid
	sel_zones = [zid] if zid >= 0 else []
	selection_changed.emit()


# Ctrl-clicking an area adds it to the selection or takes it back out. The
# first area picked stays the main one, whose numbers the form shows.
func toggle_select_zone(zid: int) -> void:
	if zid < 0:
		return
	if zid in sel_zones:
		sel_zones.erase(zid)
		if sel_zone == zid:
			sel_zone = sel_zones[0] if not sel_zones.is_empty() else -1
	else:
		sel_zones.append(zid)
		if sel_zone < 0:
			sel_zone = zid
	selection_changed.emit()


# A box drag over the map picks every area whose middle lies inside it.
func select_zones(ids: Array, additive: bool) -> void:
	var out: Array = sel_zones.duplicate() if additive else []
	for zid: int in ids:
		if not (zid in out):
			out.append(zid)
	sel_zones = out
	if out.is_empty():
		sel_zone = -1
	elif not (sel_zone in out):
		sel_zone = out[0]
	selection_changed.emit()


# Combines the selected areas into the main one: the union of their outlines,
# keeping the numbers of the one picked first. They must all touch.
func merge_zones() -> void:
	if mode != "terrain" or sel_zones.size() < 2:
		return
	Game.merge_zones(sel_zones)


func set_mode(m: String) -> void:
	mode = m
	fire_pick = ""
	_cancel_drag()
	if m not in ["orders", "units"] and sel_ids.size() > 1:
		select(sel_unit)
	selection_changed.emit()


func unit_at(wp: Vector2) -> int:
	var ppm := _ppm()
	var badge := -1
	var closest := maxf(6.0/_zoom(),0.25*ppm)
	var frame := rank_frame()
	for id: int in _units():
		if playing and _tl.has("visible_enemies") and not frame.has(id): continue
		if _units()[id].role!="commander": continue
		var distance := wp.distance_to(_pose(id)[0])
		if distance<=closest:
			badge = id
			closest = distance
	# After interpenetration the block hulls can coincide. A figure still
	# selects its own formation, including one outside its nominal outline.
	for id: int in _units():
		if playing and _tl.has("visible_enemies") and not frame.has(id): continue
		if frame.has(id):
			for point in frame[id].p:
				if wp.distance_to(point)<=frame[id].r: return id
		elif _units()[id].has("garrison"):
			var gar: Dictionary = _units()[id].garrison
			for i in mini(_units()[id].soldiers,gar.cells.size()):
				if wp.distance_to(gar.cells[i].p)<=gar.pitch*0.5: return id
		elif _rank_positions().has(id):
			var u: Dictionary = _units()[id]
			var saved: Dictionary = _rank_positions()[id]
			var g := Server.Soldiers.layout(u,ppm)
			if (saved.slots!=g.spots or g.r!=saved.r) and not (saved.has("physical") and saved.offsets.size()==g.spots.size()): continue
			var local := (wp-Vector2(u.pos)).rotated(-float(u.rot))
			for offset in saved.offsets:
				if local.distance_to(offset)<=saved.r: return id
	var found := -1
	var ids: Array = _units().keys()
	ids.sort()
	for uid: int in ids:
		if playing and _tl.has("visible_enemies") and not frame.has(uid): continue
		var u: Dictionary = _units()[uid]
		var ps := _pose(uid)
		var fp := Sim.span(u)
		if Sim.point_in_unit(wp, ps[0], ps[1], fp.x * ppm, fp.y * ppm):
			found = uid
	return found if found>=0 else badge


func zone_at(wp: Vector2) -> int:
	var zones: Array = Game.state["zones"]
	for i in range(zones.size() - 1, -1, -1):
		var poly: PackedVector2Array = zones[i]["poly"]
		if Geometry2D.is_point_in_polygon(wp, poly):
			return zones[i]["id"]
	return -1


# Short prompt for the banner while a fire order is being picked.
func hint() -> String:
	if fire_pick == "target":
		return "Click to target • Shift-click to add or remove • Esc to finish"
	if fire_pick == "area":
		return "Drag a box over the area to overwatch  (Esc to cancel)"
	return ""


func order_summary(uid: int) -> Dictionary:
	if not _units().has(uid):
		return {}
	var steps := _steps_of(uid)
	if not steps.is_empty() and steps[0].has("engage"):
		return {"checkpoints":0,"move_left":0.0,"stam":0.0}
	var res := _walk(uid, steps)
	return {"checkpoints": steps.size(), "move_left": res.move_left, "stam": float(res["stam"])}


# ------------------------------------------------------------ state hooks

func _kill_focus_tween() -> void:
	if _focus_tween != null and _focus_tween.is_valid():
		_focus_tween.kill()
	_focus_tween = null


func _focus_camera(pos: Vector2) -> void:
	_kill_focus_tween()
	_focus_tween = create_tween()
	_focus_tween.tween_property(cam, "position", pos, 0.35)


func _on_state() -> void:
	var st: Dictionary = Game.state
	if st["phase"] != "missile":
		selected_shooters.clear()
		if _drag == "shoot_box":
			_cancel_drag()
	else:
		var pending := Game.pending_shooters()
		selected_shooters = selected_shooters.filter(func(uid: int) -> bool: return uid in pending)
	if _drag in ["unit_move", "unit_rot"] and (not _can_edit() or not _units().has(sel_unit)):
		_cancel_drag()
	if st.phase not in ["move","pursue"]:
		playing = false
		_tl = {}
	var kept: Array = sel_ids.filter(func(i: int) -> bool: return _units().has(i))
	if kept.size() != sel_ids.size() or (sel_unit >= 0 and not _units().has(sel_unit)):
		sel_ids = kept
		if not (sel_unit in kept):
			sel_unit = kept.back() if not kept.is_empty() else -1
		selection_changed.emit()
	if not _hatches.is_empty() or not _fill_ok.is_empty():
		var active := {}
		for zone in st.zones: active[zone.id] = true
		for cache in [_hatches,_fill_ok]:
			for id in cache.keys():
				if not active.has(id): cache.erase(id)
	var kept_zones: Array = sel_zones.filter(func(i: int) -> bool: return not Game.find_zone(i).is_empty())
	if kept_zones.size() != sel_zones.size() or (sel_zone >= 0 and not (sel_zone in kept_zones)):
		sel_zones = kept_zones
		if not (sel_zone in kept_zones):
			sel_zone = kept_zones[0] if not kept_zones.is_empty() else -1
		selection_changed.emit()
	if st["phase"] not in ["plot", "paused"]:
		_alter_menu.hide()
		_building_menu.hide()
		fire_pick = ""
		if _drag in ["leg", "leg_wait", "shift_wait", "face", "reform", "area"]:
			_cancel_drag()
	var e := Game.selected_melee()
	if e.is_empty():
		_last_focus = ""
		if _cam_before != null:
			_focus_camera(_cam_before)
			_cam_before = null
	else:
		var key := str(e["ruling_id"])
		if key != _last_focus:
			_last_focus = key
			if _units().has(e["a"]) and _units().has(e["b"]):
				if _cam_before == null:
					_cam_before = cam.position
				var mid: Vector2 = (_units()[e["a"]]["pos"] + _units()[e["b"]]["pos"]) * 0.5
				# Keep the fight in the lower part of the view, clear of the pop-up.
				var drop := get_viewport_rect().size.y * 0.22
				var target := mid + Vector2(PANEL_W * 0.5 / _zoom(), -drop / _zoom())
				_focus_camera(target)


func _on_timeline(tl: Dictionary) -> void:
	# A segment has its own frame indices, even on a continuous clock.
	_tl = tl
	# A reconnecting player may have missed the original segment.
	_tl_t = float(tl.get("offset", 0.0))
	_tl_idx = {}
	playing = true
	_cancel_drag()


func _tl_pose(uid: int) -> Array:
	var frames: Dictionary = _tl.get("frames", {})
	if not frames.has(uid):
		var u: Dictionary = _units()[uid]
		return [u["pos"], float(u["rot"])]
	var fr: PackedFloat32Array = frames[uid]
	var n := fr.size() >> 2
	var i: int = _tl_idx.get(uid, 0)
	while i < n - 1 and fr[(i + 1) * 4] <= _tl_t:
		i += 1
	_tl_idx[uid] = i
	var p0 := Vector2(fr[i * 4 + 1], fr[i * 4 + 2])
	var r0 := fr[i * 4 + 3]
	if i >= n - 1 or _tl_t <= fr[i * 4]:
		return [p0, r0]
	var t0 := fr[i * 4]
	var t1 := fr[(i + 1) * 4]
	var k := clampf((_tl_t - t0) / maxf(t1 - t0, 0.0001), 0.0, 1.0)
	var p1 := Vector2(fr[(i + 1) * 4 + 1], fr[(i + 1) * 4 + 2])
	return [p0.lerp(p1, k), lerp_angle(r0, fr[(i + 1) * 4 + 3], k)]


# ---------------------------------------------------------------- process

func _input(ev: InputEvent) -> void:
	# Seen before the interface gets the event, so a drag keeps following
	# the pointer even while it passes over a panel.
	if ev is InputEventMouse:
		var me: InputEventMouse = ev
		_mouse = me.position
		if _drag == "reform" and me is InputEventMouseButton and me.button_index == MOUSE_BUTTON_RIGHT and not me.pressed:
			_drag_update(me.position)
			_drag_end()
		elif _drag == "shoot_box" and me is InputEventMouseButton and me.button_index == MOUSE_BUTTON_LEFT and not me.pressed:
			_rect_b = s2w(me.position)
			_drag_end()
		elif _drag in ["leg_wait", "leg", "shift_wait"] and me is InputEventMouseButton and me.button_index == MOUSE_BUTTON_LEFT and not me.pressed:
			# A fast drag can pass the blocker between the last frame and release.
			_drag_update(me.position)
			_drag_end()


func _process(delta: float) -> void:
	var ms := _mouse
	_pan_keys(delta)
	if _panning:
		if Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE) or Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
			cam.position -= (ms - _pan_last) / _zoom()
			_pan_last = ms
		else:
			_panning = false
	if _drag != "":
		var btn := MOUSE_BUTTON_RIGHT if _drag in ["face", "unit_rot", "reform"] else MOUSE_BUTTON_LEFT
		if Input.is_mouse_button_pressed(btn):
			if _drag in ["leg", "face", "reform"]:
				var preview_key := [_drag, s2w(ms), _zoom(), Game.rev,
					Input.is_key_pressed(KEY_SHIFT), Input.is_key_pressed(KEY_CTRL)]
				if preview_key != _drag_preview_key:
					_drag_preview_key = preview_key
					_drag_update(ms)
			else:
				_drag_update(ms)
		else:
			_drag_end()
	if playing:
		var dur := float(_tl.get("duration", 0.0))
		_tl_t += delta
		if _tl_t >= dur + 2.0:
			# The server ends the movement phase itself, a moment after the
			# timeline it sent has played; this is only a local safety net.
			playing = false
	var redraw_key := [Game.rev, cam.position, cam.zoom, get_viewport_rect().size,
		sel_unit, sel_ids.duplicate(), sel_zone, sel_zones.duplicate(), mode, zone_tool,
		zone_type, fire_pick, _drag, playing, Game.map_texture, visible]
	var background_key := [Game.rev, cam.position, cam.zoom, get_viewport_rect().size,
		sel_zone, sel_zones.duplicate(), mode, zone_tool, zone_type, Game.map_texture,
		_drag, _rect_a, _rect_b, _zone_pts, visible, show_terrain]
	if background_key != _background_key or _drag in ["zone_rect", "zone_box", "zone_free"]:
		_background_key = background_key
		_background.queue_redraw()
	if redraw_key != _redraw_key or _drag != "" or playing or Game.state["phase"] == "melee":
		_redraw_key = redraw_key
		queue_redraw()


func _pan_keys(delta: float) -> void:
	if get_viewport().gui_get_focus_owner() != null:
		return
	var dir := Vector2.ZERO
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		dir.x -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		dir.x += 1.0
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		dir.y -= 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		dir.y += 1.0
	if dir != Vector2.ZERO:
		cam.position += dir * 700.0 * delta / _zoom()


# ------------------------------------------------------------------ input

func _unhandled_input(ev: InputEvent) -> void:
	if Game.role == "":
		return
	if ev is InputEventMouseButton and ev.pressed:
		var mb: InputEventMouseButton = ev
		get_viewport().gui_release_focus()
		match mb.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				_zoom_at(1.12, mb.position)
			MOUSE_BUTTON_WHEEL_DOWN:
				_zoom_at(1.0 / 1.12, mb.position)
			MOUSE_BUTTON_MIDDLE:
				_start_pan(mb.position)
			MOUSE_BUTTON_LEFT:
				_left_press(mb.position)
			MOUSE_BUTTON_RIGHT:
				_right_press(mb.position, mb.ctrl_pressed)
	elif ev is InputEventKey and ev.pressed and not ev.echo:
		var kev: InputEventKey = ev
		_key(kev.keycode)


func _zoom_at(factor: float, sp: Vector2) -> void:
	var before := s2w(sp)
	var z := clampf(_zoom() * factor, 0.02, 10.0)
	cam.zoom = Vector2(z, z)
	cam.position = before - (sp - get_viewport_rect().size * 0.5) / z


func _start_pan(sp: Vector2) -> void:
	_panning = true
	_pan_last = sp


func _can_edit() -> bool:
	return Game.is_gm() and Game.state.phase == "plot"


func _left_press(sp: Vector2) -> void:
	var wp := s2w(sp)
	if Game.state["phase"] == "paused" and fire_pick == "":
		var target := unit_at(wp)
		if target >= 0 and not Game.can_control(target):
			select(target)
			return
	if Game.is_gm() and Game.state["phase"] == "missile":
		if not reviewing_shots:
			_start_box(wp, Input.is_key_pressed(KEY_SHIFT))
			_drag = "shoot_box"
		return
	if Game.is_gm() and Game.state["phase"] == "melee" and _choose_fight(wp):
		return
	_press_screen = sp
	_collapse_to = -1
	match mode:
		"orders":
			if fire_pick == "target":
				var t := unit_at(wp)
				if t >= 0:
					_set_fire({"mode": "target", "target": t})
					if Input.is_key_pressed(KEY_SHIFT): return
				fire_pick = ""
				selection_changed.emit()
				return
			if fire_pick == "area":
				_drag = "area"
				_rect_a = wp
				_rect_b = wp
				return
			if Input.is_key_pressed(KEY_SHIFT) and _pick_building(sp,true): return
			var hit := unit_at(wp)
			if Input.is_key_pressed(KEY_SHIFT) and hit >= 0 and not Input.is_key_pressed(KEY_CTRL):
				# Wait for release to distinguish toggling from a backward move.
				_shift_hit = hit
				_drag = "shift_wait"
				return
			if Input.is_key_pressed(KEY_CTRL) or (Input.is_key_pressed(KEY_SHIFT) and _ghost_at(wp) < 0):
				if hit >= 0:
					toggle_select(hit)
				else:
					_start_box(wp, true)
				return
			var ghost := _ghost_at(wp)
			if ghost >= 0:
				if sel_unit != ghost:
					sel_unit = ghost
					selection_changed.emit()
				_drag = "leg_wait"
				return
			if hit >= 0 and sel_ids.size() > 1 and is_selected(hit):
				# Keep the group so it can be dragged; a plain click collapses it on release.
				# A formation stays whole: break it up with Ctrl+G to order one block alone.
				if sel_unit != hit:
					sel_unit = hit
					selection_changed.emit()
				if not in_formation(hit):
					_collapse_to = hit
				if Game.can_control(hit):
					_drag = "leg_wait"
				return
			select(hit)
			if hit >= 0 and Game.can_control(hit) and not Sim.is_square(planned_unit(hit)):
				_drag = "leg_wait"
			elif hit < 0:
				_start_box(wp, false)
		"units":
			var hit := unit_at(wp)
			var additive := Input.is_key_pressed(KEY_SHIFT) or Input.is_key_pressed(KEY_CTRL)
			if hit < 0:
				if not additive:
					select(-1)
				_start_box(wp, additive)
				return
			if additive:
				toggle_select(hit)
				return
			if sel_ids.size() > 1 and is_selected(hit) and _can_edit():
				sel_unit = hit
				_collapse_to = hit
				selection_changed.emit()
			else:
				select(hit)
			if _can_edit():
				_capture_unit_edit()
				_drag = "unit_move"
				_grab = wp - _units()[hit]["pos"]
		"terrain":
			if not _can_edit():
				return
			match zone_tool:
				"select":
					var z := zone_at(wp)
					if Input.is_key_pressed(KEY_CTRL):
						if z >= 0:
							toggle_select_zone(z)
					else:
						select_zone(z)
					_zone_add = Input.is_key_pressed(KEY_CTRL)
					_drag = "zone_box"
					_rect_a = wp
					_rect_b = wp
				"rect", "erase_rect":
					_drag = "zone_rect"
					_rect_a = wp
					_rect_b = wp
				"free", "erase_free":
					_drag = "zone_free"
					_zone_pts = PackedVector2Array([wp])
		_:
			select(unit_at(wp))


func _start_box(wp: Vector2, additive: bool) -> void:
	_drag = "box"
	_box_add = additive
	_rect_a = wp
	_rect_b = wp


func _chargers(target: int) -> Array:
	return group().filter(func(uid: int) -> bool:
		return Charge.eligible(Game.state, uid, target) and _budget(uid) > 0.0)


func _engage_targets(uid: int) -> Array:
	return Server.Soldiers.Engage.ordered(Game.get_orders(uid))


func _engagers(target: int) -> Array:
	var frame := rank_frame()
	var saved := _rank_positions()
	return _chargers(target).filter(func(uid: int) -> bool:
		return target in _engage_targets(uid) or Server.Soldiers.Engage.eligible(Game.state,uid,target,saved,frame))


func reform_selection(uid: int) -> Array:
	var units: Dictionary = Game.state.units
	if not units.has(uid) or not Game.can_control(uid) or units[uid].role=="commander" or units[uid].has("garrison"): return []
	var result := [uid]
	if sel_ids.size()<=1 and not units[uid].has("splinter_group_id"): return result
	var multiple: bool = sel_ids.size()>1
	for id in (sel_ids if multiple else units.keys()):
		if id==uid: continue
		if units.has(id) and Server.Soldiers.Splinters.related(units[uid],units[id]) and Game.can_control(id) and Server.Soldiers.Splinters.eligible(units[id]):
			result.append(id)
		elif multiple: return []
	return result

func toggle_reform():
	var uid := sel_unit
	if not Game.can_control(uid): return
	var steps: Array = Game.get_orders(uid).steps
	var cancel: bool = not steps.is_empty() and steps[0].has("regroup")
	var ids := reform_selection(uid)
	var edits := {}
	var anchor: int = Game.get_orders(uid).get("reform_target_id",uid) if cancel else uid
	for id in ids:
		if cancel and id!=uid and Game.get_orders(id).get("reform_target_id",-1)!=anchor: continue
		edits[id] = {"steps":[] if cancel else [{"p":Game.state.units[id].pos,"regroup":true,"face":null,"back":false}]}
		if not cancel and ids.size()>1: edits[id].reform_target_id = uid
	Game.edit_orders(edits)

func _own_unit(uid: int) -> bool:
	return _units().has(uid) and (Game.is_gm() or Game.role==_units()[uid].team)


func _can_context_reform(uid: int) -> bool:
	return sel_ids.size()>1 and uid in sel_ids and not reform_selection(uid).is_empty()


func _order_menu(sp: Vector2) -> bool:
	var target := unit_at(s2w(sp))
	if target < 0 or fire_pick != "" or mode != "orders":
		return false
	var paused: bool = Game.state["phase"] == "paused"
	_alter_uid = target
	_alter_pause = Game.state["pause_id"] if paused else -1
	_alter_menu.clear()
	if Game.state.phase=="plot" and Game.can_control(target) and _units()[target].has("commander") and (is_selected(target) or group().is_empty()):
		var pending: bool = Game.get_orders(target).get("detach",false)
		_alter_menu.add_item("Cancel detach commander" if pending else "Detach commander",DETACH)
	var actors := group()
	_attach_uid = actors[0] if actors.size()==1 else -1
	if _attach_uid>=0 and Server.Commanders.eligible(Game.state,_attach_uid,target):
		_alter_menu.add_item("Attach to %s" % _units()[target].name, ATTACH)
	if paused and not Game.can_control(target) and (Game.is_gm() or Game.role == _units()[target]["team"]):
		_alter_menu.add_item("Alter orders", ALTER)
		var available: bool = (Game.is_gm() or Game.my_adjustments() > 0) and Game.state["budgets"].has(target) and (Game.is_gm() or not Game.state["editing"].has(target))
		_alter_menu.set_item_disabled(_alter_menu.item_count-1, not available)
		_alter_menu.set_item_tooltip(_alter_menu.item_count-1, "Clear all future orders for this unit." if available else "No adjustments left or this unit cannot change orders.")
	if not _chargers(target).is_empty():
		var eligible := _engagers(target)
		if not eligible.is_empty():
			var label := "Engage"
			if eligible.all(func(uid): return target in _engage_targets(uid)): label = "Remove from Engage"
			elif eligible.any(func(uid): return not _engage_targets(uid).is_empty()): label = "Add to Engage"
			_alter_menu.add_item(label, ENGAGE)
			_alter_menu.set_item_tooltip(_alter_menu.item_count-1,"Idle soldiers share remaining movement across selected fights. Right-click another enemy in contact to add it.")
		_alter_menu.add_item("Charge enemy unit", CHARGE)
		_alter_menu.set_item_tooltip(_alter_menu.item_count - 1, "Charge this enemy. Units share available frontage and approach open flanks.")
		_alter_menu.add_item("Chase unit", CHASE)
		_alter_menu.set_item_tooltip(_alter_menu.item_count-1, "Charge each turn until cancelled. Wait if the target is out of sight. Backspace cancels.")
		var attackers := _chargers(target)
		_alter_menu.add_item("Harass",HARASS)
		_alter_menu.set_item_tooltip(_alter_menu.item_count-1,"Replace plotted movement with Harass using the current strike preference.")
		for i in STRIKE_MENU.size(): _alter_menu.add_item(STRIKE_MENU[i],HARASS_AUTO+i)
		if attackers.any(func(id): return target not in Game.get_orders(id).get("harass",[])):
			_alter_menu.add_item("Add to Harassment Targets",ADD_HARASS)
		if attackers.any(func(id): return target in Game.get_orders(id).get("harass",[])):
			_alter_menu.add_item("Remove from Harassment Targets",REMOVE_HARASS)
	elif _own_unit(target):
		_alter_menu.add_item("Inspect",INSPECT)
		if Game.can_control(target) and (actors if target in actors else [target]).any(func(id): return Game.get_orders(id).has("harass") or Game.get_orders(id).has("harass_any")):
			for i in STRIKE_MENU.size(): _alter_menu.add_item(STRIKE_MENU[i],CHANGE_STRIKE+i)
			_alter_menu.add_item("Cancel Harassment",CANCEL_HARASS)
		if Game.can_control(target) and not _engage_targets(target).is_empty():
			_alter_menu.add_item("Cancel Engage",CANCEL_ENGAGE)
		if Game.can_control(target) and Game.get_orders(target).get("chase",false):
			_alter_menu.add_item("Cancel chase",CANCEL_CHASE)
		if _can_context_reform(target):
			var steps: Array = Game.get_orders(target).steps
			var queued: bool = not steps.is_empty() and steps[0].has("regroup")
			_alter_menu.add_item("Cancel Reform" if queued else "Reform",REFORM)
	if _alter_menu.item_count == 0:
		return false
	_building_menu.hide()
	_alter_menu.open_at(sp)
	return true


func _order_action(action: int) -> void:
	var paused: bool = Game.state["phase"] == "paused"
	if _alter_pause != (Game.state["pause_id"] if paused else -1) or not _units().has(_alter_uid):
		return
	if action==DETACH and Game.state.phase=="plot" and Game.can_control(_alter_uid) and _units()[_alter_uid].has("commander"):
		Game.edit_orders({_alter_uid:{"detach":not Game.get_orders(_alter_uid).get("detach",false)}})
		selection_changed.emit()
	elif action==ATTACH and Game.can_control(_attach_uid) and Server.Commanders.eligible(Game.state,_attach_uid,_alter_uid):
		Game.edit_orders({_attach_uid:{"steps":[],"attach":_alter_uid}})
		selection_changed.emit()
	elif action==INSPECT and _own_unit(_alter_uid):
		if not is_selected(_alter_uid): select(_alter_uid)
		inspect_requested.emit()
	elif action==REFORM and _can_context_reform(_alter_uid):
		sel_unit = _alter_uid
		toggle_reform()
	elif action == ALTER and paused:
		select(_alter_uid)
		Game.pause_action("alter", _alter_uid)
	elif action==CANCEL_ENGAGE and Game.can_control(_alter_uid) and not _engage_targets(_alter_uid).is_empty():
		Game.edit_orders({_alter_uid:{"steps":[]}})
		selection_changed.emit()
	elif action==CANCEL_CHASE and Game.can_control(_alter_uid) and Game.get_orders(_alter_uid).get("chase",false):
		Game.edit_orders({_alter_uid:{"steps":[]}})
		selection_changed.emit()
	elif action>=CHANGE_STRIKE and action<CHANGE_STRIKE+STRIKE_MENU.size():
		var edits := {}
		for uid in (group() if is_selected(_alter_uid) else [_alter_uid]):
			var order := Game.get_orders(uid)
			if Game.can_control(uid) and (order.get("harass_any",false) or not order.get("harass",[]).is_empty()):
				edits[uid] = {"h_pattern":action-CHANGE_STRIKE}
		Game.edit_orders(edits)
		selection_changed.emit()
	elif action in [HARASS,ADD_HARASS,REMOVE_HARASS,CANCEL_HARASS] or (action>=HARASS_AUTO and action<=HARASS_HEAVY):
		var strike := action-HARASS_AUTO
		if strike>=0: action = HARASS
		var edits := {}
		var ids := _chargers(_alter_uid)
		if action==CANCEL_HARASS: ids = group() if is_selected(_alter_uid) else [_alter_uid]
		for uid in ids:
			var foes: Array = Game.get_orders(uid).get("harass",[]).duplicate()
			if action==REMOVE_HARASS and _alter_uid not in foes: continue
			foes.erase(_alter_uid)
			if action in [HARASS,CANCEL_HARASS]: foes.clear()
			if action in [HARASS,ADD_HARASS]: foes.append(_alter_uid)
			edits[uid] = {"harass":foes,"harass_any":false}
			if action==HARASS:
				edits[uid].steps = []
				if strike>=0: edits[uid].h_pattern = strike
		Game.edit_orders(edits)
		selection_changed.emit()
	elif action==ENGAGE:
		var edits := {}
		var eligible := _engagers(_alter_uid)
		var remove := eligible.all(func(uid): return _alter_uid in _engage_targets(uid))
		for uid in eligible:
			var foes := _engage_targets(uid)
			if remove: foes.erase(_alter_uid)
			elif _alter_uid not in foes: foes.append(_alter_uid)
			else: continue
			edits[uid] = {"engage_all":false,"steps":[] if foes.is_empty() else [Server.Soldiers.Engage.order(_units()[uid].pos,foes)]}
		if not edits.is_empty(): Game.edit_orders(edits)
		selection_changed.emit()
	elif action in [CHARGE,CHASE]:
		var edits := {}
		for uid: int in _chargers(_alter_uid):
			edits[uid] = {"steps":[], "charge":_alter_uid}
			if action==CHASE: edits[uid].chase = true
		Game.edit_orders(edits)
		selection_changed.emit()


func _pick_building(sp: Vector2, toggle: bool) -> bool:
	if mode!="orders" or fire_pick!="" or group().size()!=1: return false
	var uid: int = group()[0]
	if _units()[uid].role=="commander": return false
	var wp := s2w(sp)
	for z in Game.state.zones:
		if z.type!="building" or not Geometry2D.is_point_in_polygon(wp,z.poly): continue
		if uid!=_building_unit: _building_ids.clear()
		_building_unit = uid
		_defender = Buildings.defender(_units(),z.id)
		_building_menu.clear()
		if _defender>=0:
			_building_ids.clear()
			if uid not in _chargers(_defender): return false
			_building_menu.add_item("Assault building",4)
			toggle = false
		else:
			for i in Buildings.OPTIONS.size(): _building_menu.add_item(Buildings.OPTIONS[i],i)
		if toggle:
			if z.id in _building_ids: _building_ids.erase(z.id)
			else: _building_ids.append(z.id)
		else:
			if z.id not in _building_ids: _building_ids.append(z.id)
			_alter_menu.hide()
			_building_menu.open_at(sp,true)
		queue_redraw()
		return true
	return false

func _enter_buildings(action: int):
	var uid := _building_unit
	if uid not in group() or _building_ids.is_empty(): return
	var steps: Array = Game.get_orders(uid).steps.duplicate(true)
	if not steps.is_empty() and steps[-1].has("buildings"): steps.pop_back()
	var origin: Vector2 = _units()[uid].pos if steps.is_empty() else steps[-1].p
	if action==4:
		var zid: int = _building_ids[0]
		if uid not in _chargers(_defender) or Buildings.defender(_units(),zid)!=_defender: return
		var target := Buildings.assault_point(_units()[_defender],zid,origin)
		steps.append({"p":target,"back":false,"face":null,"buildings":[zid],"assault":_defender})
		_commit_group({uid:steps})
		_building_ids.clear()
		return
	var goal := origin
	var best := INF
	for id in _building_ids:
		var z := Game.find_zone(id)
		if z.is_empty(): continue
		var point := Buildings.anchor(z.poly)
		if point.distance_to(origin)<best:
			best = point.distance_to(origin)
			goal = point
	if best<INF:
		steps.append({"p":goal,"back":false,"face":null,"buildings":_building_ids.duplicate(),"entry":action})
		_commit_group({uid:steps})
	_building_ids.clear()
	queue_redraw()

func _right_press(sp: Vector2, ctrl := false) -> void:
	if not ctrl and _pick_building(sp,Input.is_key_pressed(KEY_SHIFT)): return
	if group().is_empty() and Game.state.phase in ["plot","paused"] and _order_menu(sp):
		return
	if mode == "orders" and not group().is_empty() and fire_pick == "":
		if ctrl and group().size()==1 and _units()[group()[0]].role!="commander":
			_drag = "reform"
			_press_screen = sp
			_front_start = s2w(sp)
			return
		# Turning a formation pivots it about the block the drag starts on.
		var wp := s2w(sp)
		var hit := unit_at(wp)
		if hit < 0 or not is_selected(hit):
			hit = _ghost_at(wp)
		if hit >= 0 and Game.can_control(hit) and (is_selected(hit) or _same_body(hit, _group_ref(group()))):
			sel_unit = hit
		_drag = "face"
		_press_screen = sp
	elif mode == "units" and sel_unit >= 0 and _can_edit():
		_capture_unit_edit()
		_drag = "unit_rot"
		_press_screen = sp
	else:
		_start_pan(sp)


func _key(code: int) -> void:
	match code:
		KEY_ESCAPE:
			if not _building_ids.is_empty():
				_building_ids.clear()
				queue_redraw()
				return
			if fire_pick != "" or _drag != "":
				fire_pick = ""
				_cancel_drag()
				selection_changed.emit()
			else:
				select(-1)
				select_zone(-1)
		KEY_BACKSPACE, KEY_Z:
			undo_step()
		KEY_DELETE, KEY_X:
			if mode == "orders":
				clear_orders()
			elif mode == "units" and sel_unit >= 0 and _can_edit():
				Game.delete_unit(sel_unit)
			elif mode == "terrain" and not sel_zones.is_empty() and _can_edit():
				Game.delete_zones(sel_zones)
		KEY_T:
			start_fire_pick("target")
		KEY_O:
			start_fire_pick("area")
		KEY_V:
			fire_at_will()
		KEY_H:
			hold_fire()
		KEY_G:
			if Input.is_key_pressed(KEY_CTRL):
				toggle_group()
		KEY_M:
			if Input.is_key_pressed(KEY_CTRL):
				merge_zones()
		KEY_F:
			fit_view()


# The selected, controllable block whose end-of-route ghost lies under the point.
func _ghost_at(wp: Vector2) -> int:
	var ppm := _ppm()
	for uid: int in _move_group():
		var steps: Array = Game.get_orders(uid)["steps"]
		if steps.is_empty():
			continue
		if wp.distance_to(steps[-1].p)<=10.0/_zoom(): return uid
		var res := _walk(uid, steps)
		var u := planned_unit(uid)
		var fp := Sim.span(u)
		if Sim.point_in_unit(wp, res["end_pos"], res["end_rot"], fp.x * ppm, fp.y * ppm):
			return uid
	return -1


func _capture_unit_edit() -> void:
	_edit_poses.clear()
	for uid: int in sel_ids:
		if _units().has(uid) and not _edit_poses.has(uid):
			var u: Dictionary = _units()[uid]
			_edit_poses[uid] = [u["pos"], u["rot"]]


func _cancel_drag() -> void:
	# The drag preview never writes to the shared solo or network copy.
	_edit_poses.clear()
	_drag_preview_key = []
	_drag = ""
	_previews = {}
	_collapse_to = -1
	_zone_pts = PackedVector2Array()


func _finish_unit_edit() -> void:
	if not _can_edit():
		return
	var poses: Array = []
	for uid: int in _edit_poses:
		if _units().has(uid):
			poses.append({"id": uid, "pos": _edit_poses[uid][0], "rot": _edit_poses[uid][1]})
	if not poses.is_empty():
		Game.gm_place_units(poses)


func _drag_update(ms: Vector2) -> void:
	var wp := s2w(ms)
	match _drag:
		"shift_wait":
			if ms.distance_to(_press_screen) <= DRAG_THRESHOLD:
				return
			if not Game.can_control(_shift_hit):
				_cancel_drag()
				return
			if not is_selected(_shift_hit):
				select(_shift_hit)
			else:
				sel_unit = _shift_hit
				selection_changed.emit()
			_drag = "leg"
			_previews = _build_leg(wp, true)
		"leg_wait":
			if ms.distance_to(_press_screen) > DRAG_THRESHOLD:
				_drag = "leg"
				_previews = _build_leg(wp, Input.is_key_pressed(KEY_SHIFT))
		"leg":
			_previews = _build_leg(wp, Input.is_key_pressed(KEY_SHIFT))
		"reform":
			_previews = _build_reform(wp)
		"face":
			if ms.distance_to(_press_screen) > DRAG_THRESHOLD or not _previews.is_empty():
				_previews = _build_face(wp, Input.is_key_pressed(KEY_CTRL))
		"box", "shoot_box":
			_rect_b = wp
		"unit_move":
			if _collapse_to >= 0:
				if ms.distance_to(_press_screen) <= DRAG_THRESHOLD:
					return
				_collapse_to = -1
			if _edit_poses.has(sel_unit):
				_shift_edit_poses(wp - _grab - Vector2(_edit_poses[sel_unit][0]))
		"unit_rot":
			if _edit_poses.has(sel_unit):
				var pose: Array = _edit_poses[sel_unit]
				var to := wp - Vector2(pose[0])
				if to.length() > 4.0 / _zoom():
					var ang := to.angle()
					if Input.is_key_pressed(KEY_CTRL):
						ang = snappedf(ang, PI / 12.0)
					_rotate_selection(sel_unit, angle_difference(float(pose[1]), ang))
		"zone_rect", "zone_box", "area":
			_rect_b = wp
		"zone_free":
			if _zone_pts[_zone_pts.size() - 1].distance_to(wp) > 6.0 / _zoom():
				_zone_pts.append(wp)


# Clamp a whole edit preview to the map while preserving spacing.
func _shift_edit_poses(delta: Vector2) -> bool:
	var mp: Dictionary = Game.state["map"]
	var lo := Vector2(-INF, -INF)
	var hi := Vector2(INF, INF)
	for pose: Array in _edit_poses.values():
		var p: Vector2 = pose[0]
		lo = lo.max(-p)
		hi = hi.min(Vector2(mp["w"], mp["h"]) - p)
	if lo.x > hi.x or lo.y > hi.y:
		return false
	delta = delta.clamp(lo, hi)
	for pose: Array in _edit_poses.values():
		pose[0] += delta
	return true


# Turns the selection about the cluster's own centre.
func _rotate_selection(uid: int, turn: float) -> void:
	if _edit_poses.size() < 2:
		_edit_poses[uid][1] += turn
		return
	var before := _edit_poses.duplicate(true)
	var centre := Vector2.ZERO
	for pose: Array in _edit_poses.values():
		centre += Vector2(pose[0])
	centre /= _edit_poses.size()
	for pose: Array in _edit_poses.values():
		pose[0] = centre + (Vector2(pose[0]) - centre).rotated(turn)
		pose[1] += turn
	if not _shift_edit_poses(Vector2.ZERO):
		_edit_poses = before


func _pick_shooters() -> void:
	var pending := Game.pending_shooters()
	var r := Rect2(_rect_a, _rect_b - _rect_a).abs()
	if not _box_add:
		selected_shooters.clear()
	if maxf(r.size.x, r.size.y) * _zoom() < DRAG_THRESHOLD:
		var uid := unit_at(_rect_a)
		if uid in pending:
			if uid in selected_shooters:
				selected_shooters.erase(uid)
			else:
				selected_shooters.append(uid)
	else:
		for uid: int in pending:
			if r.has_point(_units()[uid]["pos"]) and uid not in selected_shooters:
				selected_shooters.append(uid)
	queue_redraw()
	selection_changed.emit()


func _drag_end() -> void:
	var d := _drag
	_drag_preview_key = []
	_drag = ""
	match d:
		"shift_wait":
			if _units().has(_shift_hit):
				toggle_select(_shift_hit)
		"shoot_box":
			_pick_shooters()
		"leg_wait":
			if _collapse_to >= 0:
				select(_collapse_to)
		"leg", "face", "reform":
			if not _previews.is_empty():
				_commit_group(_previews)
			elif d == "face":
				_order_menu(_press_screen)
		"box":
			var r := Rect2(_rect_a, _rect_b - _rect_a).abs()
			if r.size.x > 6.0 / _zoom() or r.size.y > 6.0 / _zoom():
				var ids: Array = []
				var all: Array = _units().keys()
				all.sort()
				for uid: int in all:
					if r.has_point(_units()[uid]["pos"]) and ((mode == "units" and Game.is_gm()) or Game.can_control(uid)):
						ids.append(uid)
				select_many(ids, _box_add)
		"unit_move", "unit_rot":
			if _collapse_to >= 0:
				select(_collapse_to)
			else:
				_finish_unit_edit()
			_edit_poses.clear()
		"zone_rect":
			var r := Rect2(_rect_a, _rect_b - _rect_a).abs()
			if r.size.x > 8.0 / _zoom() and r.size.y > 8.0 / _zoom():
				var poly := PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])
				if zone_tool == "erase_rect":
					Game.erase_zones(poly)
				else:
					Game.add_zone(zone_type, poly)
		"zone_box":
			var r := Rect2(_rect_a, _rect_b - _rect_a).abs()
			if r.size.x > 8.0 / _zoom() or r.size.y > 8.0 / _zoom():
				var ids: Array = []
				for zn: Dictionary in Game.state["zones"]:
					if r.has_point(_zone_centre(zn)):
						ids.append(zn["id"])
				select_zones(ids, _zone_add)
		"zone_free":
			var poly := _clean_polygon(_zone_pts)
			if poly.size() >= 3:
				if zone_tool == "erase_free":
					Game.erase_zones(poly)
				else:
					Game.add_zone(zone_type, poly)
		"area":
			var r := Rect2(_rect_a, _rect_b - _rect_a).abs()
			if r.size.x > 8.0 / _zoom() and r.size.y > 8.0 / _zoom():
				_set_fire({"mode": "area", "rect": r})
			fire_pick = ""
			selection_changed.emit()
	_previews = {}
	_collapse_to = -1
	_zone_pts = PackedVector2Array()


# Keeps a freehand outline drawable: thin it out, and fall back to its
# convex hull if the stroke crossed itself.
func _clean_polygon(pts: PackedVector2Array) -> PackedVector2Array:
	if pts.size() < 3:
		return PackedVector2Array()
	var step := maxi(1, int(ceil(pts.size() / 160.0)))
	var out := PackedVector2Array()
	for i in range(0, pts.size(), step):
		out.append(pts[i])
	if out.size() < 3:
		return PackedVector2Array()
	if Geometry2D.triangulate_polygon(out).is_empty():
		out = Geometry2D.convex_hull(out)
		if out.size() > 3 and out[0] == out[out.size() - 1]:
			out.remove_at(out.size() - 1)
	return out


# ----------------------------------------------------------------- orders

func _end_pos(uid: int) -> Vector2:
	var steps: Array = Game.get_orders(uid)["steps"]
	if steps.is_empty():
		return _units()[uid]["pos"]
	return steps[-1].p


func _breaks_ranks(uid: int) -> bool:
	return not Game.get_orders(uid).get("maintain_formation",_units()[uid].get("maintain_formation",true))


# Offset each route from its endpoint, preserving group spacing.
func _legs(grp: Array, delta: Vector2, back: bool) -> Dictionary:
	var out := {}
	for uid: int in grp:
		var steps: Array = Game.get_orders(uid)["steps"].duplicate(true)
		var leg := {"p": _end_pos(uid) + delta, "back": back, "face": null}
		if _breaks_ranks(uid):
			var u: Dictionary = Server.Soldiers.planned(_units()[uid],steps,_ppm())
			var files: int = Server.Soldiers.layout(u,_ppm()).widths.max()
			leg["rush"] = true
			leg["reform"] = files
			# The runners arrive with the formation turned to face the way the
			# order normally leaves the block, without the wheel up front.
			if delta.length_squared() > 0.0001:
				leg["face"] = delta.angle() + (PI if back else 0.0)
		steps.append(leg)
		out[uid] = steps
	return out


func _all_complete(legs: Dictionary, allow_detours := false) -> bool:
	for uid: int in legs:
		var res := Sim.walk(_get_world(), _units()[uid], legs[uid], _budget(uid))
		if allow_detours and (res["route_pending"] or res["detoured"]):
			continue
		if not res["complete"]:
			return false
	return true


func _build_leg(wp: Vector2, back: bool) -> Dictionary:
	var grp := _move_group()
	if grp.is_empty():
		return {}
	var delta := wp - _end_pos(_group_ref(grp))
	return _legs(grp, delta, back)


# Drag along the front edge. The ranks fill back from its midpoint.
func _build_reform(wp: Vector2) -> Dictionary:
	var delta := wp-_front_start
	var grp := group()
	if delta.length()*_zoom() <= DRAG_THRESHOLD or grp.size()!=1:
		return {}
	var uid: int = grp[0]
	var steps: Array = Game.get_orders(uid).steps.duplicate(true)
	var rush := _breaks_ranks(uid)
	if rush:
		steps = steps.filter(Server.Soldiers.is_action)
	# Ctrl-drag replaces a limited endpoint as before. Alt explicitly queues it.
	if not Input.is_key_pressed(KEY_ALT):
		while not steps.is_empty():
			var route := _walk(uid,steps)
			if steps.size()<40 and route.complete and route.budget>0.0001: break
			if Server.Soldiers.is_action(steps[-1]): return {}
			steps.pop_back()
	if steps.size()>=40: return {}
	var u := Server.Soldiers.planned(_units()[uid],steps,_ppm())
	var shape := Server.Soldiers.layout(u,_ppm())
	var files := clampi(roundi(delta.length()/shape.pitch),1,shape.spots.size())
	var form := Server.Soldiers.reformed(u,_ppm(),files)
	var angle := delta.angle()-PI*0.5
	var center: Vector2 = (_front_start+wp)*0.5-Sim.fwd(angle)*Sim.span(form).y*_ppm()*0.5
	if Sim.is_square(u):
		steps.append({"p":_end_pos(uid),"back":false,"face":angle,"reform":files})
		if rush: steps[-1]["rush"] = true
		return {uid:steps}
	steps.append({"p":center,"back":false,"face":angle,"reform":files})
	if rush: steps[-1]["rush"] = true
	return {uid:steps}


# Every selected block ends up facing the same way.
func _build_face(wp: Vector2, snap: bool) -> Dictionary:
	var grp := _move_group()
	if grp.is_empty():
		return {}
	var to := wp - _end_pos(_group_ref(grp))
	if to.length() < 4.0 / _zoom():
		return {}
	var ang := to.angle()
	if snap:
		ang = snappedf(ang, PI / 12.0)
	# A standing group swings about the block you turn rather than all turning
	# on the spot.
	if _is_formation(grp):
		return _build_pivot(grp, ang)
	var out := {}
	for uid: int in grp:
		var steps: Array = Game.get_orders(uid)["steps"].duplicate(true)
		if steps.is_empty() or Server.Soldiers.is_action(steps[-1]):
			steps.append({"p": _end_pos(uid), "back": false, "face": ang})
		else:
			steps[steps.size() - 1]["face"] = ang
		out[uid] = steps
	return out


# True when the selection is exactly one whole standing group.
func _is_formation(grp: Array) -> bool:
	if grp.size() < 2:
		return false
	var members: Array = Game.group_members(grp[0])
	if members.size() != grp.size():
		return false
	for uid: int in grp:
		if not (uid in members):
			return false
	return true


# A formation pivots as one: the block you turn stays where it is and turns,
# and every other block swings round it, so the shape and the spacing are kept.
# If the blocks cannot all make the swing the whole pivot stops short, exactly
# as a group move does.
func _build_pivot(grp: Array, ang: float) -> Dictionary:
	var base := _base_poses(grp)
	var pivot := _group_ref(grp)
	return _rigid_swing(grp, base[pivot]["p"], pivot, ang, base)


# Where each block sits, and which way it faces, once its plotted route is run.
func _base_poses(grp: Array) -> Dictionary:
	var base := {}
	for uid: int in grp:
		var u: Dictionary = _units()[uid]
		var steps: Array = Game.get_orders(uid)["steps"]
		if steps.is_empty():
			base[uid] = {"p": u["pos"], "rot": float(u["rot"])}
		else:
			var res := Sim.walk(_get_world(), u, steps, _budget(uid))
			base[uid] = {"p": res["end_pos"], "rot": res["end_rot"]}
	return base


# Swings the whole group rigidly about "centre", the block "ref" ending up
# facing "ang". Shortened until even the block furthest from the centre can
# make it, so the group stops short together rather than coming apart.
func _rigid_swing(grp: Array, centre: Vector2, ref: int, ang: float, base: Dictionary) -> Dictionary:
	var plans := _swing_plans(grp, centre, ref, ang, 1.0, base)
	if not _all_complete(plans):
		var lo := 0.0
		var hi := 1.0
		for i in 7:
			var mid := (lo + hi) * 0.5
			if _all_complete(_swing_plans(grp, centre, ref, ang, mid, base)):
				lo = mid
			else:
				hi = mid
		plans = _swing_plans(grp, centre, ref, ang, lo, base)
	return plans


# One leg each: the block "ref" turns to "ang", and every block swings about
# "centre" with it. "k" is how much of the swing to take, from none to all.
func _swing_plans(grp: Array, centre: Vector2, ref: int, ang: float, k: float, base: Dictionary) -> Dictionary:
	var turn := angle_difference(base[ref]["rot"], ang) * k
	var ppm := _ppm()
	var out := {}
	for uid: int in grp:
		var u: Dictionary = _units()[uid]
		var steps: Array = Game.get_orders(uid)["steps"].duplicate(true)
		var face := float(base[uid]["rot"]) + turn
		var to: Vector2 = centre + (base[uid]["p"] - centre).rotated(turn)
		var away: Vector2 = to - base[uid]["p"]
		# A block the swing carries backwards is better off travelling in
		# reverse than turning about first, when it has the room to.
		var back := false
		if away.length() > 1e-4 and away.length() <= float(u["back"]) * ppm:
			var dir := away.angle()
			var fwd_turn := absf(angle_difference(base[uid]["rot"], dir)) + absf(angle_difference(dir, face))
			var back_turn := absf(angle_difference(base[uid]["rot"], dir + PI)) + absf(angle_difference(dir + PI, face))
			back = back_turn + PI * 0.5 < fwd_turn
		steps.append({"p": to, "back": back, "face": face})
		out[uid] = steps
	return out


func _commit_group(plans: Dictionary) -> void:
	var edits := {}
	for uid: int in plans:
		if Game.can_control(uid):
			if plans[uid].size()>40:
				Game.notice.emit("This route already has 40 orders. Undo a step first.")
				return
			edits[uid] = {"steps": _trim_steps(uid, plans[uid])}
	Game.edit_orders(edits)
	selection_changed.emit()


func _trim_steps(uid: int, steps: Array) -> Array:
	# Drop a final checkpoint that neither moves nor turns the unit.
	if not steps.is_empty():
		var res := Sim.walk(_get_world(), _units()[uid], steps, _budget(uid))
		if not res.complete: return steps
		var gh: Array = res["ghosts"]
		var last: Dictionary = steps[steps.size() - 1]
		var prev_pos: Vector2 = _units()[uid]["pos"]
		var prev_rot := float(_units()[uid]["rot"])
		if gh.size() >= 2:
			prev_pos = gh[gh.size() - 2][0]
			prev_rot = gh[gh.size() - 2][1]
		var moved: bool = gh.size() > 0 and gh[gh.size() - 1][0].distance_to(prev_pos) > 1.0
		var turned: bool = gh.size() > 0 and absf(angle_difference(gh[gh.size() - 1][1], prev_rot)) > 0.01
		if not last.has("buildings") and not moved and not turned and last["face"] == null and not Server.Soldiers.is_action(last) and not res["route_pending"] and not res["detoured"]:
			steps.pop_back()
	return steps


func brace_orders() -> Dictionary:
	var edits := {}
	var ids := group()
	if ids.size()!=sel_ids.size(): return {}
	for uid: int in ids:
		var order := Game.get_orders(uid)
		var steps: Array = order.steps
		if Game.state.get("brace_paid",{}).has(uid) or order.has("charge") or order.has("attach") or steps.size()>=40: return {}
		if steps.any(func(s): return s.has("brace_order") or s.has("buildings") or s.has("regroup") or s.has("engage")): return {}
		var route := _walk(uid,steps)
		if not route.complete or not Server.Soldiers.can_brace(_units()[uid],route.budget): return {}
		edits[uid] = {"steps":steps+[{"p":route.end_pos,"back":false,"face":null,"brace_order":true}]}
	return edits


func undo_step() -> void:
	if mode != "orders":
		return
	var edits := {}
	for uid: int in _editable_routes():
		var steps: Array = Game.get_orders(uid)["steps"].duplicate(true)
		if Game.get_orders(uid).has("charge") or Game.get_orders(uid).has("attach"):
			edits[uid] = {"steps":[]}
			continue
		if steps.is_empty():
			if Game.get_orders(uid).get("detach",false): edits[uid] = {"detach":false}
			continue
		var last: Dictionary = steps[steps.size() - 1]
		var u: Dictionary = _units()[uid]
		var first_is_turn_only: bool = steps.size() == 1 and last["p"].distance_to(u["pos"]) < 1.0
		if last["face"] != null and not first_is_turn_only and not last.has("reform"):
			last["face"] = null
		else:
			steps.pop_back()
		edits[uid] = {"steps": steps}
	Game.edit_orders(edits)
	selection_changed.emit()


func _editable_routes() -> Array:
	return group()

func clear_orders() -> void:
	var edits := {}
	for uid: int in _editable_routes():
		edits[uid] = {"steps": [],"detach":false}
	Game.edit_orders(edits)
	selection_changed.emit()


func _shooters() -> Array:
	var out: Array = []
	for uid: int in group():
		if _units()[uid]["role"] == "missile":
			out.append(uid)
	return out


func start_fire_pick(kind: String) -> void:
	if mode != "orders" or _shooters().is_empty():
		return
	fire_pick = kind
	selection_changed.emit()


func hold_fire() -> void:
	if mode != "orders" or _shooters().is_empty():
		return
	fire_pick = ""
	_set_fire({"mode": "none"})


# Fire at will: like overwatch, but at every target in range and in sight
# rather than only those inside a box.
func fire_at_will() -> void:
	if mode != "orders" or _shooters().is_empty():
		return
	fire_pick = ""
	_set_fire({"mode": "at_will"})


# Applies one fire order to every selected missile block. A target is only
# given to blocks of the other side, or of a side not allied with them.
func _set_fire(fire: Dictionary) -> void:
	var edits := {}
	for uid: int in _shooters():
		if fire["mode"] == "target" and Defs.allied(Game.state.get("allies", []), _units()[fire["target"]]["team"], _units()[uid]["team"]):
			continue
		if Game.can_control(uid):
			var next := fire
			var old: Dictionary = Game.get_orders(uid).fire
			if fire.mode=="target" and Input.is_key_pressed(KEY_SHIFT) and old.mode=="target":
				var ids: Array = old.get("targets",[old.target]).duplicate()
				if fire.target in ids: ids.erase(fire.target)
				else: ids.append(fire.target)
				next = {"mode":"none"} if ids.is_empty() else {"mode":"target","target":ids[0],"targets":ids}
			edits[uid] = {"fire": next}
	Game.edit_orders(edits)
	selection_changed.emit()


# ---------------------------------------------------------------- drawing

func _draw_background() -> void:
	var st: Dictionary = Game.state
	var mp: Dictionary = st["map"]
	var z := _zoom()
	var mrect := Rect2(0.0, 0.0, float(mp["w"]), float(mp["h"]))
	if Game.map_texture != null:
		_background.draw_texture_rect(Game.map_texture, mrect, false)
	else:
		_background.draw_rect(mrect, Color(0.33, 0.4, 0.27))
		var gstep := _ppm() * 10.0
		if gstep * z > 12.0:
			var x := gstep
			while x < mrect.size.x:
				_background.draw_line(Vector2(x, 0), Vector2(x, mrect.size.y), Color(0, 0, 0, 0.12), 1.0 / z)
				x += gstep
			var y := gstep
			while y < mrect.size.y:
				_background.draw_line(Vector2(0, y), Vector2(mrect.size.x, y), Color(0, 0, 0, 0.12), 1.0 / z)
				y += gstep
	_background.draw_rect(mrect, Color(0, 0, 0), false, 2.0 / z)

	_draw_zones()


func _draw() -> void:
	var st: Dictionary = Game.state
	if st["phase"] in ["plot", "paused"]:
		_draw_all_orders()
	if mode=="orders" and group().size()==1:
		var uid: int = group()[0]
		var marked := _building_ids.duplicate() if uid==_building_unit else []
		for step in Game.get_orders(uid).steps: marked.append_array(step.get("buildings",[]))
		for id in marked:
			var roof := Game.find_zone(id)
			if not roof.is_empty(): _outline(roof.poly,Color("ffd563"),3.0/_zoom())
	_draw_units()
	_draw_groups()
	if st["phase"] in ["plot", "paused"]:
		_draw_ghost_tops()
	_draw_overlays()


# Brackets every block that is part of a formation.
func _draw_groups() -> void:
	var z := _zoom()
	var ppm := _ppm()
	var col := Color(0.45, 0.95, 1.0, 0.8)
	for g: Array in Game.state["groups"]:
		for uid: int in g:
			if not _units().has(uid):
				continue
			var u: Dictionary = _units()[uid]
			var ps := _pose(uid)
			var w := float(u["w"]) * ppm
			var d := float(u["d"]) * ppm
			_outline(Sim.form_poly(ps[0], ps[1], w + 5.0 / z, d + 5.0 / z, u), col, 1.5 / z)


func _text(p: Vector2, s: String, size: int, col: Color, canvas: CanvasItem = null) -> void:
	if canvas == null: canvas = self
	canvas.draw_set_transform(p, 0.0, Vector2.ONE / _zoom())
	var w := _font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var o := Vector2(-w * 0.5, size * 0.35)
	canvas.draw_string_outline(_font, o, s, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 5, Color(0, 0, 0, 0.85))
	canvas.draw_string(_font, o, s, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _outline(poly: PackedVector2Array, col: Color, width: float, canvas: CanvasItem = null) -> void:
	if canvas == null: canvas = self
	var pts := poly.duplicate()
	pts.append(poly[0])
	canvas.draw_polyline(pts, col, width, true)


static func _fmt(v: float) -> String:
	if absf(v - roundf(v)) < 0.005:
		return str(int(roundf(v)))
	return "%.1f" % v


func _can_fill(z: Dictionary) -> bool:
	var poly: PackedVector2Array = z["poly"]
	var key := hash(poly)
	var c: Variant = _fill_ok.get(z["id"])
	if c != null and c[0] == key:
		return c[1]
	var ok := not Geometry2D.triangulate_polygon(poly).is_empty()
	_fill_ok[z["id"]] = [key, ok]
	return ok


# Diagonal lines across a polygon, so a slope reads differently from a height.
func _hatch(id: int, poly: PackedVector2Array, bb: Rect2, col: Color, spacing: float, width: float) -> void:
	var reach := bb.size.x + bb.size.y
	# Cap worst-case clipping on very large, zoomed-in slopes.
	spacing = maxf(spacing, reach / 2048.0)
	var saved: Array = _hatches.get(id, [])
	if saved.is_empty() or saved[0] != poly or saved[1] != spacing:
		var segments: Array = []
		var k := 0.0
		while k < reach:
			var a := Vector2(bb.position.x + k, bb.position.y)
			var b := Vector2(bb.position.x + k - bb.size.y, bb.end.y)
			segments.append_array(Geometry2D.clip_polyline_with_polygon(PackedVector2Array([a, b]), poly))
			k += spacing
		saved = [poly, spacing, segments]
		_hatches[id] = saved
	var line_col := Color(col.r, col.g, col.b, 0.5)
	for seg: PackedVector2Array in saved[2]:
		_background.draw_polyline(seg, line_col, width)


func _zone_centre(z: Dictionary) -> Vector2:
	var poly: PackedVector2Array = z["poly"]
	if poly.is_empty():
		return Vector2.ZERO
	var c := Vector2.ZERO
	for p: Vector2 in poly:
		c += p
	return c / poly.size()


func _draw_zones() -> void:
	var z := _zoom()
	var view := Rect2(s2w(Vector2.ZERO), get_viewport_rect().size / z).grow(40.0 / z)
	for zn: Dictionary in Game.state["zones"]:
		if not show_terrain and not (mode=="terrain" and zn.id in sel_zones): continue
		var poly: PackedVector2Array = zn["poly"]
		if poly.size() < 3:
			continue
		var bb := Rect2(poly[0], Vector2.ZERO)
		for p: Vector2 in poly:
			bb = bb.expand(p)
		if not view.intersects(bb):
			continue
		# A shape that covers a couple of screen pixels is not worth drawing.
		var span := maxf(bb.size.x, bb.size.y) * z
		if span < 3.0:
			continue
		var col: Color = Defs.ZONE_COLORS[zn["type"]]
		var fill := col
		fill.a = 0.5 if zn["type"] == "impassable" else 0.22
		if _can_fill(zn):
			_background.draw_colored_polygon(poly, fill)
		if zn["type"] == "slope":
			_hatch(zn["id"], poly, bb, col, 14.0 / z, 1.0 / z)
		var selected: bool = (zn["id"] in sel_zones) and mode == "terrain"
		var primary: bool = selected and zn["id"] == sel_zone
		var line := col.lightened(0.2)
		line.a = 0.9
		if primary:
			_outline(poly, Color.WHITE, 3.5 / z, _background)
		elif selected:
			_outline(poly, Color(1.0, 0.9, 0.25), 2.5 / z, _background)
		else:
			_outline(poly, line, 2.0 / z, _background)
		# The name only once the shape is big enough on screen to be read: a
		# busy map's worth of tiny labels costs more than it tells.
		if span >= 60.0:
			_text(_zone_centre(zn), Defs.zone_label(zn), 13, Color(1, 1, 1, 0.9), _background)

	if _drag == "zone_rect":
		var r := Rect2(_rect_a, _rect_b - _rect_a).abs()
		var col: Color = Defs.ZONE_COLORS[zone_type]
		if zone_tool == "erase_rect":
			_background.draw_rect(r, Color(1.0, 0.3, 0.3, 0.2))
			_background.draw_rect(r, Color(1.0, 0.5, 0.5), false, 2.0 / z)
		else:
			_background.draw_rect(r, Color(col.r, col.g, col.b, 0.25))
			_background.draw_rect(r, Color.WHITE, false, 2.0 / z)
	elif _drag == "zone_box":
		var r := Rect2(_rect_a, _rect_b - _rect_a).abs()
		_background.draw_rect(r, Color(0.8, 0.9, 1.0, 0.12))
		_background.draw_rect(r, Color(0.85, 0.95, 1.0, 0.9), false, 1.5 / z)
	elif _drag == "zone_free" and _zone_pts.size() >= 2:
		_background.draw_polyline(_zone_pts, Color.WHITE if zone_tool != "erase_free" else Color(1.0, 0.5, 0.5), 2.0 / z, true)
		_background.draw_dashed_line(_zone_pts[_zone_pts.size() - 1], _zone_pts[0], Color(1, 1, 1, 0.6), 1.5 / z, 8.0 / z)


# Every block whose orders are drawn on the map: blocks with plotted steps,
# the selection, and blocks a group plans legs for.
func _drawn_order_ids() -> Array:
	var ids := {}
	for uid: int in Game.state["orders"]:
		ids[uid] = true
	for uid: int in sel_ids:
		ids[uid] = true
	# A formation plans legs for blocks that may not be selected.
	for uid: int in _previews:
		ids[uid] = true
	if Game.state["phase"] == "paused":
		return ids.keys().filter(func(id: int) -> bool: return Game.can_control(id))
	var drawn: Array = ids.keys()
	drawn.sort()
	return drawn


func _draw_all_orders() -> void:
	for uid: int in _drawn_order_ids():
		if _units().has(uid) and not Defs.is_routing(_units()[uid]):
			_draw_orders(uid)
	var uids: Array = _units().keys()
	uids.sort()
	for uid: int in uids:
		if Defs.is_routing(_units()[uid]):
			_draw_rout(uid)


# The final ghost of each plotted route, drawn after the blocks. Keeping the
# transparent indicator above the block makes the way it is turning - and the
# way it will end up facing - easy to read, where underneath it was lost.
func _draw_frontage(u: Dictionary, pos: Vector2, angle: float, files: int, route: Dictionary, rush: bool) -> void:
	var limited: bool = not route.complete
	var z := _zoom()
	var shape := Server.Soldiers.layout(u,_ppm())
	var f := Sim.fwd(angle)
	var side := Vector2(-f.y,f.x)
	var span := Sim.span(u)
	var nose: Vector2 = pos+f*span.y*_ppm()*0.5
	var tip := nose+f*22/z
	var col := Color("ffcd73") if limited else (Color("87efff") if rush else Color.WHITE)
	for index in shape.spots.size():
		var at: Vector2 = pos+shape.spots[index].rotated(angle)
		draw_circle(at,shape.r,Color("19212bbb"),true,-1,true)
		draw_circle(at,shape.r*0.69,col,true,-1,true)
		if shape.has("angles"): draw_line(at,at+Sim.fwd(angle+shape.angles[index])*shape.r*0.85,Color("19212b"),1.5/z,true)
	draw_line(nose,tip,col,2/z,true)
	draw_colored_polygon(PackedVector2Array([tip+f*6/z,tip-f*5/z+side*6/z,tip-f*5/z-side*6/z]),col)
	var label := "%d across  ·  %d rank%s" % [files,u.rank_depth,"" if u.rank_depth==1 else "s"]
	if Sim.is_wedge(u): label = "Wedge  ·  %d at base  ·  %d ranks" % [shape.widths.max(),shape.widths.size()]
	if Sim.is_square(u): label = "Square  ·  2 ranks per face  ·  %.1f MU" % span.x
	elif files==0: label = "%s  ·  Density %s" % [str(u.formation).capitalize(),Server.Soldiers.density(u)]
	else: label = ("Break ranks  ·  " if rush else "Reform on arrival  ·  ")+label
	label += "  ·  Limited move" if limited else "  ·  %.1f MU left" % route.move_left
	if route.stam>0.05: label += "  ·  -%.0f stamina" % route.stam
	var h: float = (absf(side.y)*span.x+absf(f.y)*span.y)*_ppm()*0.5
	var below := pos.y+h+40/z < s2w(get_viewport_rect().size).y
	var offset := maxf(h+20/z,absf(tip.y-pos.y)+20/z)
	var half := _font.get_string_size(label,HORIZONTAL_ALIGNMENT_LEFT,-1,14).x*0.5/z
	var x := clampf(pos.x,s2w(Vector2.ZERO).x+half,s2w(get_viewport_rect().size).x-half)
	_text(Vector2(x,pos.y+(offset if below else -offset)),label,14,col)


func _draw_building_preview(u: Dictionary, steps: Array, route: Dictionary):
	var order: Dictionary = steps[-1]
	var at: Vector2 = order.p
	var z := _zoom()
	if order.has("assault"):
		_text(at,"Assault building",14,Color("ff9778"))
		return
	if not route.complete or route.end_pos.distance_to(at)>0.01:
		_text(at,"Out of reach",14,Color("ffce83"))
		return
	if not route.has("building_preview"):
		var wd := _get_world()
		var planned := Server.Soldiers.planned(u,steps,wd.ppm)
		var shape := Server.Soldiers.layout(planned,wd.ppm)
		var origin: Vector2 = u.pos if steps.size()==1 else steps[-2].p
		var roofs := Buildings.reachable(wd,order,route.move_left*wd.ppm,{})
		route.building_preview = Buildings.plan(roofs,order,origin,shape.base_pitch,shape.r,shape.spots.size(),wd.rect)
	var plan: Dictionary = route.building_preview
	if plan.is_empty():
		_text(at,"No room",14,Color("ffce83"))
		return
	for slot in plan.cells:
		var tint := Color("ffe087") if slot.limit>0 else Color("b6c6d8")
		draw_circle(slot.p,plan.pitch*0.29,Color(tint,0.85))
	var caption := "%d inside" % plan.inside
	if plan.inside<plan.cells.size():
		caption += " · %d %s" % [plan.cells.size()-plan.inside,"split off" if plan.split else "in cover"]
	_text(at+Vector2.UP*18/z,caption,14,Color("fff1bd"))

func _draw_ghost_tops() -> void:
	var z := _zoom()
	var ppm := _ppm()
	for uid: int in _drawn_order_ids():
		if not _units().has(uid) or Defs.is_routing(_units()[uid]):
			continue
		var u: Dictionary = _units()[uid]
		if uid in sel_ids and Game.can_control(uid) and not _previews.has(uid):
			var order := Game.get_orders(uid)
			if order.get("harass_any",false) or not order.get("harass",[]).is_empty():
				_draw_raid(uid,u.pos,Sim.span(u).y*ppm,z)
		var steps := _steps_of(uid)
		if steps.is_empty():
			continue
		var route := _walk(uid,steps)
		if steps[-1].has("buildings"):
			_draw_building_preview(u,steps,route)
			continue
		var gh: Array = route.ghosts
		if gh.is_empty():
			continue
		var files := 0
		var rush := false
		for step in steps:
			if step.has("reform"):
				files = step.reform
				rush = step.get("rush",false)
		var settings := steps.any(Server.Soldiers.is_change)
		if settings:
			u = Server.Soldiers.planned(u,steps.slice(0,route.finished_steps),ppm)
			_draw_frontage(u,route.end_pos,route.end_rot,0,route,rush)
		elif files>0:
			if not route.complete and steps[-1].has("reform"):
				var target: Dictionary = steps[-1]
				var planned := Server.Soldiers.reformed(u,ppm,files)
				var heading: float = float(target["face"]) if target.get("face",null)!=null else route.end_rot
				_draw_frontage(planned,target.p,heading,files,route,rush)
				var dims := Sim.span(planned)*ppm
				_outline(Sim.form_poly(target.p,heading,dims.x,dims.y,planned),Color("ffcd7388"),1.5/z)
				for index in route.finished_steps:
					if steps[index].has("reform"): u = Server.Soldiers.reformed(u,ppm,steps[index].reform)
				if rush: u = planned
			else:
				u = Server.Soldiers.reformed(u,ppm,files)
				_draw_frontage(u,route.end_pos,route.end_rot,files,route,rush)
		var fp := Sim.span(u)
		var w := fp.x * ppm
		var d := fp.y * ppm
		var col: Color = Defs.TEAM_COLORS[u["team"]].lightened(0.55)
		var gp: Vector2 = gh[gh.size() - 1][0]
		var grot: float = gh[gh.size() - 1][1]
		_outline(Sim.form_poly(gp, grot, w, d, u), col, 2.5 / z)
		if files>0 or settings: continue
		var nose := gp + Sim.fwd(grot) * (maxf(w, d) * 0.5 if (Sim.is_wedge(u) or Sim.is_square(u)) else d * 0.5)
		draw_line(gp, nose, col, 2.0 / z, true)
		draw_circle(gp, 3.5 / z, col)


# Where a block with no morale will run next turn.
func _draw_rout(uid: int) -> void:
	var z := _zoom()
	var u: Dictionary = _units()[uid]
	var c: Variant = _rout_walks.get(uid)
	if c == null:
		c = Sim.walk_rout(_get_world(), _units(), u)
		_rout_walks[uid] = c
	var col := Color(1.0, 0.55, 0.15, 0.95)
	var from: Vector2 = u["pos"]
	var to: Vector2 = c["end_pos"]
	if from.distance_to(to) < 1.0:
		return
	draw_dashed_line(from, to, col, 3.0 / z, 10.0 / z)
	var dir := (to - from).normalized()
	var side := Vector2(-dir.y, dir.x)
	var head := 16.0 / z
	draw_colored_polygon(PackedVector2Array([to + dir * head, to - dir * head * 0.2 + side * head * 0.7, to - dir * head * 0.2 - side * head * 0.7]), col)


# The plotted route, drawn as a band the width of the block rather than a thin
# line, so it is plain where the block will actually be and what it will have
# to get past. A backward leg is drawn hollow with a dashed centre.
func _route_band(from: Vector2, to: Vector2, w: float, col: Color, back: bool, z: float) -> void:
	var n := (to - from).normalized()
	var s := Vector2(-n.y, n.x) * (w * 0.5)
	var quad := PackedVector2Array([from + s, to + s, to - s, from - s])
	var edge := Color(col.r, col.g, col.b, 0.30 if back else 0.55)
	draw_colored_polygon(quad, Color(col.r, col.g, col.b, 0.07 if back else 0.15))
	_outline(quad, edge, 1.5 / z)
	if back:
		draw_dashed_line(from, to, edge, 1.5 / z, 8.0 / z)


# Compute a shared local plan once per board revision. Use only visible
# unit data and controlled orders. Never turn these hints into waypoints.
func raid_hint(uid: int) -> Dictionary:
	var wd := _get_world()
	if _raid_ready: return _raid_hints.get(uid,{})
	_raid_ready = true
	var ctx := Sim.MoveCtx.new()
	ctx.wd = wd
	var ids := wd.units.keys()
	ids.sort()
	for id in ids:
		if not Game.can_control(id): continue
		var o := Game.get_orders(id)
		if o.get("harass",[]).is_empty() and not o.get("harass_any",false): continue
		var label: String = STRIKES[o.get("h_pattern",0)]
		var status := "Seeking opportunity"
		if o.has("received"): status = "Awaiting orders"
		elif not o.steps.is_empty(): status = "After manual movement"
		elif _budget(id)<=0: status = "No movement left"
		else: ctx.orders[id] = o.duplicate(true)
		_raid_hints[id] = {"strike":label,"status":status}
	if ctx.orders.is_empty(): return _raid_hints.get(uid,{})
	for id in ids:
		var m := Sim.make_mover(wd,wd.units[id].duplicate(true),[])
		m.budget = _budget(id)
		m.rout = Defs.is_routing(m.u)
		ctx.movers.append(m)
		ctx.by_id[id] = m
	ctx.ranks = Server.Soldiers.new()
	ctx.ranks.setup(ctx,_rank_positions().duplicate(true))
	Sim.TurnResolution.Harass.update(ctx,false)
	for id in ctx.orders:
		var plan: Dictionary = ctx.by_id[id].auto_state
		var hint: Dictionary = _raid_hints[id]
		hint.status = ctx.orders[id].get("h_status",hint.status)
		if not plan.has("goal"): continue
		hint.goal = plan.goal
		if plan.has("contact"):
			hint.contact = plan.contact
			hint.status = Sim.TurnResolution.Harass.LABEL[plan.pattern]
	return _raid_hints.get(uid,{})

func _draw_raid(uid: int, origin: Vector2, depth: float, z: float):
	var hint := raid_hint(uid)
	if hint.is_empty(): return
	var gold := Color("ffcc68")
	var green := Color("80f2cd")
	var label := "Harass · %s · %s" % [hint.strike,hint.status]
	if not hint.has("goal"):
		_text(origin-Vector2(0,depth*0.5+46/z),label,14,gold)
		return
	var goal: Vector2 = hint.goal
	var contact: Vector2 = hint.get("contact",goal)
	var color := gold
	draw_dashed_line(origin,contact,gold,2.5/z,7/z)
	if hint.has("contact"):
		color = green
		draw_dashed_line(contact,goal,green,2.5/z,7/z)
		draw_circle(contact,5/z,Color("ff9966"))
	var back := goal.direction_to(origin)*12/z
	for angle in [-0.5,0.5]: draw_line(goal,goal+back.rotated(angle),color,3/z)
	_text(goal+Vector2(0,18/z),label,14,color)

func show_skirmish_hint(show: bool):
	skirmish_hint = {}
	if show and sel_unit in sel_ids and _units().has(sel_unit) and Game.can_control(sel_unit):
		skirmish_hint = Sim.TurnResolution.Skirmish.preview(_get_world(),sel_unit,Game.get_orders(sel_unit),_budget(sel_unit))
	queue_redraw()


func _draw_orders(uid: int) -> void:
	var z := _zoom()
	var u: Dictionary = _units()[uid]
	var ppm := _ppm()
	var fp := Sim.span(u)
	var w := fp.x * ppm
	var d := fp.y * ppm
	var base: Color = Defs.TEAM_COLORS[u["team"]]
	var col := base.lightened(0.55)
	var steps := _steps_of(uid)
	var upos: Vector2 = u["pos"]
	if skirmish_hint.get("id")==uid and uid==sel_unit and steps.is_empty():
		var hint: Vector2 = skirmish_hint.p
		if hint!=upos: draw_dashed_line(upos,hint,Color("80f2cd"),2.0/z,6.0/z)
		_text(hint+Vector2(0,18/z),skirmish_hint.label,13,Color("80f2cd"))
	var delay := float(Game.get_orders(uid).get("delay",0))
	if delay>0 and Game.state.phase=="plot":
		var travel := float(Game.get_orders(uid).courier_mu)*Server.Commanders.SECONDS_PER_MU
		var eta := "Orders in %.1f s" % delay
		if travel<=0: eta = "Orders stalled"
		elif delay>travel:
			var turns := ceili(delay/travel)-1
			eta = "Orders in %d turn(s) + %.1f s" % [turns,delay-turns*travel]
		_text(upos+Vector2(0,-d*0.5-26/z),eta,13,Color("ffd574"))
	if Game.get_orders(uid).get("detach",false):
		_text(upos+Vector2(0,-d*0.5-26/z),"Detach commander",13,Color("ffd574"))

	if not steps.is_empty() and steps[0].has("engage"):
		var label := Server.Soldiers.Engage.label(steps[0],_units())
		_text(upos+Vector2(0,-d*0.5-10/z),label,14,col)
		return
	if not steps.is_empty():
		var res := _walk(uid, steps)
		var gh: Array = res["ghosts"]
		var prev := upos
		for i in gh.size():
			var gp: Vector2 = gh[i][0]
			var grot: float = gh[i][1]
			var back: bool = res["ghost_back"][i]
			var march_width := w
			if not res.detoured and i<steps.size() and (steps[i].has("reform") or Server.Soldiers.is_change(steps[i])):
				u = Server.Soldiers.planned(u,[steps[i]],ppm)
				var dims := Sim.span(u)*ppm
				w = dims.x
				d = dims.y
				if steps[i].get("rush",false): march_width = w
			if gp.distance_to(prev) > 0.5:
				_route_band(prev, gp, march_width, col, back, z)
			prev = gp
			if i+1<gh.size() and gp.distance_to(gh[i+1][0])<0.01 and steps.any(Server.Soldiers.is_change):
				continue
			if i == gh.size() - 1:
				# The final ghost - the one that shows where the block ends
				# up facing - is drawn by _draw_ghost_tops() after the blocks,
				# so it is not hidden under the block itself.
				continue
			_outline(Sim.form_poly(gp, grot, w, d, u), col, 1.5 / z)
			var nose := gp + Sim.fwd(grot) * (maxf(w, d) * 0.5 if (Sim.is_wedge(u) or Sim.is_square(u)) else d * 0.5)
			draw_line(gp, nose, col, 2.0 / z, true)
			draw_circle(gp, 3.5 / z, col)
		if is_selected(uid) or _previews.has(uid):
			var remaining: PackedVector2Array = res["remaining_path"]
			if not remaining.is_empty():
				var from: Vector2 = res["end_pos"]
				for point in remaining:
					if from.distance_to(point) > 0.5:
						draw_dashed_line(from, point, col, 2.0 / z, 7.0 / z)
					from = point
				draw_arc(from, 9.0 / z, 0.0, TAU, 24, col, 2.0 / z, true)
			if res["route_pending"]:
				var goal: Vector2 = steps[-1]["p"]
				var amber := Color(1.0, 0.7, 0.2)
				draw_arc(goal, 10.0 / z, 0.0, TAU, 24, amber, 2.0 / z, true)
				_text(goal + Vector2(14, -12) / z, "Blocked", 13, amber)
			if steps.any(func(s): return s.has("reform") or Server.Soldiers.is_change(s)): return
			var left := float(res.move_left)
			var label := "%.1f MU left" % left
			if float(res["stam"]) > 0.05:
				label += "  ·  -%.0f stamina" % float(res["stam"])
			var end_pos: Vector2 = res["end_pos"]
			_text(end_pos + Vector2(0, -(d * 0.5 + w * 0.5) * 0.75 - 16.0 / z), label, 13, Color(1, 1, 0.8))

	var target: int = Game.get_orders(uid).get("charge", -1)
	var host: int = Game.get_orders(uid).get("attach",-1)
	if _units().has(host) and not _previews.has(uid):
		var center: Vector2 = _units()[host].pos
		draw_arc(center,16.0/z,0,TAU,32,Color("ffd574"),2.5/z,true)
		_text(center+Vector2(20,-15)/z,"Attach",13,Color("ffd574"))
	if _units().has(target) and not _previews.has(uid):
		var end: Vector2 = _units()[target]["pos"] if steps.is_empty() else steps[-1].p
		var accent := Color(1.0, 0.48, 0.15)
		draw_arc(end, 16.0 / z, 0.0, TAU, 32, accent, 2.5 / z, true)
		var label := "Chase" if Game.get_orders(uid).get("chase",false) else "Charge"
		_text(end + Vector2(20, -15) / z, label+(" blocked" if steps.is_empty() else ""), 13, accent)

	var fire: Dictionary = Game.get_orders(uid).get("fire", {})
	var fcol := Color(1.0, 0.75, 0.2, 0.9)
	if fire.get("mode") == "target":
		for id in fire.get("targets",[fire.target]):
			if not _units().has(id): continue
			var tp: Vector2 = _units()[id].pos
			draw_dashed_line(upos,tp,fcol,2.0/z,7.0/z)
			draw_arc(tp, 14.0 / z, 0.0, TAU, 24, fcol, 2.0 / z, true)
			draw_line(tp - Vector2(20.0 / z, 0), tp + Vector2(20.0 / z, 0), fcol, 1.5 / z)
			draw_line(tp - Vector2(0, 20.0 / z), tp + Vector2(0, 20.0 / z), fcol, 1.5 / z)
	elif fire.get("mode") == "area":
		var r: Rect2 = fire["rect"]
		draw_rect(r, Color(1.0, 0.75, 0.2, 0.08))
		draw_rect(r, fcol, false, 2.0 / z)
		draw_dashed_line(upos, r.get_center(), Color(1.0, 0.75, 0.2, 0.5), 1.5 / z, 7.0 / z)
	elif fire.get("mode") == "at_will":
		# Fire at will: a dashed ring at the far edge of its reach, around
		# everything it will shoot at.
		var far := 0.0
		for i in 3:
			var rb: String = Defs.BANDS[i]
			if u["ms_%s_on" % rb]:
				far = maxf(far, float(u["ms_%s_range" % rb]) * ppm + Sim.height_reach(_get_world(), u) * ppm)
		if far > 0.0:
			var dashes := 48
			for i in dashes:
				if i % 4 == 3:
					continue
				draw_arc(upos, far, TAU * i / dashes, TAU * (i + 1) / dashes, 4, fcol, 2.0 / z, true)


# What the movement circle shows for a block: "green" while its whole allowance
# is still there, "red" once its plotted route has spent it all, and "" in
# between. Only orders this machine can read are counted - the Game Master sees
# every side's, a player only their own - and a routing block takes no orders.
func move_dot(uid: int) -> String:
	if Game.state["phase"] != "plot" or not _units().has(uid):
		return ""
	var u: Dictionary = _units()[uid]
	if Defs.is_routing(u) or Sim.is_square(u):
		return ""
	if not (Game.is_gm() or str(u["team"]) == Game.role):
		return ""
	var budget := float(_walk(uid, _steps_of(uid))["budget"])
	if budget >= 0.999:
		return "green"
	if budget <= 0.001:
		return "red"
	return ""


# The movement circle sits inside the block, in its left corner on the screen.
func _draw_move_dot(u: Dictionary, pos: Vector2, rot: float, w: float, d: float, z: float, tone: String) -> void:
	var poly := Sim.form_poly(pos, rot, w, d, u)
	var corner: Vector2 = poly[0]
	for p: Vector2 in poly:
		if p.x - corner.x < -0.5 / z or (absf(p.x - corner.x) <= 0.5 / z and p.y < corner.y):
			corner = p
	var rr := clampf(minf(w, d) * 0.22, 3.0 / z, 6.0 / z)
	var t := minf(rr * 1.9 + 1.5 / z, corner.distance_to(pos) * 0.45)
	var at := corner + (pos - corner).normalized() * t
	draw_circle(at, rr + 1.0 / z, Color(0, 0, 0, 0.75))
	draw_circle(at, rr, Color(0.9, 0.18, 0.18) if tone == "red" else Color(0.16, 0.82, 0.26))


func _rank_positions() -> Dictionary:
	return Server.rank_positions if Game.is_solo() else Game.state.get("rank_positions",{})

func rank_frame() -> Dictionary:
	if not Game.is_solo():
		if playing and _tl.has("rank_frames"):
			var frames: Array = _tl.rank_frames
			if frames.is_empty(): return {}
			var index := maxi(0,int(_tl_t*30)-int(_tl.get("rank_start",0)))/int(_tl.rank_stride)
			return frames[mini(index,frames.size()-1)]
		return Game.state.get("rank_frame",{})
	if Server.rank_run==null: return {}
	var history: Array = Server.rank_run.history
	if history.is_empty(): return {}
	return history[mini(int(_tl_t*30),history.size()-1) if playing else -1]

func _fragment_overlay(points: PackedVector2Array, info: Dictionary, gap: float, r: float, zoom: float):
	var labels := Server.Soldiers.Fragments.confirmed_labels(info)
	var links := []
	var parts := Server.Soldiers.Fragments.components(points,gap,labels,links)
	for edge in links:
		draw_line(points[edge.x],points[edge.y],Color("76edd58c"),1/zoom)
	for part in parts:
		var box := Rect2(points[part[0]],Vector2.ZERO)
		for i in part: box = box.expand(points[i])
		draw_rect(box.grow(r*1.3),Color("ffcd7399"),false,1/zoom)
		if labels.is_empty(): continue
		var id := labels[part[0]]
		if info.targets.has(id):
			var target: Vector2 = info.targets[id]
			draw_dashed_line(box.get_center(),target,Color("ffcd73"),1/zoom,5/zoom)
			draw_circle(target,r,Color("ffcd73"),false,1/zoom)

func _draw_soldiers(uid: int, u: Dictionary, pos: Vector2, rot: float, w: float, d: float, frame: Dictionary, view: Rect2, zoom: float):
	var data: Dictionary = frame.get(uid,{})
	var info: Dictionary = data.get("physical",{})
	var points := PackedVector2Array()
	var angles := PackedFloat32Array()
	var r: float
	var tint: Color = Defs.TEAM_COLORS[u.team].lightened(0.24)
	if data.is_empty():
		var g := Server.Soldiers.layout(u,_ppm())
		var prev: Dictionary = _rank_positions().get(uid,{})
		var split: bool = prev.has("physical") and prev.offsets.size()==g.spots.size()
		var layout: PackedVector2Array = prev.offsets if split or (prev.get("slots",null)==g.spots and prev.get("r",0)==g.r) else g.spots
		if split: info = prev.physical
		for offset in layout: points.append(pos+offset.rotated(rot))
		r = minf(prev.r,g.r) if split else g.r
		angles = g.get("angles",angles)
	else:
		points = data.p
		angles = data.get("angles",angles)
		r = data.r
		if data.get("loose",false):
			_text(pos+Vector2(0,-24/_zoom()),"Broken ranks",14,Color("ffcd73"))
	if not playing and not u.has("garrison"):
		var hull := Sim.form_poly(pos,rot,w,d,u)
		draw_colored_polygon(hull,Color(tint,0.13))
		_outline(hull,Color(tint,0.85),1.5/_zoom())
	# Use actual soldier positions, not the nominal hull (broken ranks can spread).
	# Pad beyond the circle and facing stroke so edge antialiasing stays visible.
	var visible_points := view.grow(r + maxf(2.0/zoom, r*0.24))
	var has_data := not data.is_empty()
	var line_width := maxf(1/zoom,r*0.24)
	var selected := uid==sel_unit or uid in sel_ids
	if selected and fragment_debug and Game.is_gm():
		var gap: float = info.get("gap",0.0)
		if gap<=0: gap = Server.Soldiers.Fragments.spacing(Server.Soldiers.layout(u,_ppm()))
		_fragment_overlay(points,info,gap,r,zoom)
		if data.has("anchor"): draw_circle(data.anchor,r*1.5,Color("76edd5"),false,2/zoom)
	var roles: Dictionary = {}
	var show_strength := false
	if Game.is_gm() and Game.state.phase=="melee":
		var fight := Game.selected_melee()
		for key in ["a","b"]:
			if fight.get(key)!=uid: continue
			var report: Dictionary = fight.get(key+"_strength",{})
			show_strength = report.has("roles")
			roles = report.get("roles",{})
	var normal_ring := Color("151d24")
	var front_ring := Color("ffdb63")
	var support_ring := Color("73eeff")
	for i in points.size():
		var at := points[i]
		if not visible_points.has_point(at): continue
		var fighting: bool = has_data and data.sides[i]>=0
		if selected and not info.is_empty() and info.targets.has(info.labels[i]):
			draw_circle(at,r+1.5/zoom,Color("ffc576bd"))
		var ring := normal_ring
		if show_strength:
			fighting = roles.has(i)
			if fighting: ring = front_ring if roles[i]==1 else support_ring
		elif fighting: ring = front_ring if data.depths[i]==1 else support_ring
		draw_circle(at,r,ring,true,-1,true)
		draw_circle(at,r*(0.67 if fighting else 0.82),tint,true,-1,true)
		var facing := rot+(angles[i] if i<angles.size() else 0.0)
		draw_line(at,at+Sim.fwd(facing)*r*0.8,Color.WHITE,line_width,true)
	if not data.is_empty():
		var mouse := s2w(_mouse)
		for i in points.size():
			if points[i].distance_to(mouse)<r:
				var caption: String = ["Front","Left","Right","Rear","Free"][posmod(data.sides[i],5)]
				if data.depths[i]>0: caption += "  ·  Fighting rank %d" % data.depths[i]
				_text(mouse+Vector2(0,-22/_zoom()),"%s  ·  %d  ·  %s" % [u.get("name","Enemy"),i+1,caption],14,Color("ffdf88"))
				break

func _draw_units() -> void:
	var z := _zoom()
	var ppm := _ppm()
	var frame := rank_frame()
	var view := Rect2(s2w(Vector2.ZERO),get_viewport_rect().size/z)
	var rank_playback := playing and not frame.is_empty()
	var roster := _units()
	if playing and _tl.has("visible_enemies"):
		roster = roster.duplicate(false)
		roster.merge(_tl.visible_enemies)
		for id in roster.keys():
			if not frame.has(id): roster.erase(id)
	var ids: Array = roster.keys()
	ids.sort()
	for uid: int in ids:
		var u: Dictionary = roster[uid]
		var ps := _pose(uid)
		var pos: Vector2 = ps[0]
		var rot: float = ps[1]
		var fp := Sim.span(u)
		var w := fp.x * ppm
		var d := fp.y * ppm
		_draw_soldiers(uid,u,pos,rot,w,d,frame,view,z)
		if u.role=="commander" or u.has("commander"):
			var outer := maxf(6.0/z,0.25*ppm)
			var badge := PackedVector2Array()
			for i in 10:
				badge.append(pos+Vector2.UP.rotated(i*PI/5)*outer*(1.0 if i%2==0 else 0.48))
			draw_circle(pos,outer,Color("322311"),true,-1,true)
			draw_colored_polygon(badge,Color("ffda69"))
		if rank_playback:
			continue
		if u.get("shielded", false):
			var hull := Sim.form_poly(pos, rot, w, d, u)
			var out := Sim.fwd(rot) * 3.0 / z
			var shield := Color(0.92, 0.92, 0.95)
			draw_line(hull[0] + out, hull[1] + out, shield, 4.0 / z)
			if Sim.is_wedge(u):
				draw_line(hull[0] + out, hull[2] + out, shield, 4.0 / z)
		# The movement circle, inside the block.
		var dot := move_dot(uid)
		if dot != "":
			_draw_move_dot(u, pos, rot, w, d, z, dot)
		if is_selected(uid) and u.has("garrison"):
			var seen := {}
			for i in mini(u.soldiers,u.garrison.cells.size()):
				var slot: Dictionary = u.garrison.cells[i]
				if slot.zone<0 or seen.has(slot.zone): continue
				seen[slot.zone] = true
				var roof := Game.find_zone(slot.zone)
				if not roof.is_empty(): _outline(roof.poly,Color("ffd563"),2.5/z)
		elif is_selected(uid):
			var primary := uid == sel_unit or sel_ids.size() == 1
			var sel_hull := Sim.form_poly(pos, rot, w + 6.0 / z, d + 6.0 / z, u)
			_outline(sel_hull, Color(1.0, 0.9, 0.2) if primary else Color(1.0, 0.9, 0.2, 0.7), (2.5 if primary else 1.8) / z)

		var f := Sim.fwd(rot)
		var s := Sim.side(rot)
		var ext_y := absf(f.y) * d * 0.5 + absf(s.y) * w * 0.5
		var bw := maxf(w * 0.9, 34.0 / z)
		var bh := maxf(d * 0.07, 3.0 / z)
		var y := pos.y + ext_y + 4.0 / z
		for bar: Array in [["org", "org_max", Color(0.2, 0.85, 0.25)], ["morale", "morale_max", Color(0.3, 0.55, 1.0)], ["stamina", "stamina_max", Color(0.92, 0.2, 0.2)]]:
			var frac := clampf(float(u[bar[0]]) / maxf(float(u[bar[1]]), 0.001), 0.0, 1.0)
			draw_rect(Rect2(pos.x - bw * 0.5, y, bw, bh), Color(0, 0, 0, 0.75))
			draw_rect(Rect2(pos.x - bw * 0.5, y, bw * frac, bh), bar[2])
			y += bh + 1.0 / z
		# Casualty markers: one slot per point of magnitude, filled for each
		# marker taken. Shown when there is a tally, or on the selected block.
		var cas := int(u.get("casualties", 0))
		var mag := maxi(int(u.get("magnitude", 3)), 1)
		if cas > 0 or is_selected(uid):
			var pip := maxf(4.0 / z, 2.5)
			var gap := 1.5 / z
			var px := pos.x - (mag * (pip + gap) - gap) * 0.5
			for i in mag:
				var slot := Rect2(px, y, pip, pip)
				draw_rect(slot, Color(0.95, 0.8, 0.2) if i < cas else Color(0.22, 0.22, 0.26))
				draw_rect(slot, Color(0, 0, 0, 0.8), false, 1.0 / z)
				px += pip + gap
			y += pip + 1.0 / z
		# Ammo: shown on the selected block, and whenever it has run dry.
		if u["role"] == "missile" and (is_selected(uid) or float(u.get("ammo", 0.0)) <= 0.0):
			if float(u.get("ammo", 0.0)) <= 0.0:
				_text(Vector2(pos.x, y + 9.0 / z), "Out of ammo", 12, Color(1.0, 0.5, 0.3))
			else:
				_text(Vector2(pos.x, y + 9.0 / z), "Ammo %s / %s" % [_fmt(float(u["ammo"])), _fmt(float(u.get("ammo_max", 0.0)))], 12, Color(1.0, 0.9, 0.55))
			y += 16.0 / z
		if Defs.is_routing(u):
			_outline(Sim.unit_poly(pos, rot, w, d), Color(1.0, 0.55, 0.15), 2.5 / z)
			_text(pos, "ROUT", 13, Color(1.0, 0.65, 0.25))
		if w * z > 30.0 or u.role=="commander":
			_text(Vector2(pos.x, pos.y - ext_y - 10.0 / z), u["name"], 12, Color(1, 1, 1))


func _draw_overlays() -> void:
	var st: Dictionary = Game.state
	var z := _zoom()
	var ppm := _ppm()

	# A selected supply block shows the ground it can resupply.
	for sid: int in sel_ids:
		if playing or not _units().has(sid):
			continue
		var su: Dictionary = _units()[sid]
		var officer := Server.Commanders.source(su)
		if not officer.is_empty() and officer.command_radius>0:
			draw_arc(su.pos,officer.command_radius*ppm,0,TAU,128,Color("ffd574c0"),2.0/z,true)
		if not Sim.is_supplier(su):
			continue
		var sr := float(su.get("supply_radius", 0.0)) * ppm
		if sr > 0.0:
			draw_arc(su["pos"], sr, 0.0, TAU, 96, Color(0.45, 0.95, 0.55, 0.6), 1.5 / z, true)

	for sid: int in sel_ids:
		if playing or not _units().has(sid) or _units()[sid]["role"] != "missile":
			continue
		var u: Dictionary = _units()[sid]
		var pos: Vector2 = u["pos"]
		var rot := float(u["rot"])
		var a0 := 0.0
		var a1 := TAU
		if u["front_only"]:
			a0 = rot - PI * 0.25
			a1 = rot + PI * 0.25
		var reach := 0.0
		var extra := Sim.height_reach(_get_world(), u) * ppm
		for i in 3:
			var b: String = Defs.BANDS[i]
			if not u["ms_%s_on" % b]:
				continue
			var r := float(u["ms_%s_range" % b]) * ppm + extra
			reach = maxf(reach, r)
			var c := BAND_COLORS[i]
			c.a = 0.8
			draw_arc(pos, r, a0, a1, 72, c, 1.5 / z, true)
		if u["front_only"] and reach > 0.0:
			draw_line(pos, pos + Vector2(cos(a0), sin(a0)) * reach, Color(1, 0.9, 0.5, 0.45), 1.0 / z)
			draw_line(pos, pos + Vector2(cos(a1), sin(a1)) * reach, Color(1, 0.9, 0.5, 0.45), 1.0 / z)

	if _drag == "area":
		var r := Rect2(_rect_a, _rect_b - _rect_a).abs()
		draw_rect(r, Color(1.0, 0.75, 0.2, 0.15))
		draw_rect(r, Color(1.0, 0.85, 0.3), false, 2.0 / z)
	elif _drag in ["box", "shoot_box"]:
		var r := Rect2(_rect_a, _rect_b - _rect_a).abs()
		draw_rect(r, Color(0.6, 0.8, 1.0, 0.12))
		draw_rect(r, Color(0.7, 0.85, 1.0, 0.9), false, 1.5 / z)

	if playing:
		for shot: Array in _tl.get("shots", []):
			var age := _tl_t - float(shot[0])
			if age < 0.0 or age > 0.45:
				continue
			var shown := rank_frame() if _tl.has("visible_enemies") else _units()
			if not shown.has(shot[1]) or not shown.has(shot[2]):
				continue
			var from: Vector2 = shot[3] if shot.size()>=5 else _tl_pose(shot[1])[0]
			var to: Vector2 = shot[4] if shot.size()>=5 else _tl_pose(shot[2])[0]
			draw_line(from, to, Color(1.0, 0.9, 0.4, 0.8 * (1.0 - age / 0.45)), 2.0 / z, true)

	if st["phase"] == "missile":
		for uid: int in Game.pending_shooters():
			var u: Dictionary = _units()[uid]
			var poly := Sim.form_poly(u["pos"], u["rot"], u["w"] * ppm + 6.0 / z, u["d"] * ppm + 6.0 / z, u)
			var tint := Color("52ebff") if uid in selected_shooters else Color("ffbb36")
			_outline(poly, Color(tint, 0.3), 11.0 / z)
			_outline(poly, tint, 3.0 / z)
		for row: Dictionary in st["missile_report"]:
			if _units().has(row["s"]) and _units().has(row["t"]):
				var from: Vector2 = row.get("origin",_units()[row.s].pos)
				var to: Vector2 = row.get("impact",_units()[row.t].pos)
				if from.distance_to(_units()[row.s].pos)>5.0/z:
					draw_circle(from,4.0/z,Color(1.0,0.8,0.3))
				draw_line(from, to, Color(1.0, 0.8, 0.3, 0.8), 2.0 / z, true)
				draw_circle(to, 5.0 / z, Color(1.0, 0.8, 0.3))

	if st["phase"] == "melee":
		_draw_melees(ppm, z)


# Use the same screen-sized targets for drawing and picking crowded fights.
func _fight_markers(pending: Array) -> Array[Vector2]:
	var points: Array[Vector2] = []
	var gap := 32.0 / _zoom()
	for e: Dictionary in pending:
		var p: Vector2 = (_units()[e["a"]]["pos"] + _units()[e["b"]]["pos"]) * 0.5
		var i := 0
		while i < points.size():
			if points[i].distance_to(p) < gap - 0.001:
				p.y += gap
				i = 0
			else:
				i += 1
		points.append(p)
	return points


func _choose_fight(wp: Vector2) -> bool:
	var pending := Game.pending_melees()
	var points := _fight_markers(pending)
	var uid := unit_at(wp)
	var nearest := INF
	var pick := -1
	for i in pending.size():
		var dist := wp.distance_to(points[i]) * _zoom()
		if dist < nearest and (dist <= 15.0 or uid in [pending[i]["a"], pending[i]["b"]]):
			nearest = dist
			pick = i
	if pick < 0:
		return false
	Game.select_melee(pending[pick]["ruling_id"])
	return true


func _draw_melees(ppm: float, z: float) -> void:
	var pending := Game.pending_melees()
	var points := _fight_markers(pending)
	var pulse := 0.82 + 0.18 * sin(Time.get_ticks_msec() / 240.0)
	var drawn := {}
	for i in pending.size():
		var e: Dictionary = pending[i]
		for uid: int in [e["a"], e["b"]]:
			var u: Dictionary = _units()[uid]
			draw_line(u["pos"], points[i], Color(1, 0.12, 0.16, 0.65), 2.0 / z, true)
			if drawn.has(uid):
				continue
			drawn[uid] = true
			var poly := Sim.form_poly(u["pos"], u["rot"], u["w"] * ppm + 6.0 / z, u["d"] * ppm + 6.0 / z, u)
			_outline(poly, Color(1, 0, 0, 0.13 * pulse), 16.0 / z)
			_outline(poly, Color(1, 0, 0, 0.32 * pulse), 9.0 / z)
			_outline(poly, Color(1, 0.09, 0.13, pulse), 3.0 / z)
	for i in pending.size():
		var active: bool = pending[i]["ruling_id"] == Game.state.get("selected_melee", -1)
		draw_circle(points[i], 15.0 / z, Color.GOLD if active else Color.WHITE, true, -1, true)
		draw_circle(points[i], 12.5 / z, Color("b51226"), true, -1, true)
		_text(points[i], str(i + 1), 14, Color.WHITE)
