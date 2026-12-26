extends SceneTree

# CPU benchmark, not a GPU/FPS benchmark.
# Run with: godot --headless --path . -s tests/perf_start.gd
# Compare SHA256 against the same test on the unmodified project and same
# Godot build; identical digests cover the full history, result and fights.
const Sim = preload("res://scripts/sim.gd")
const Defs = preload("res://scripts/defs.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")
const Sync = preload("res://scripts/server/rank_sync.gd")
const NetSync = preload("res://scripts/net_sync.gd")

func _initialize() -> void:
	call_deferred("run")
func run() -> void:
	var state := Defs.new_state()
	state.map.w=3200
	state.map.h=2400
	state.map.width_mu=160
	for i in 24:
		var id := i+1
		var pos := Vector2(200+(i%6)*450,200+(i/6)*450)
		var u := Defs.new_unit(id,"red" if i%2==0 else "blue",pos)
		u.soldiers=60
		u.speed=4.0
		u.move=8.0
		state.units[id]=u
		state.orders[id]={"steps":[{"p":pos+Vector2(100,0),"face":null,"back":false}]}
	var expected_digest := ""
	var ok := true
	for trial in 2:
		var start := Time.get_ticks_usec()
		var ctx := Sim.start_move(state.duplicate(true))
		ctx.ranks=Soldiers.new()
		ctx.ranks.setup(ctx)
		var result := Sim.step_move(ctx,true)
		var sim_us := Time.get_ticks_usec()-start
		var tl := {"frames":result.frames,"shots":result.shots,"duration":result.duration}
		start=Time.get_ticks_usec()
		Sync.attach(tl,ctx.ranks.history,state.units)
		var pack := NetSync.encode(var_to_bytes(tl))
		var pack_us:= Time.get_ticks_usec()-start
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(var_to_bytes([ctx.ranks.history,result,ctx.ranks.fights]))
		var actual := digest.finish().hex_encode()
		print("SHA256 ",actual)
		if trial == 0: expected_digest = actual
		ok = ok and actual == expected_digest and NetSync.decode(pack) == tl
		ok = ok and ctx.ranks.history.size() > 1
		print("BENCH sim_us=",sim_us," pack_us=",pack_us," ticks=",ctx.ranks.history.size()," bytes=",pack.size()," history_hash=",hash(ctx.ranks.history)," result_hash=",hash(result))
	print("Deterministic replay and network round-trip: ", ok)
	quit(0 if ok else 1)
