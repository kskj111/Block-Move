extends SceneTree

# Paired measurements of the same 576-soldier crossing battle, including
# processing the complete contact history when damage is frozen.
const Battle = preload("res://tests/perf_contact.gd")
const Sim = preload("res://scripts/sim.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")

func _initialize():
	run.call_deferred()

func run():
	var reference := []
	var expected := {}
	var expected_fights := {}
	var times := [[],[]]
	var freeze_times := []
	for mode in [0,1,1,0,0,1]:
		var state := Battle.battle()
		var ctx := Sim.start_move(state)
		ctx.ranks = Soldiers.new()
		ctx.ranks.participation.enabled = mode==1
		var start := Time.get_ticks_usec()
		ctx.ranks.setup(ctx)
		var result := Sim.step_move(ctx,true)
		var reports: Array = ctx.ranks.reports(state)
		var freeze := Time.get_ticks_usec()
		ctx.ranks.participation.freeze(reports,state.units,ctx.ranks.groups)
		var end := Time.get_ticks_usec()
		times[mode].append(end-start)
		if mode: freeze_times.append(end-freeze)
		# Require exact repeats within each mode. Across modes the damage
		# fields differ by design, so verify them before comparing all other data.
		var fights: Dictionary = ctx.ranks.fights
		if not expected.has(mode):
			expected[mode] = reports
			expected_fights[mode] = fights
		var physical := fights.duplicate(true)
		for fight in physical.values():
			for id in [fight.a,fight.b]:
				var data: Dictionary = fight.contact[id]
				var other: Dictionary = fight.contact[fight.b if id==fight.a else fight.a]
				var field := "integrity_scale" if mode else "formation"
				var factor: Variant = Soldiers.Impact.integrity_factor(data.integrity,other.integrity) if mode else mini(0,1-Soldiers.Impact.condition(data.integrity))
				if data.get(field)!=factor:
					push_error("Unexpected integrity modifier in mode %d" % mode)
					quit(1)
					return
				data.erase(field)
		var outcome := [hash(ctx.ranks.history),hash(result),hash(physical)]
		if reference.is_empty(): reference = outcome
		var valid: bool = reports.any(func(e): return e.has("a_strength") and e.a_strength.total>0) if mode else reports.all(func(e): return not e.has("a_strength"))
		print("enabled ",mode," us ",end-start," freeze_us ",end-freeze," hashes ",outcome)
		if not valid or reference!=outcome or expected[mode]!=reports or expected_fights[mode]!=fights:
			push_error("Unexpected participation, movement or replay divergence")
			quit(1)
			return
	for results in times: results.sort()
	freeze_times.sort()
	print("Median microseconds legacy %d enabled %d freeze %d" % [times[0][1],times[1][1],freeze_times[1]])
	quit(0)
