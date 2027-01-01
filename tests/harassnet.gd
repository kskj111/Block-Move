extends RefCounted

# Empty dedicated server, auto-resolve off. Connect via --harassnet --side=gm.
var tree: SceneTree

func run(main: Node,args: Dictionary):
	tree = main.get_tree()
	start.call_deferred(args)

func wait_for(test: Callable,label: String) -> bool:
	for i in 160:
		if test.call(): return true
		await tree.create_timer(0.05).timeout
	push_error("Timed out "+label)
	tree.quit(1)
	return false

func start(args: Dictionary):
	if not await wait_for(func(): return Game.role=="gm","GM"): return
	for i in 4:
		Game.add_unit("red" if i<2 else "blue",Vector2(400+250*(i/2),400+250*(i%2)))
	if not await wait_for(func(): return Game.state.units.size()==4,"units"): return
	Game.edit_orders({1:{"harass":[3,4],"h_pattern":2,"h_direction":1,"h_risk":3,"h_once":1},2:{"harass_any":true}})
	if not await wait_for(func(): return Game.state.orders.get(2,{}).has("harass_any"),"delivery"): return
	Game.leave()
	await tree.create_timer(0.4).timeout
	Game.connect_to("127.0.0.1",int(args.port),"Scout","red","")
	if not await wait_for(func(): return Game.role=="red" and Game.state.orders.has(2),"rejoin"): return
	var o := Game.get_orders(1)
	if o.get("harass")!=[3,4] or o.h_pattern!=2 or o.h_direction!=1 or o.h_risk!=3 or o.h_once!=1 or not Game.get_orders(2).has("harass_any") or Game.state.orders.has(3):
		push_error("reconnect order mismatch")
		tree.quit(1)
		return
	Game.edit_orders({1:{"harass":[]}})
	if not await wait_for(func(): return not Game.state.orders[1].has("harass") and Game.state.orders[2].harass_any,"cancel"): return
	print("HARASSNET PASS")
	tree.quit()
