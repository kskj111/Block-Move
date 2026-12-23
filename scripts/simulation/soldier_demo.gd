extends RefCounted
const Defs = preload("../defs.gd")
const Soldiers = preload("soldiers.gd")

static func populate(state: Dictionary):
	state.map.merge({"w":1000.0,"h":660.0,"width_mu":50.0},true)
	state.pause_after = false
	# Two independent encounters on the normal board, using ordinary plot orders.
	for row in [
		["Red point","red",180,161,800,7.0,7.0,"wedge",28,10,10,10],
		["Blue screen","blue",810,161,220,13.0,2.6,"line",40,4,3,3],
		["Red guard","red",180,492,800,9.0,3.0,"line",30,8,7,8],
		["Blue guard","blue",810,492,220,9.0,3.0,"line",30,8,5,6]]:
		var uid: int = state.next_id
		state.next_id += 1
		var u := Defs.new_unit(uid,row[1],Vector2(row[2],row[3]))
		u.merge(Soldiers.DEFAULTS)
		u.merge({"name":row[0],"w":row[5],"d":row[6],"formation":row[7],"soldiers":row[8],
			"density":row[9],"mass":row[10],"acceleration":row[11]/10.0,"move":31.0,"speed":5.0},true)
		state.units[uid] = u
		state.orders[uid] = {"steps":[{"p":Vector2(row[4],row[3]),"face":null,"back":false}],"fire":{"mode":"none"}}

