extends SceneTree

# Headless CPU benchmark and result check for the frontage steering options.
# Run with: godot --headless --path . -s tests/perf_frontage.gd

const Sim = preload("res://scripts/sim.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")
const Contact = preload("perf_contact.gd")

const EXPECTED := {"none":1974257604, "spread":431045267, "snap":2121545722, "both":3796320779}

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var ok := true
	for mode in ["none", "spread", "snap", "both"]:
		var state := Contact.battle()
		if mode == "spread" or mode == "both":
			for uid in state.units:
				state.units[uid]["max_frontage"] = true
		if mode == "snap" or mode == "both":
			for uid in state.units:
				state.units[uid]["snap"] = true
		var start := Time.get_ticks_usec()
		var ctx := Sim.start_move(state)
		ctx.ranks = Soldiers.new()
		ctx.ranks.setup(ctx)
		var result := Sim.step_move(ctx, true)
		var elapsed := Time.get_ticks_usec() - start
		var fingerprint := hash([ctx.ranks.history, ctx.ranks.fights, result])
		print("PERF frontage=%s us=%d ticks=%d hash=%d" % [mode, elapsed, ctx.tick, fingerprint])
		if fingerprint != EXPECTED[mode]:
			push_error("Frontage simulation changed for %s: %d != %d" % [mode, fingerprint, EXPECTED[mode]])
			ok = false
	print("Frontage benchmark hashes unchanged: ", ok)
	quit(0 if ok else 1)
