#!/bin/sh
# One command to drive on the Mac: starts the wheel relay, launches the game,
# and stops the relay when the game window closes.
# Set NO_RELAY=1 to launch the game alone (keyboard fallback, or a relay you
# already have running in another terminal).
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
ROOT="$(cd "$(dirname "$0")" && pwd)"
RELAY_PID=""

stop_relay() {
	[ -n "$RELAY_PID" ] || return 0
	# `uv run` does not forward signals, so stop its python child too.
	kids="$(pgrep -P "$RELAY_PID" 2>/dev/null)"
	kill -TERM $kids "$RELAY_PID" 2>/dev/null
	sleep 0.5
	kill -KILL $kids "$RELAY_PID" 2>/dev/null
	echo "play: relay stopped"
}

if [ -z "$NO_RELAY" ]; then
	if lsof -nP -iUDP:47801 >/dev/null 2>&1; then
		echo "play: a relay is already running, using it"
	else
		echo "play: starting relay"
		(cd "$ROOT/relay" && exec uv run relay) &
		RELAY_PID=$!
		trap stop_relay EXIT INT TERM
		sleep 2
	fi
fi

"$GODOT" --path "$ROOT/game" "$@"
