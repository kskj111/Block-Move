extends "perf_scale.gd"

# Working-tree baseline on Godot 4.7.2, before bounding cross-group grids.
# In an isolated copy, append -- --snapshot to write binary comparison files.
const ORDER_HASHES := {"normal":3263965890, "reform":2875342034, "rush":1241914327, "both":3513497056}

func _initialize():
	var ok := true
	for kind in ORDER_HASHES:
		var state := _army(false)
		for uid in state.orders:
			var step: Dictionary = state.orders[uid].steps[0]
			if kind in ["rush","both"]: step.rush = true
			if kind in ["reform","both"]: step.reform = 6
		var start := Time.get_ticks_usec()
		var ctx := Sim.start_move(state)
		ctx.ranks = Soldiers.new()
		ctx.ranks.setup(ctx)
		ctx.cache_rewinds = false
		var result := Sim.step_move(ctx,true)
		var elapsed := Time.get_ticks_usec()-start
		var snapshot := [ctx.ranks.history,ctx.ranks.fights,result]
		var fingerprint := hash(snapshot)
		print("PERF ",kind," us=",elapsed," ticks=",ctx.tick," hash=",fingerprint)
		if fingerprint != ORDER_HASHES[kind]:
			push_error("Movement changed for "+kind)
			ok = false
		if "--snapshot" in OS.get_cmdline_user_args():
			var file := FileAccess.open("res://orders-"+kind+".bin",FileAccess.WRITE)
			if file == null:
				push_error("Cannot write snapshot for "+kind)
				ok = false
				continue
			file.store_var([snapshot,ctx.ranks.p,ctx.ranks.local_slot,ctx.ranks.radius,ctx.ranks.shove])
			file.close()
	quit(0 if ok else 1)
