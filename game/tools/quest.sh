#!/bin/zsh
# One command for the Quest 3. From anywhere:
#   game/tools/quest.sh [city]          build the apk with one city, install it, start it, show its log
#   game/tools/quest.sh build [city]    export the apk only (copies the Mac's wheel profile in first)
#   game/tools/quest.sh cities          list the cities that can go in the headset
# A headset build holds one city (the install stays small); [city] is its id, e.g. manhattan.
# Without one, the city of the last build is used (Bend the first time).
#   game/tools/quest.sh install    install the last apk and start it
#   game/tools/quest.sh run        start the installed app and show its log
#   game/tools/quest.sh log        show the app's log (Ctrl-C to stop); saved under game/export/quest_logs/
#   game/tools/quest.sh fps [file] summarise the frame rate in a saved log (default: the newest)
#   game/tools/quest.sh sessions   copy the headset's drive records (sessions/*.jsonl) to game/export/quest_sessions/
#   game/tools/quest.sh report     pull the records and print the newest drive's report (frame rate, traffic, bumps, rules)
#   game/tools/quest.sh mirror     show the headset's view live on the Mac (left eye; needs scrcpy: brew install scrcpy)
#   game/tools/quest.sh record     the same, saved with the game's sound to game/export/videos/<time>.mp4
#   game/tools/quest.sh demo       for people trying it: wheel relay on, headset's worn sensor on,
#                                  the game started and mirrored on the Mac; closing the window stops it all
#   game/tools/quest.sh shot       save a screenshot of the headset's view to game/export/quest_logs/ and open it
#   game/tools/quest.sh awake      make the headset act as if worn (bench tests with it on the desk)
#   game/tools/quest.sh asleep     undo that
# The headset must be in Developer Mode and plugged in (or `adb connect <ip>:5555`).
set -e
HERE=${0:A:h}
GAME=${HERE:h}
GODOT=${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}
ADB=${ADB:-/opt/homebrew/share/android-commandlinetools/platform-tools/adb}
PKG=com.facetbuild.dailydriver
OLD_PKG=com.facetbuild.benddrive
ACTIVITY=$PKG/com.godot.game.GodotAppLauncher
APK=$GAME/export/dailydriver-quest.apk
LOGDIR=$GAME/export/quest_logs
SESSDIR=$GAME/export/quest_sessions
CITY_FILE=$GAME/export/quest_city
TILES=$GAME/world/tiles
PRESETS=$GAME/export_presets.cfg
PROFILE="$HOME/Library/Application Support/Godot/app_userdata/Daily Driver/input_profile.json"

need_device() {
  if ! $ADB get-state >/dev/null 2>&1; then
    echo "No headset on adb. Plug it in, put it on once to accept USB debugging, then retry." >&2
    $ADB devices -l >&2
    exit 1
  fi
}

cities() {
  for d in "$TILES"/*/; do [[ -f $d/tiles.json ]] && echo "  ${${d%/}:t}"; done
}

# The city for this build: the argument, else the last one built, else bend.
pick_city() {
  local c=${1:-$(cat "$CITY_FILE" 2>/dev/null)}
  c=${c:-bend}
  if [[ ! -f $TILES/$c/tiles.json ]]; then
    echo "No city '$c' built on this Mac. These can go in the headset:" >&2; cities >&2; exit 1
  fi
  echo $c
}

build() {
  local city id others=()
  city=$(pick_city "$1") || exit 1
  # Every other city's tiles stay out of the apk. The preset file is put back afterwards.
  for d in "$TILES"/*/; do
    id=${${d%/}:t}
    [[ $id != $city ]] && others+=("world/tiles/$id/*")
  done
  cp "$PRESETS" "$PRESETS.bak"
  trap 'mv -f "$PRESETS.bak" "$PRESETS"' EXIT
  local filter=${(j:, :)others}
  awk -v f="$filter" '!done && /^exclude_filter=/ { print "exclude_filter=\"" f "\""; done=1; next } { print }' \
    "$PRESETS.bak" > "$PRESETS"
  mkdir -p "$GAME/export"
  echo $city > "$CITY_FILE"
  echo "city in this build: $city"
  if [[ -f $PROFILE ]]; then
    cp "$PROFILE" "$GAME/input_profile.json"
    echo "wheel profile: copied the Mac's calibration into the build"
  else
    echo "wheel profile: none on this Mac yet (calibrate first); the Quest will use its own if it has one"
  fi
  echo "exporting the Quest apk (a few minutes)..."
  "$GODOT" --headless --path "$GAME" --export-debug Quest export/dailydriver-quest.apk 2>&1 | grep -v "^$" | tail -20
  mv -f "$PRESETS.bak" "$PRESETS"; trap - EXIT
  ls -lh "$APK"
}

