extends RefCounted

# Both inputs must already be filtered for the same recipient. Common
# single-field unit edits use patches. New or reshaped records travel whole.
const TABLES := ["units", "orders"]

static func changes(previous: Dictionary, current: Dictionary) -> Dictionary:
	var fields := {}
	var tables := {}
	var updates := {}
	for key in current:
		if key in TABLES:
			var before: Dictionary = previous[key]
			var after: Dictionary = current[key]
			var changed := {}
			for id in after:
				if before.has(id):
					if before[id] == after[id]:
						continue
					if key == "units" and before[id].size() == after[id].size():
						var diff := {}
						var compatible := true
						for field in after[id]:
							if not before[id].has(field):
								compatible = false
								break
							if before[id][field] != after[id][field]:
								diff[field] = after[id][field]
						if compatible:
							updates[id] = diff
							continue
				changed[id] = after[id]
			for id in before:
				if not after.has(id):
					changed[id] = null
			if not changed.is_empty():
				tables[key] = changed
		elif not previous.has(key) or previous[key] != current[key]:
			fields[key] = current[key]
	var removed := []
	for key in previous:
		if not current.has(key):
			removed.append(key)
	var delta := {"fields": fields, "tables": tables, "removed": removed}
	if not updates.is_empty():
		delta["updates"] = updates
	return delta


# Reuse immutable, unchanged records. Copy the affected tables before editing.
static func patched(previous: Dictionary, delta: Dictionary) -> Dictionary:
	var next := previous.duplicate(false)
	next.merge(delta["fields"], true)
	for key in delta["removed"]:
		next.erase(key)
	for key in delta["tables"]:
		var table: Dictionary = previous[key].duplicate(false)
		var changeset: Dictionary = delta["tables"][key]
		for id in changeset:
			if changeset[id] == null:
				table.erase(id)
			else:
				table[id] = changeset[id]
		next[key] = table
	if delta.has("updates"):
		if not delta["tables"].has("units"):
			next["units"] = previous["units"].duplicate(false)
		for id in delta["updates"]:
			var unit: Dictionary = previous["units"][id].duplicate(false)
			unit.merge(delta["updates"][id], true)
			next["units"][id] = unit
	return next


# Lossless framing leaves all contact times, positions and shot events intact.
static func encode(raw: PackedByteArray) -> PackedByteArray:
	if raw.size() > 512:
		var compressed := raw.compress(FileAccess.COMPRESSION_ZSTD)
		if not compressed.is_empty() and compressed.size() + 4 < raw.size():
			var header := PackedByteArray([0, 0, 0, 0])
			header.encode_u32(0, raw.size())
			header.append_array(compressed)
			return header
	var packet := PackedByteArray([0, 0, 0, 0])
	packet.append_array(raw)
	return packet


static func decode(packet: PackedByteArray) -> Dictionary:
	if packet.size() < 5:
		return {}
	var size := packet.decode_u32(0)
	if size > 64 * 1024 * 1024:
		return {}
	var data := packet.slice(4)
	if size > 0:
		data = data.decompress(size, FileAccess.COMPRESSION_ZSTD)
		if data.size() != size:
			return {}
	var result: Variant = bytes_to_var(data)
	return result if result is Dictionary else {}


static func map_key(data: PackedByteArray) -> String:
	if data.is_empty():
		return ""
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(data)
	return context.finish().hex_encode()
