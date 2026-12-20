#!/bin/sh
# Starts a BlockMove dedicated server from this folder. Edit GODOT below if
# your copy of Godot 4 lives somewhere else.
GODOT="${GODOT:-godot}"
if ! command -v "$GODOT" >/dev/null 2>&1; then
	echo "Godot was not found. Set GODOT=/path/to/godot and try again."
	exit 1
fi
exec "$GODOT" --headless --path "$(dirname "$0")" -- --server "$@"
