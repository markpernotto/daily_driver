#!/bin/sh
# Launch the game on the Mac (flat screen). Start the relay first in another
# terminal: cd relay && uv run relay
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
exec "$GODOT" --path "$(dirname "$0")/game" "$@"
