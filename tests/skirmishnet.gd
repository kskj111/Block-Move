extends RefCounted

# Empty dedicated server, auto-resolve off. Connect via --skirmishnet --side=gm.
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
	for id in [1,2]: Game.gm_set_unit_field(id,"role","missile")
	if not await wait_for(func(): return Game.state.units[2].role=="missile","missile"): return
	var changes := {}
	for id in [1,2]:
		changes[id] = {"skirmish":true,"sk_range":2,"sk_radius":3,"sk_risk":0,
			"fire":{"mode":"target","target":3,"targets":[3,4]}}
	Game.edit_orders(changes)
	if not await wait_for(func(): return Game.state.orders.get(2,{}).get("skirmish",false),"delivery"): return
	Game.leave()
	await tree.create_timer(0.4).timeout
	Game.connect_to("127.0.0.1",int(args.port),"Scout","red","")
	if not await wait_for(func(): return Game.role=="red" and Game.state.orders.has(2),"rejoin"): return
	for id in [1,2]:
		var o := Game.get_orders(id)
		if not o.get("skirmish",false) or o.sk_range!=2 or o.sk_radius!=3 or o.sk_risk!=0 or o.fire.targets!=[3,4]:
			push_error("reconnect order mismatch")
			tree.quit(1)
			return
	Game.edit_orders({1:{"skirmish":false}})
	if not await wait_for(func(): return not Game.state.orders[1].get("skirmish",false) and Game.state.orders[2].skirmish,"disable"): return
	print("SKIRMISHNET PASS")
	tree.quit()
