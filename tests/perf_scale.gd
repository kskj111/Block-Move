extends SceneTree

# Headless CPU benchmark. Compare hashes on the same Godot build.
const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")
const Contact = preload("perf_contact.gd")

func _initialize():
	for kind in ["contact","large","terrain"]:
		var state := Contact.battle() if kind=="contact" else _army(kind=="terrain")
		var start := Time.get_ticks_usec()
		var ctx := Sim.start_move(state)
		ctx.ranks = Soldiers.new()
		ctx.ranks.setup(ctx)
		ctx.cache_rewinds = true
		var initial := Sim.checkpoint(ctx)
		var result := Sim.step_move(ctx,true)
		var elapsed := Time.get_ticks_usec()-start
		var fingerprint := hash([ctx.ranks.history,ctx.ranks.fights,result])
		print("PERF ",kind," us=",elapsed," ticks=",ctx.tick," hash=",fingerprint)
		if kind=="contact":
			start = Time.get_ticks_usec()
			Sim.rewind_to(ctx,initial,4.9)
			print("PERF rewind us=",Time.get_ticks_usec()-start," hash=",hash(ctx.ranks.history))
	quit()

func _army(terrain: bool) -> Dictionary:
	var state := Defs.new_state()
	state.map.merge({"w":6400,"h":4000,"width_mu":320},true)
	for i in 80:
		var pos := Vector2(200+(i%10)*600,200+(i/10)*450)
		var u := Defs.new_unit(i+1,"red" if i%2==0 else "blue",pos)
		u.merge({"rot":0.0,"soldiers":60,"move":8.0,"speed":4.0},true)
		state.units[i+1]=u
		state.orders[i+1]={"steps":[{"p":pos+Vector2(100,0),"face":null,"back":false}]}
	if terrain:
		for i in 400:
			var c := Vector2(150+(i%25)*250,415+(i/25)*225)
			var poly := PackedVector2Array([c,c+Vector2(22,0),c+Vector2(22,22),c+Vector2(0,22)])
			state.zones.append(Defs.new_zone(i+1,"building",poly))
	return state