install() {
  need_device
  echo "installing $(du -h "$APK" | cut -f1) ..."
  # Stopped first: an install that killed the running app left the headset waiting on
  # the dead copy, and the app would not launch again until force-stopped.
  $ADB shell am force-stop $PKG || true
  # The app was called Bend Drive (com.facetbuild.benddrive) until 2026-11-23. Both copies
  # do not fit on the headset, so the old one goes the first time the new one installs.
  if $ADB shell pm list packages | tr -d '\r' | grep -q "package:$OLD_PKG\$"; then
    echo "removing the old Bend Drive app from the headset ..."
    $ADB uninstall $OLD_PKG >/dev/null || true
  fi
  $ADB install -r -g "$APK"
}

run() {
  need_device
  $ADB shell am force-stop $PKG || true
  $ADB logcat -G 16M || true   # the default buffer rolls over in under a minute of system noise
  $ADB logcat -c || true
  $ADB shell am start -n $ACTIVITY
  log
}

log() {
  need_device
  mkdir -p "$LOGDIR"
  local file=$LOGDIR/$(date +%Y-%m-%d_%H-%M-%S).log
  echo "--- log (Ctrl-C to stop), saving to $file ---"
  trap 'echo; fps "$file"; exit 0' INT
  $ADB logcat -s godot:V | tee "$file"
}

