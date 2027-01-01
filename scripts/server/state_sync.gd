extends RefCounted

# Filter the authoritative state before computing a peer's revision delta.
# The returned view shares nested data with state until the server snapshots it.
const Defs = preload("res://scripts/defs.gd")
const RankSync = preload("rank_sync.gd")
const Sim = preload("res://scripts/sim.gd")


# The blocks a side can see: its own and its allies', and any enemy block one
# of its own or its allies can spot. With the map's spotting distance at 0 the
# fog is off and all are shown.
static func visible_units(state: Dictionary, team: String) -> Dictionary:
	var base := float(state["map"].get("spot_mu", 0.0))
	if base <= 0.0:
		return state["units"]
	return visible_in_world(state,team,Sim.make_world(state),base)


static func visible_in_world(state: Dictionary, team: String, wd, base: float) -> Dictionary:
	var mine: Array = []
	var out := {}
	for uid: int in state["units"]:
		# Allied blocks are shown and spot together.
		if Defs.allied(wd.allies, state["units"][uid]["team"], team):
			out[uid] = state["units"][uid]
			mine.append(uid)
	if mine.is_empty():
		return out
	var ranges := {}
	var reach_squared := {}
	for m: int in mine:
		var distance := Sim.spot_range(wd, state["units"][m], base)
		ranges[m] = distance
		# Target terrain can only shorten range. Garrison sight originates
		# at occupied roofs instead of the nominal center.
		var reach: float = distance*wd.ppm+0.01
		reach_squared[m] = reach*reach
	for uid: int in state["units"]:
		if out.has(uid):
			continue
		var target: Dictionary = state.units[uid]
		for m: int in mine:
			var spotter: Dictionary = state.units[m]
			if not spotter.has("garrison") and not target.has("garrison") and spotter.pos.distance_squared_to(target.pos)>reach_squared[m]:
				continue
			if Sim.can_see(wd,spotter,target,float(ranges[m]),state.orders):
				out[uid] = state["units"][uid]
				break
	return out


static func state_for(state: Dictionary, log_meta: Array, r: String) -> Dictionary:
	var s := state.duplicate(false)
	# A player sees their own side's orders; a spectator none at all. The Game
	# Master sees every order, because they plot for any side.
	if r in Defs.TEAMS:
		var visible := {}
		for uid: int in state["orders"]:
			if state["units"].has(uid) and state["units"][uid]["team"] == r:
				visible[uid] = state["orders"][uid]
		s["orders"] = visible
	elif r != "gm":
		s["orders"] = {}
		s.erase("brace_paid")
	# A player only sees their own side's formations and fog-filtered view.
	if r in Defs.TEAMS:
		var mine: Array = []
		for g: Array in state["groups"]:
			if not g.is_empty() and state["units"].has(g[0]) and state["units"][g[0]]["team"] == r:
				mine.append(g)
		s["groups"] = mine
		var vis := visible_units(state, r)
		s["units"] = vis
		if state["phase"] == "paused":
			for field in ["budgets", "editing", "brace_paid"]:
				if not state.has(field): continue
				s[field] = {}
				for uid: int in state[field]:
					if vis.has(uid) and vis[uid]["team"] == r:
						s[field][uid] = state[field][uid]
		if float(state["map"].get("spot_mu", 0.0)) > 0.0:
			var engs: Array = state["engagements"]
			var shown: Array = engs.filter(func(e: Dictionary) -> bool:
				return vis.has(e.get("a")) and vis.has(e.get("b")))
			# Supporting formations may be out of sight even if both
			# principal combatants are visible. Never edit the GM record.
			for i in shown.size():
				var fight: Dictionary = shown[i]
				if not fight.has("ranks"): continue
				var ranks := RankSync.visible(fight.ranks,vis)
				if ranks.size()==fight.ranks.size(): continue
				var filtered := fight.duplicate(false)
				filtered.ranks = ranks
				filtered.rank_note = fight.rank_note.get_slice("\n",0)
				shown[i] = filtered
			s["engagements"] = shown
			var cur := int(state["eng_index"])
			s["eng_index"] = engs.slice(0, cur).filter(func(e: Dictionary) -> bool:
				return vis.has(e["a"]) and vis.has(e["b"])).size()
			s["missile_report"] = state["missile_report"].filter(func(row: Dictionary) -> bool:
				return vis.has(row.get("s")) and vis.has(row.get("t")))
			# Seeing a unit at review time doesn't grant its earlier positions.
			# Playback separately checks visibility at each shot tick.
			for i in s.missile_report.size():
				var shot: Dictionary = s.missile_report[i].duplicate()
				for key in ["origin","impact","shot_time","distance_mu"]: shot.erase(key)
				s.missile_report[i] = shot
			s["recovery"] = state["recovery"].filter(func(row: Dictionary) -> bool:
				return vis.has(row.get("id")))
			s["overruns"] = state["overruns"].filter(func(o: Dictionary) -> bool:
				return vis.has(o.get("a")) and vis.has(o.get("b")))
			var ask: Dictionary = state.get("ask", {})
			if not ask.is_empty() and (not vis.has(ask.get("a")) or not vis.has(ask.get("b"))):
				s["ask"] = {}
			for key: String in ["touched", "routers", "forced", "fighters", "fled", "stopped"]:
				var fd := {}
				for uid: int in state[key]:
					if vis.has(uid):
						fd[uid] = state[key][uid]
				s[key] = fd
			var flog: Array = []
			var lg: Array = state["log"]
			for i in lg.size():
				var meta: Dictionary = log_meta[i] if i < log_meta.size() else {}
				if meta.is_empty():
					flog.append(lg[i])
					continue
				if meta.has("team") and String(meta["team"]) == r:
					flog.append(lg[i])
					continue
				var mu: Array = meta.get("units", [])
				if not mu.is_empty() and mu.all(func(uid: int) -> bool: return vis.has(uid)):
					flog.append(lg[i])
			s["log"] = flog
	# Even a visible melee can involve another concealed opponent.
	if r!="gm" and not s.engagements.is_empty():
		s.engagements = s.engagements.duplicate()
		for i in s.engagements.size():
			var e: Dictionary = s.engagements[i].duplicate()
			e.erase("a_strength")
			e.erase("b_strength")
			s.engagements[i] = e
	return s
