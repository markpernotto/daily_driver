#!/bin/sh
# One command to drive on the Mac: starts the wheel relay, launches the game,
# and stops the relay when the game window closes.
# Set NO_RELAY=1 to launch the game alone (keyboard fallback, or a relay you
# already have running in another terminal).
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
ROOT="$(cd "$(dirname "$0")" && pwd)"

if [ -z "$NO_RELAY" ]; then
	if lsof -nP -iUDP:47801 >/dev/null 2>&1; then
		echo "play: a relay is already running, using it"
	else
		echo "play: starting relay"
		(cd "$ROOT/relay" && exec uv run relay) &
		RELAY_PID=$!
		trap 'kill "$RELAY_PID" 2>/dev/null' EXIT INT TERM
		sleep 2
	fi
fi

"$GODOT" --path "$ROOT/game" "$@"