# Frame rate summary from the `xr: N fps` lines the rig prints every few seconds.
fps() {
  local file=${1:-$(ls -t "$LOGDIR"/*.log 2>/dev/null | head -1)}
  if [[ -z $file || ! -f $file ]]; then
    echo "no saved log yet (run or log first)"; return
  fi
  echo "frame rate in $file:"
  grep -o 'xr: [0-9.]* fps over [0-9.]* s' "$file" | awk '
    { n++; v=$2; s+=v; if (min=="" || v<min) min=v; if (v>max) max=v; if (v<72) low++; secs+=$5 }
    END { if (n==0) { print "  no fps lines (the rig prints one every 10 s once the drive is up)"; exit }
          printf "  %d samples over %.0f min: average %.1f fps, lowest %.1f, highest %.1f\n", n, secs/60, s/n, min, max
          printf "  %d of %d samples under 72 fps%s\n", low, n, (low==0 ? "  (Phase 4 bar met)" : "") }'
  grep -o 'perf: [0-9.]* fps [0-9.]* ms (process [0-9.]*, physics [0-9.]*, traffic [0-9.]* ms for [0-9]* cars)' "$file" | awk '
    { n++; p+=$6; ph+=$8; tr+=$10; cars+=$13; gsub(/[(),]/,"") }
    END { if (n>0) printf "  main thread per frame: process %.1f ms, physics %.1f ms, traffic %.2f ms for %.0f cars on average (perf lines)\n", p/n, ph/n, tr/n, cars/n }'
  grep -o 'xr: stall [0-9]* ms' "$file" | awk '
    { n++; v=$3; if (v>max) max=v; if (v>=250) long++ }
    END { if (n==0) print "  no stalls (no frame took 50 ms or more)"
          else printf "  %d stalls (frames of 50 ms or more), longest %d ms, %d of them 250 ms or more (a blanked view)\n", n, max, long }'
}

# The headset's own drive records (rules log with fps samples, lesson reports). The debug
# build is debuggable, so run-as can read its private files.
sessions() {
  need_device
  mkdir -p "$SESSDIR"
  local names
  names=$($ADB shell run-as $PKG ls files/sessions 2>/dev/null | tr -d '\r')
  if [[ -z $names ]]; then echo "no drive records on the headset yet"; return; fi
  for f in ${(f)names}; do
    $ADB shell run-as $PKG cat "files/sessions/$f" > "$SESSDIR/$f"
  done
  ls -lh "$SESSDIR" | tail -n +2
  echo "copied to $SESSDIR"
}

mirror() {
  need_device
  if ! command -v scrcpy >/dev/null; then
    echo "scrcpy is not installed. Once: brew install scrcpy   (then run this again)"; exit 1
  fi
  if ! $ADB shell dumpsys power | grep -q 'mWakefulness=Awake'; then
    echo "The headset is asleep: the window opens once it shows a picture. Put it on (or run: quest.sh awake)."
  fi
  echo "Mirroring the headset's left eye. The window opens on top when the first picture arrives"
  echo "and stays on top of other windows. Close it or press Ctrl-C here to stop."
  ADB="$ADB" scrcpy --crop=1832:1920:0:0 --max-size 1200 --window-title "Quest (left eye)" \
    --always-on-top --no-audio --no-control
}

demo() {
  need_device
  if ! command -v scrcpy >/dev/null; then
    echo "scrcpy is not installed. Once: brew install scrcpy   (then run this again)"; exit 1
  fi
  # The worn sensor must be real: taking the headset off is how a new driver starts fresh.
  $ADB shell am broadcast -a com.oculus.vrpowermanager.automation_disable >/dev/null || true
  local relay_pid=""
  if lsof -nP -iUDP:47801 >/dev/null 2>&1; then
    echo "demo: the wheel relay is already running, using it"
  else
    echo "demo: starting the wheel relay"
    (cd "${GAME:h}/relay" && exec uv run relay >/dev/null 2>&1) &
    relay_pid=$!
  fi
  if [[ -z $($ADB shell pidof $PKG | tr -d '\r') ]]; then
    echo "demo: starting the game in the headset"
    $ADB shell am start -n $ACTIVITY >/dev/null
  fi
  echo
  echo "Mirroring the driver's view. Cmd+F makes the window full screen."
  local off_s=$(sed -n 's/^new_driver_off_s = \([0-9.]*\).*/\1/p' "$GAME/resources/xr.tres")
  echo "New driver: hand the headset over (off for ${off_s%.0} s or more clears the infractions),"
  echo "or pick \"New driver\" in the pause menu."
  echo "Close the window or press Ctrl-C here to stop the mirror and the relay."
  # The Quest sleeps about 15 s after it comes off and wakes to its lock screen, which hides
  # the game from the next driver. Clear it while the demo runs (no help if a PIN is set).
  ( while true; do
      if $ADB shell dumpsys window 2>/dev/null | grep -q KEYGUARD_DIALOG; then
        $ADB shell wm dismiss-keyguard >/dev/null 2>&1
      fi
      sleep 2
    done ) &
  local keyguard_pid=$!
  trap 'true' INT  # Ctrl-C ends the mirror; this script carries on to stop the relay
  ADB="$ADB" scrcpy --crop=1832:1920:0:0 --max-size 1600 --window-title "Daily Driver (driver's view)" \
    --no-audio --no-control || true
  trap - INT
  kill $keyguard_pid 2>/dev/null
  if [[ -n $relay_pid ]]; then
    local kids=$(pgrep -P $relay_pid 2>/dev/null)
    kill -TERM ${=kids} $relay_pid 2>/dev/null
    echo "demo: relay stopped"
  fi
}

record() {
  need_device
  if ! command -v scrcpy >/dev/null; then
    echo "scrcpy is not installed. Once: brew install scrcpy   (then run this again)"; exit 1
  fi
  mkdir -p "$GAME/export/videos"
  local file="$GAME/export/videos/$(date +%Y%m%d_%H%M%S).mp4"
  echo "Recording the headset's left eye (picture only: the Quest does not share its sound over USB) to"
  echo "  $file"
  echo "Close the window or press Ctrl-C here to stop; the file is finished when this returns."
  ADB="$ADB" scrcpy --crop=1832:1920:0:0 --max-size 1920 --window-title "Quest (recording)" \
    --no-control --no-audio --record "$file"
  echo "saved $file"
}

shot() {
  need_device
  mkdir -p "$LOGDIR"
  local file=$LOGDIR/screen_$(date +%Y-%m-%d_%H-%M-%S).png
  $ADB shell screencap -p /sdcard/dailydriver_screen.png && $ADB pull /sdcard/dailydriver_screen.png "$file" >/dev/null && $ADB shell rm /sdcard/dailydriver_screen.png
  echo "saved $file"
  open "$file"
}

case "${1:-all}" in
  all) build; install; run ;;
  build) build "$2" ;;
  cities) cities ;;
  install) install; run ;;
  run) run ;;
  log) log ;;
  fps) fps "$2" ;;
  sessions) sessions ;;
  mirror) mirror ;;
  record) record ;;
  demo) demo ;;
  shot) shot ;;
  report) sessions; python3 "$GAME/tools/drive_report.py" "$GAME/export/quest_sessions" ;;
  awake) need_device; $ADB shell am broadcast -a com.oculus.vrpowermanager.prox_close >/dev/null; echo "headset pretending to be worn" ;;
  asleep) need_device; $ADB shell am broadcast -a com.oculus.vrpowermanager.automation_disable >/dev/null; echo "headset back to normal" ;;
  *) if [[ -f $TILES/$1/tiles.json ]]; then build "$1"; install; run
     else sed -n 2,19p "$0"; exit 1; fi ;;
esac
