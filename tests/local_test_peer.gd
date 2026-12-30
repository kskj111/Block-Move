extends MultiplayerPeerExtension
var uid := 1
var dest := 1
var status := CONNECTION_CONNECTING
var inbox := []
var connected := {}
# One independent sequence per role. Old marker files never reopen a peer.
var role_ids := [2,3,4]
var sent := {}
var received := {}
var channel := 0
var mode := TRANSFER_MODE_RELIABLE
var folder := OS.get_environment("BM_TEST_BUS")+"/"

func set_bind_ip(_value): pass
func create_server(_port,_max) -> int:
	status = CONNECTION_CONNECTED
	return OK
func create_client(_addr,_port) -> int:
	uid = {"gm":2,"red":3,"blue":4}[preload("res://scripts/defs.gd").parse_args().side]
	# A reconnect gets a fresh peer ID and packet sequence, as with ENet.
	while FileAccess.file_exists(folder+str(uid)):
		uid += 3
	FileAccess.open(folder+str(uid),FileAccess.WRITE).close()
	return OK
func _get_unique_id(): return uid
func _get_connection_status(): return status
func _is_server(): return uid==1
func _is_server_relay_supported(): return false
func _set_transfer_mode(value): mode=value
func _get_transfer_mode(): return mode
func _set_transfer_channel(value): channel=value
func _get_transfer_channel(): return channel
func _set_target_peer(value): dest=value
func _get_max_packet_size(): return 16777216
func _get_available_packet_count(): return inbox.size()
func _get_packet_channel(): return 0
func _get_packet_mode(): return TRANSFER_MODE_RELIABLE
func _get_packet_peer(): return inbox[0][0]
func _get_packet_script(): return inbox.pop_front()[1]
func _put_packet_script(data):
	for id in connected:
		if dest!=id and dest!=0: continue
		var n: int = sent.get(id,0)
		var path := folder+"%d-%d-%d"%[uid,id,n]
		var f := FileAccess.open(path+".tmp",FileAccess.WRITE)
		f.store_buffer(data)
		f.close()
		if DirAccess.rename_absolute(path+".tmp",path)!=OK: return FAILED
		sent[id]=n+1
	return OK
func _poll():
	for id in (role_ids if uid==1 else [1]):
		if FileAccess.file_exists(folder+"closed"+str(id)):
			if uid==1: role_ids[(id-2)%3] += 3
			if connected.erase(id): peer_disconnected.emit(id)
			continue
		if not connected.has(id):
			var path := folder+str(id) if uid==1 else folder+"ready"+str(uid)
			if not FileAccess.file_exists(path): continue
			connected[id]=true
			if uid==1: FileAccess.open(folder+"ready"+str(id),FileAccess.WRITE).close()
			status=CONNECTION_CONNECTED
			peer_connected.emit(id)
		for i in 100:
			var n: int=received.get(id,0)
			var path := folder+"%d-%d-%d"%[id,uid,n]
			if not FileAccess.file_exists(path): break
			inbox.append([id,FileAccess.get_file_as_bytes(path)])
			DirAccess.remove_absolute(path)
			received[id]=n+1
func _close():
	if status!=CONNECTION_DISCONNECTED:
		FileAccess.open(folder+"closed"+str(uid),FileAccess.WRITE).close()
	status=CONNECTION_DISCONNECTED
func _disconnect_peer(_id,_force): pass
func _is_refusing_new_connections(): return false
func _set_refuse_new_connections(_v): pass
