extends RefCounted

# Run the actual solo server, skipping animation time and declining optional
# damage so only the existing forced-fight casualty rule affects the routers.
var failures := 0

func check(ok: bool, label: String):
	print("CHASE ", "PASS " if ok else "FAIL ",label)
	if not ok: failures += 1

func run(main: Node, _args: Dictionary):
	start.call_deferred(main)

func resolve():
	Server.resolve_turn(1)
	for i in 24:
		match Server.state.phase:
			"move","pursue": Server.movement_finished()
			"melee":
				var e: Dictionary = Server.state.engagements[Server.state.eng_index]
				Server.select_melee(1,e.ruling_id)
				Server.apply_melee(1,{"skip":true,"ruling_id":e.ruling_id})
			"recover": Server.apply_recovery(1,[])
			"plot": return
			_:
				check(false,"unexpected phase "+Server.state.phase)
				return
	check(false,"turn did not finish")

func start(main: Node):
	var s := Server.state
	s.auto_resolve=false
	s.pause_after=false
	var a := Game.add_unit("red",Vector2(300,500))
	var b := Game.add_unit("blue",Vector2(530,500))
	s.units[a].merge({"rot":0.0,"move":14.0,"speed":8.0,"cohesion":1,"snap":true},true)
	s.units[b].merge({"rot":0.0,"move":2.0,"speed":2.0,"morale":0.0,"magnitude":2},true)
	Game.edit_orders({a:{"steps":[],"charge":b,"chase":true}})
	check(Server.get_orders(a).get("chase",false),"issued persistent order")
	Game.edit_orders({a:{"steps":[],"charge":b}})
	check(not Server.get_orders(a).has("chase"),"single charge replaces chase")
	Game.edit_orders({a:{"steps":[],"charge":b,"chase":true}})
	var owner := Server._state_for("red")
	var opponent := Server._state_for("blue")
	check(owner.orders[a].get("chase",false) and not opponent.orders.has(a),"only the issuing team sees its order")
	var restored := preload("res://scripts/server/scenario_manager.gd").upgrade(bytes_to_var(var_to_bytes(s)))
	check(restored.orders[a].get("chase",false) and restored.orders[a].charge==b,"save round trip")
	Server.set_ally(1,"red","blue",true)
	check(not Server.get_orders(a).has("charge") and not Server.get_orders(a).has("chase"),"alliance cancels chase")
	Server.set_ally(1,"red","blue",false)
	Game.edit_orders({a:{"steps":[],"charge":b,"chase":true}})
	var hidden := s.duplicate(true)
	hidden.map.spot_mu=0.1
	var ctx := preload("res://scripts/sim.gd").start_move(hidden)
	check(ctx.by_id[a].steps.is_empty() and not ctx.by_id[a].charge_goal.is_finite(),"no route to unseen target")
	var initial_turn: int = s.turn
	for i in 6:
		if not s.units.has(b): break
		var turn: int = s.turn
		resolve()
		print("Turn ",s.turn," ",s.units[a].pos," ",Server.get_orders(a)," target ",s.units[b].pos if s.units.has(b) else "gone")
		check(s.turn==turn+1,"finite movement turn")
		if s.units.has(b):
			check(Server.get_orders(a).get("chase",false) and Server.get_orders(a).get("charge")==b,"chase carried over")
		if s.turn==turn: break
	check(s.turn>=initial_turn+3 and not s.units.has(b),"repeated routing casualties remove target")
	check(not Server.get_orders(a).has("charge") and not Server.get_orders(a).has("chase"),"target removal clears order")
	main.get_tree().quit(int(failures>0))
