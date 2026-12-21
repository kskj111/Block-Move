extends RefCounted


# Validate only the envelope. The loaders handle versions and state upgrades.
static func has_valid_header(d: Variant) -> bool:
	return d is Dictionary and d.get("magic") == "BlockMove" and d.get("state") is Dictionary
