extends SceneTree

# godot --headless --path . -s tests/perf_contact.gd
# Compare background resolution against a full-radius synchronous simulation.

const Sim = preload("res://scripts/sim.gd")
const Defs = preload("res://scripts/defs.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")

class ReferenceRanks:
	extends Soldiers

	func neighbors(skip_groups: Dictionary = {}, _short_reach := false) -> Array:
		return super.neighbors(skip_groups, false)


static func battle() -> Dictionary:
	var state := Defs.new_state()
	state.map.merge({"w":1600,"h":1400,"width_mu":80},true)
	for i in 12:
		var blue := i >= 5
		var pos := Vector2(1120 if blue else 480, 190+170*((i-5) if blue else (i+1)))
		var u := Defs.new_unit(i+1,"blue" if blue else "red",pos)
		u.merge({"rot":PI if blue else 0.0,"soldiers":48,"w":8.0,"d":3.0,"speed":6.0,"move":32.0},true)
		state.units[i+1] = u
		var dest := Vector2(480 if blue else 1120,pos.y)
		state.orders[i+1] = {"steps":[{"p":dest,"face":null,"back":false}],"fire":{"mode":"none"}}
	return state

func _initialize():
	run.call_deferred()

func run():
	var game := root.get_node("Game")
	var server := root.get_node("Server")
	game.start_solo("Benchmark")
	var state := battle()
	var start := Time.get_ticks_usec()
	game.state.assign(state)
	server.commit()
	var ctx := Sim.start_move(state.duplicate(true))
	ctx.ranks = ReferenceRanks.new()
	ctx.ranks.setup(ctx)
	var setup := Time.get_ticks_usec()
	var result := Sim.step_move(ctx,true)
	print("setup ",setup-start," sim ",Time.get_ticks_usec()-setup," ticks ",ctx.tick," history ",hash(ctx.ranks.history)," result ",hash(result)," fights ",hash(ctx.ranks.fights))
	start = Time.get_ticks_usec()
	game.resolve_turn()
	var dispatch := Time.get_ticks_usec()-start
	var frames := 0
	while game.state.phase=="calculating" and Time.get_ticks_usec()-start<30000000:
		await process_frame
		frames += 1
	print("dispatch_us ",dispatch," frames ",frames," total_us ",Time.get_ticks_usec()-start," phase ",game.state.phase)
	var ok: bool = frames>1 and game.state.phase=="move" and not ctx.ranks.fights.is_empty()
	ok = ok and server.rank_run.history==ctx.ranks.history
	ok = ok and server.rank_run.fights==ctx.ranks.fights and server._pending==result
	game.abort_to_plot()
	game.resolve_turn()
	game.abort_to_plot()
	var deadline := Time.get_ticks_msec()+10000
	while not server._move_tasks.is_empty() and Time.get_ticks_msec()<deadline:
		await process_frame
	ok = ok and server._move_tasks.is_empty() and game.state.phase=="plot" and server._move_ctx==null
	print("Replay and cancellation: ",ok)
	quit(0 if ok else 1)
