# Daily Driver

Low-poly driving sim of real towns' street networks (Bend, Oregon first), for ordinary
everyday driving in a familiar place. Named Bend Drive until 2026-11-23 (old package
`com.facetbuild.benddrive`; `quest.sh install` removes it from the headset). Physical wheel, pedals and H-shifter
are the primary input. Runs standalone on a Meta Quest 3 (Android + OpenXR) and flat-screen on
macOS from one Godot 4 project. Enforces real traffic rules so it can serve as a practice tool
for new drivers learning Bend's roundabouts, and possibly driver education. Full spec: `docs/spec.md`.

## Hard constraints
- No Google Maps data, ever. Map data is OpenStreetMap (ODbL) + USGS 3DEP (public domain).
- No PC VR streaming. The Quest build is self-contained. A flat-screen Windows build is
  wanted (2026-11-16; not started, see `docs/setup-quest.md` section 7).
- The game never touches the network at runtime, except the LAN input relay.
- Never hard-code device names or axis indices. All bindings come from the calibrated input
  profile at `user://input_profile.json`.
- Every tunable number lives in a resource (`game/resources/*.tres`) or config
  (`pipeline/config.yaml`, `relay/config.toml`), never inline.
- Generated files are gitignored. `uv run pipeline build` must recreate them from scratch.
- The pipeline must preserve OSM traffic-control data (maxspeed, oneway, lanes, turn:lanes,
  junction=roundabout, stop/give_way/traffic_signals/crossing nodes, turn restrictions) into
  `tiles.json`. Rules enforcement depends on it; dropping it means re-tiling later.
- Rules thresholds (stop tolerance, speed grace, yield speed) are config, logged per infraction.

## Layout
- `pipeline/` Python 3.12 (uv). OSM + DEM → tiled `.glb` + `tiles.json` into
  `game/world/tiles/<city>/`. Shared tunables in `config.yaml`; per-city CRS, origin, bbox,
  state speed defaults, spawn street, `units` (imperial, uk = yards and mph, metric) and
  `drive_side` (right or left) in `cities/<id>.yaml` (bend, shreveport, manhattan,
  milton_keynes). Overpass queries that time out on a dense bbox are split into
  quadrants and merged by id (`fetch_osm.fetch_elements`).
  Each tile glb (2026-11-18 streaming rework) has a few merged layers, colours per vertex
  (COLOR_0, one shared vertex-colour material in the game): `terrain` (a flat quad in
  `--flat` builds; carries its height grid as glTF extras, imported as node metadata),
  `roads`, `markings`, `curbs` (+aprons), `buildings` (walls+roofs), `trunks`, `canopy`
  (`tiles.near_groups`). `tiles.collision_layers` get a `-col` node suffix so Godot bakes
  their trimesh at import (none built on the headset). Each tile also has
  `<name>_far.glb`: one mesh (`tiles.far_layers`, coarse terrain), no collision.
  TileWorld (`scripts/world/tile_world.gd`): full tiles within `load_radius_tiles` (1) of
  the car and of the point `lookahead_s` ahead, far tiles out to `far_radius_tiles` (3);
  loads on a thread, instantiates on a WorkerThreadPool task (which also builds the
  terrain HeightMapShape3D from the extras and shares layer materials), adds one layer per
  frame (`_attach_queue`, terrain first), keeps `cache_tiles` dropped scenes and frees
  evicted ones on a worker. Builds without far tiles fall back to a full ring of 2 and
  runtime trimeshes. Godot's auto LODs are off (`[importer_defaults]` in project.godot).
  Adding a terrain body still costs the headset 11-13 ms (heightfield or trimesh alike).
  Measure streaming: `Godot --path game -s tools/stream_bench.gd -- --city manhattan
  --street "1st Avenue" --mph 100` (window needed; per-system ms via `FrameCost`). The
  headless renderer gets synchronous loads (not thread safe). `ground_ready(pos)` tells
  the drive scene when to drop the car. Scenery (`scenery.py`): buildings, trees, curbs
  as layers `buildings`, `trunks`, `canopy`, `curbs`; second Overpass query cached under
  `data/raw/overpass_scenery_*.json`. Tunables under `buildings:`, `trees:`, `curbs:`.
  Bridges: a deck's end heights are the highest ground within `abutment_margin_m` beyond
  each end (bare-earth DEMs blur abutments and fill the void under decks at ground level);
  approaches are pinned to them; roads crossing under a deck are dug to
  `underpass_clearance_m` at `underpass_grade`, propagated through shared nodes.
  Junctions: every way meeting at a node takes one height there (mean of the smoothed
  profiles; the lowest where a dig reaches it; the deck end at an abutment), eased in
  over `roads.junction_blend_m` (`shift_to_pins`). Before that the dig pass notched each
  mismatch at 7 %: a bump at every junction on a hill (Pilot Butte had 569 kinks).
  The height smoother works by distance (`smooth_window` × `densify_m`): densified lines
  keep their OSM nodes, and a window counted in samples stepped between close nodes.
  Edges lifted over the ground beside a road are smoothed along it (`smooth_raise`).
  Measure a road's ride headless: `Godot --headless --path game -s tools/ride_bench.gd
  -- --city bend --street "Pilot Butte Road" --mph 25`.
  `uv run pipeline --city <id> clearance` lists headroom at every crossing. Graph edges
  get extra nodes (ids from 10^12 up) where the profile leaves the node line by more than
  `roads.graph_height_tol_m`; traffic and spawns ride on graph lines, not the mesh.
  Terrain: `terrain.py` Heightfield is the single source of heights (DEM resampled to the
  tile-aligned 10 m grid, triangle interpolation identical to the mesh); roads sample it,
  then `carve` grades the grid under them. Keep roads and terrain on that one grid or
  they drift apart on slopes. DEM files cache in `data/raw/dem/`, the cropped mosaic in
  `data/build/<city>/dem_mosaic_<hash>.tif` keyed by dataset list and `mosaic_res_m`
  (delete it to re-crop after a bbox change). Bend: USGS OPR lidar (0.5 m, 434 tiles,
  2.4 GB, EPSG 6339 compound CRS stripped to horizontal) mosaicked at 2.5 m, mesh 5 m.
  1 m DEM and 1/9 arc-second products have no GeoTIFF coverage for Bend. Other cities
  default to 1/3 arc-second at 10 m. `--spacing` overrides the mesh for a Quest build.
  Outside the US: `sources.dem_wcs` (per city) fetches an OGC WCS 2.0.1 coverage in
  chunks with pauses and 429 backoff (`fetch_dem.fetch_wcs_and_mosaic`). Milton Keynes
  uses the Environment Agency 1 m lidar DTM (England, OGL v3) at half scale, 4 km chunks;
  the server throttles bursts. `dem_attribution` goes into tiles.json.
  `uv run pipeline --city <id> build [--flat]`.
- `relay/` Python 3.12 (uv) + PySDL2. Reads wheel/pedals/shifter HID on the Mac, streams raw
  state over UDP at ≥250 Hz to the Quest. Dumb by design: no calibration here.
- `game/` Godot 4.7.2 project (`/Applications/Godot.app/Contents/MacOS/Godot`). Scenes:
  main (boot) → menu → drive_city / drive_flat / calibration / input_debug; xr_smoke on the
  Quest. (`scripts/{input,vehicle,world,xr,rules}/`). `Session` (static class, not an
  autoload: `-s` tests get no autoloads) holds the chosen vehicle and city. Vehicles are
  CarSpec resources in `resources/vehicles/` (sedan, suv, transit_van, semi_tractor,
  dump_truck); one car scene is shaped from the spec at load. First person is the default
  view. Mobile renderer. Physics at 90 Hz. Two export targets:
  Quest (Android, OpenXR, Meta vendor plugin) and macOS (flat-screen, reads wheel directly);
  a Windows flat-screen target is planned.
- `docs/` spec, protocol, setup notes.

## Conventions
- Units: meters, seconds, kilograms. Degrees in config, radians in code.
- GDScript: static types everywhere, `class_name` for reusable scripts.
- Python: `ruff` for lint+format, `pytest` for unit tests. Run `uv run pytest` in each package.
- Godot checks without the editor: `Godot --headless --path game --import`, then
  `Godot --headless --path game --quit-after 60 -- --debug-input`. Relay decoder e2e:
  `uv run relay --fake` in `relay/`, then `Godot --headless --path game -s tests/relay_smoke.gd`.
- `xr/openxr/enabled.macos=false` keeps the Mac build flat and quiet; the Quest build has XR on.
  Quest performance settings live in `project.godot` (4x MSAA, foveation off: any level, fixed
  or dynamic, turned Manhattan into one flat blurred colour per eye a second after it loaded,
  found 2026-11-18; off cost no measurable fps; tile glbs import without generated LODs,
  `[importer_defaults]`) and
  `xr.tres` (`shadows=false` turns the sun's shadows off when the rig attaches;
  `target_refresh_rate` 72: at 80 the app averaged 74 fps, a steady judder). Asking the
  Quest 3 for 90 Hz blanks the view (each eye one flat colour from the first frames, Godot
  4.7.2 Mobile renderer); 72 and 80 render. The rig prints `xr: stall N ms` for any frame
  of `stall_ms` or more; a frozen then blank view in the headset is a stall, not a
  refresh-rate problem.
- The relay can read the real wheel from Claude's sandbox (`relay --list`, `--monitor`,
  `--probe-hid` all work); only moving the controls needs the maintainer, so `relay --capture` is theirs.
  If SDL lists no joysticks, run `relay --probe-hid`: it asks IOKit directly and names the cause.
  Known cause, fixed 2026-11-01: SDL's MFI backend (Apple GameController framework) returns an
  empty list on macOS 27 and shadows IOKit, so `joysticks.init()` sets SDL_JOYSTICK_MFI=0.
  IOHIDManagerOpen with no matching filter fails with kIOReturnNotPermitted (keyboards need
  Input Monitoring); joystick-only matching, which SDL uses, opens fine.
- Drivetrain AUTOMATIC: shifter means only R or D (neutral = drive); with no shifter the
  pause menu's gear entry sets `DriverInput.gear_override` (-1 reverse); launch gear is
  `CarSpec.auto_start_gear`; zero torque while `_shift_timer` runs (engine braking through
  a 51:1 first gear otherwise shoves a truck backward); engine rpm capped at wheel rpm +
  `converter_stall_rpm`. H_PATTERN modes keep the clutch model and are Phase 5.
- VehicleBody3D applies positive engine_force along the body's +Z. Our car's nose is -Z, so
  CarController negates engine force and wheel rpm. Don't "fix" the sign back.
- VehicleWheel3D caches its attachment point on ENTER_TREE: after moving a wheel, re-enter it
  (remove_child/add_child). Suspension force is multiplied by chassis mass, so stiffness is
  per kg and sag is g/(4k); the wheel ray scales by (rest+r)/(rest+2r), so rest height comes
  from `CarSpec.hub_height_m()`, not rest+radius. Spawn with `reset_to`, never with wheels
  already compressed (a 16 t truck launches).
- Traffic (Phase 7): `scripts/traffic/traffic_manager.gd` drives `TrafficCar`
  (AnimatableBody3D, collision layer 2) kinematically along graph node paths with lane
  offsets; it reuses `TrafficSignals`, the stop/yield applicability rule from
  `RulesEngine._class_rank`, and `TileWorld._edge_cells` for spawning. Presets and all
  driving numbers in `resources/traffic.tres`; a density preset may set its own
  `spawn_radius_m` (heavy and rush hour pack their cars close, city-centre density). Nothing here is a language model; the game
  stays offline. Positions along an edge come from the segment's two node ids
  (`_segment_on_edge`), never `Array.find` on one id: roundabouts are closed loops and
  472 Bend edges repeat a node, and the old lookup had cars queuing behind phantoms.
  Roundabout nodes take no junction claims; claims time out when the holder sits still.
  Giving way (`_must_give_way`, `_approach` index of who is heading for each junction,
  player included): stop/yield approaches wait for uncontrolled cross traffic within
  `give_way_gap_s`, turns across oncoming traffic wait for a gap, equal-priority junctions
  let the player go first. Most OSM stop signs sit on the way before the junction;
  `_link_controls` ties them to it (`_controlled`). Drivers keep `*_over_mph` over the
  limit. `tests/give_way_test.gd -- --city bend`; `tools/brake_bench.gd` for stopping
  distances. Pause menu "Traffic laws" switches the RulesEngine off (`Session.rules_on`).
  Each `TrafficCar.why` names what last capped its speed. Cars think at `think_hz` (15,
  staggered) and move every tick; 90 Hz thinking for 45 cars cost 33 ms a frame on the
  Quest. A car within `player_clear_m` of the player is removed. `on_fps` thins traffic
  on low frame rates (`throttle_below_fps`, `throttle_below_fps_xr` in the headset). `tools/traffic_bench.gd` measures ms per tick.
- Telemetry: `DriveTelemetry` writes `perf`, `jolt` and `hit` (what the car body touched)
  events to the session log;
  `game/tools/drive_report.py <file|dir>` or `quest.sh report` reads them. Check the report
  and logcat `VrApi` lines (GPU vs CPU ms) before guessing at a headset slowdown.
- Traffic lights (`TrafficSignals`) draw every pole, arm, head box and lamp near the car as
  instances of four MultiMeshes (four draw calls; one mesh per piece was 834 draws in
  Manhattan), lamps coloured per instance and updated every `lamp_update_s`, signals
  bucketed by 250 m cell and built `builds_per_frame` at a time, collision only on poles
  within `solid_radius_m` (`resources/signals.tres`).
- Road signs: `scripts/world/speed_signs.gd` (`SpeedSigns`) plans one limit sign per
  travel direction where an edge's limit differs from every other edge at its entry node,
  plus one every `spacing_m`, and a stop or yield sign on every approach a graph control
  applies to (`_plan_stops`, same applicability rule as RulesEngine); nodes exist only
  within `spawn_radius_m` of the car. Numbers in `resources/signs.tres` (`SignConfig`).
- tiles.json numbers are floats in Godot: never `Array.find(int)` on a node list, compare
  `int(nodes[i]) == id` (SpeedSigns, TrafficManager._segment_on_edge).
- Relay hot-plug: `joysticks.rescan` once a second re-opens devices when SDL's count
  changes; no restart needed when the shifter is plugged in late.
- Rules (Phase 6): `scripts/rules/rules_engine.gd` ticks at 10 Hz on `TileWorld.nearest_edge`,
  thresholds in `resources/rules.tres` (`RulesConfig`), events as flat JSON lines in
  `user://sessions/<stamp>_<city>.jsonl` via `InfractionLog`. Stop/yield applicability for
  undirected signs on shared nodes: the sign belongs to the lowest-class street at the node.
  A control only arms once the car has been on its road `stop_arm_after_s` and heads along
  it (`stop_align_deg`): `nearest_edge` flickers onto side streets at junctions.
  `tests/rules_test.gd -- --city bend` is the acceptance check.
- Lessons (Phase 6): `LessonSpec` resources in `resources/lessons/*.tres` (start point,
  destination, intro and coaching text with {side}/{far_side} tokens, deductions, pass
  mark, mode lesson|assessment); `scripts/rules/lesson.gd` places the car with
  `TileWorld.nearest_edge_toward`, routes through the Navigator, counts roundabouts on the
  route, deducts per `RulesEngine.infraction`, and writes `lesson_result` to the session
  log plus `user://sessions/<stamp>_lesson_<id>.json`. `Session.lesson_path` selects one
  (main menu L, pause menu L). `tests/lesson_test.gd -- --city bend` is the acceptance
  check: a scripted clean lap scores 100, a fast unsignalled lap fails.
- VR (Phase 4): `scripts/xr/xr_rig.gd` (`XrRig`). Drive scenes add it and call
  `attach(car, [hud layers], sun)`; it does nothing unless OpenXR is initialized,
  `--xr` is on the command line, or `XrRig.force_preview` is set (tests). XROrigin3D under
  `Car/CockpitEye`, process mode ALWAYS so the head keeps tracking while paused. A headset
  draws no CanvasLayer, so the HUD and PauseMenu are reparented into the rig's
  `DashViewport` and shown on a quad at the eye (CarSpec "Cockpit" group: wheel and dash
  geometry). Recenter = move the origin so the tracked pose lands on the eye, yaw only.
  Tunables in `resources/xr.tres` (`XrConfig`). `tests/xr_test.gd [-- --city bend]`.
  Deploy with `game/tools/quest.sh` (build, install, run, log, awake, asleep): it copies
  the Mac's `user://input_profile.json` to `game/input_profile.json` (gitignored) which
  `InputProfile.load_from` uses when the device has none. A headset build holds one city
  (2026-11-18): `quest.sh [build] <city>` rewrites the Quest preset's exclude filter for
  that build only and remembers the city in `game/export/quest_city`; `quest.sh cities`
  lists them. Switching cities in the headset means a new build and install.  Bench testing with the
  headset on the desk: `quest.sh awake` fakes the proximity sensor; waking it this way can
  re-raise the USB debugging prompt and adb then reports `unauthorized` until it is accepted
  in the headset. `quest.sh run`/`log` save the log under `game/export/quest_logs/`, `quest.sh fps`
  summarises it, and `quest.sh sessions` pulls `user://sessions/*.jsonl` off the headset
  with run-as (debug build). The rig's `fps_sampled` signal also writes `xr_fps` events
  into the drive's InfractionLog, with `XrRig.describe()` (car position, upright, speed,
  head-to-eye offset, input source, relay status) as `where`; the same line follows every
  `xr: N fps` print. Bench facts: `adb shell screencap -p /sdcard/x.png` captures both
  eyes (a flat colour per eye means nothing rendered); an install needs ~2 GB free on the
  headset (uninstall first, `INSTALL_FAILED_INSUFFICIENT_STORAGE` otherwise); a system
  dialog blocks launches (`Launch is blocked because: a Reprojected OS dialog is currently
  showing` in logcat; `adb shell input keyevent KEYCODE_ENTER` then `KEYCODE_BACK` cleared
  it); the headset may miss the relay's broadcast beacon, so `manual_peers` in the
  gitignored `relay/config.local.toml` (overlaid on `config.toml`) holds its Wi-Fi address. `relay --fake` drives the car with random input
  for an unattended stress run (the fake shifter cycles gears and the fake reset button
  fires every 13 s, so expect chaos, not driving). A headset that fell asleep wakes with
  its lock screen up (`KEYGUARD_DIALOG` in `dumpsys window`), which blocks launches:
  `adb shell wm dismiss-keyguard`. Force-stop the app before `adb install`: an install
  that killed it mid-run left the headset waiting on the dead copy ("Interstitial
  session (APP_RESUME) took more than 15 s" in logcat, no process ever started) until
  `am force-stop` and `am start`. Screenshot before answering any headset dialog over
  adb (one was the shutdown confirmation). `quest.sh mirror` (scrcpy), `quest.sh record` (same, saved, picture only: scrcpy audio capture fails on the Quest 3, "Cannot create AudioRecord" and "Could not capture audio playback", 2026-11-30;
  the headset's own recorder keeps sound) to `game/export/videos/`, and `quest.sh
  shot` show the view on the Mac. Debug builds take F1..F12 over adb (`input keyevent KEYCODE_F5`): F3 glides the car
  (frozen) along its street at 100 mph, F2 the same with traffic off (streaming bench in
  the headset), F5 next city, F6..F12 hide or show buildings, signals, signs, trees, dash,
  terrain, roads, F1 cycles foveation, F4 prints render stats (`_bench_key` in drive_city.gd). The pause menu can be driven over adb with
  KEYCODE_ESCAPE, DPAD_DOWN and ENTER, which is how the tile-loading bench teleports the
  car around the city.
- Placing the car on a road always goes through `TileWorld.lane_transform(hit, facing)`:
  the kerb lane's centre (`TileWorld.lane_offset`, from each edge's `lane_kerb` in
  tiles.json: the pipeline's `roads.lane_layout`, the same layout it paints lines from;
  bike lanes and parking are never driving lanes; untagged roads have one lane each way),
  `side_sign`; one-way roads force their way. Traffic uses the same lane rule, takes the inner lane before a turn across
  traffic (`far_lane_turn_deg`), puts each corner where the two lane lines cross, and
  measures stop lines to the node, not the corner point. Never `Transform3D` on `hit["point"]` directly: that is the centreline, and
  a playtest was dropped facing oncoming traffic. `nearest_road_transform` keeps the car's
  facing, `turned_around_transform` flips it (pause menu "Turn around").
- Rules praise: `RulesEngine._praise` mirrors `_emit` for things done right (full stop,
  yield, waited for green, calm roundabout entry, signalled exit and turns, clean
  streak), `type: "praise"` in the log, `notice(text, spoken, good=true)`, throttled by
  `praise_min_interval_s`. Lessons ignore them. Keep the cadence close to the
  infractions'; the maintainer asked for that balance.
- Free drive start card (`drive_city._show_welcome`): town name, no goal or score, lesson
  count; on the HUD's report panel (`lesson_report`, shared with lesson reports), cleared at
  `welcome_clear_mph` or `welcome_s`. Every drive should say what (if anything) it asks of
  the driver; the maintainer asked for that 2026-11-23.
- New driver (test customers, 2026-11-27): `drive_city._new_driver` reloads the scene
  fresh (own InfractionLog, rules on, `TrafficManager.reset_to_defaults`, default street,
  same vehicle). Triggers: pause menu, or `XrRig.new_driver` after the headset was off
  `XrConfig.new_driver_off_s` (OpenXR `user_presence_changed`; app pause/resume and a frame
  gap as fallbacks). `quest.sh awake` fakes the worn sensor and defeats it; `quest.sh demo`
  turns that off, starts the relay and the app, mirrors, and clears the lock screen every
  2 s: the Quest sleeps ~15 s after it comes off and wakes to KEYGUARD_DIALOG, which hid the
  game at the first hand-over test (2026-11-27). Presence events do reach the game on
  device (`xr: headset off` / `worn`, with sub-second flickers while it is put on); both the
  menu "New driver" and the automatic one (off 669 s, asleep, woke into the game) were
  verified on device 2026-11-27. The lock screen came up 3 s after removal.
  `tests/new_driver_test.gd`.
- Pause menu (`PauseMenu`): a list the drive scene builds in `_menu_entries`; wheel
  buttons drive it while paused (indicators move, horn chooses, menu or view button
  closes; the car's DriverInput runs with PROCESS_MODE_ALWAYS). Keyboard keeps arrows,
  Enter and the letter shortcuts. `tests/menu_test.gd -- --city bend` checks it.
  Holding the menu or view button `restart_hold_s` (3) restarts the drive in the nearest
  lane, seen or not (the way out of a blank headset view); "Restart this drive" does the
  same from the list. In the headset the dash swaps to a no-depth material while paused
  so the menu shows through whatever covers the eye. The press that closes the menu is
  blocked from reopening it until released (`can_open`; `tests/pause_test.gd`).
- Vehicle resistance: `CarController` sets linear damping to 0 and applies air drag
  (`CarSpec.drag_area_m2`, `air_density_kgm3`) and rolling resistance itself. Godot's
  default 0.1 damping capped every vehicle near 70 mph and stopped a coasting car from
  60 in 10 s. Now: sedan about 150 mph top, coasting from 60 is 39 mph after 10 s.
- Suspension dampers are per kg like the stiffness; critical is sqrt(stiffness). Keep
  compression near 0.3 of that and rebound near 0.5 or the body bounces on every ridge
  (the old 0.9 / 1.6 on a 45 spring was 0.13 / 0.24).
- Spoken prompts: `VoiceGuide` wraps `DisplayServer.tts_*` (project setting
  `audio/general/text_to_speech=true`); headless runs have no TTS and warn, that's fine.
- Cross streets ahead: `CrossStreets` (`scripts/world/cross_streets.gd`) walks the graph
  from `nearest_edge`'s `index`/`segment` along the car's heading and lists the next
  named streets with side (left, right, both, becomes, roundabout, traffic light);
  `CrossStreets.text` makes the HUD lines. `tests/cross_streets_test.gd -- --city bend`.
  HUD layout checks: `Godot --path game -s tools/dash_shot.gd -- --city bend --out <dir>`
  (needs a window) saves the dash panel as a PNG; look at it rather than guessing.
  Stop lines, yield triangles and crosswalks: `pipeline/src/pipeline/paint.py`.
  Road paint and roundabouts: `tools/road_shot.gd -- --city bend --street "<name>"` (or
  `--at x,z --toward x,z`) saves a driver's-eye and a top-down PNG. Paint rules are in
  `pipeline/config.yaml` `roads.markings` (unmarked and no-edge classes), islands under
  `roundabouts:`. Traffic speed against limits: `tools/speed_probe.gd`.
- Navigation: `RoadGraph` (A* over tiles.json nodes, oneway-directed) and `Navigator`
  (destination, route mesh on the minimap layer, instructions) live in `scripts/world/`.
  Lessons (Phase 6) should drive the Navigator rather than reimplement routing.
- Headless tests: `tests/relay_smoke.gd`, `tests/input_profile_test.gd` (both need
  `relay --fake` running), `tests/drive_test.gd` and `tests/vehicles_test.gd` (standalone),
  `tests/city_test.gd -- --city <id> --vehicle <spec> [--street <name>]` and
  `tests/nav_test.gd -- --city <id> --to <street>` (need that city's tiles). Run with
  `Godot --headless --path game -s tests/<name>.gd`. The sandbox has no `timeout`; run Godot
  in the background with a sleep-then-kill if a test might hang.
- Releases: `game/tools/release.sh <version> <city> ...` (version into export_presets.cfg;
  per-export exclude filters, put back after). Quest release key and its password file
  live in `~/Library/Application Support/Godot/keystores/dailydriver-release.*`, never in
  the repo; passed to Godot by env (`GODOT_ANDROID_KEYSTORE_RELEASE_*`). Lose it and
  updates cannot install over earlier releases. Release apks cannot install over a
  `quest.sh` debug install (different key): uninstall first. Mac app is ad-hoc signed;
  notarizing needs an Apple Developer account.
- Android toolchain: SDK at /opt/homebrew/share/android-commandlinetools, JDK at
  /opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home (set in editor settings),
  Gradle template in game/android/build (keep game/android/.gdignore), vendors plugin 5.1.0
  in game/addons. Export: `Godot --headless --path game --export-debug Quest export/x.apk`.
- Coordinate system: WGS84 → UTM 10N (EPSG:32610). Godot: UTM east → +X, UTM north → −Z,
  elevation → +Y. Origin and base elevation in `pipeline/config.yaml`.
- The maintainer makes every commit and push (since 2026-11-14). Claude never runs `git add`,
  `git commit` or `git push`; it names commit points and offers paste-ready add, commit and
  push lines, one per working step. Remote: github.com/markpernotto/daily_driver (SSH; private
  as of 2026-11-23, being prepared for public release). Each phase ends with a note in `CHANGELOG.md`.

## Relay protocol (summary; full detail in `docs/relay-protocol.md`)
- UDP, little-endian. Relay beacons on broadcast port 47800 at 1 Hz; the Quest replies HELLO;
  the relay then unicasts STATE packets at 250 Hz. Manual peer IP in `relay/config.toml`.
- STATE carries seq, monotonic timestamp (µs), and per-device blocks of raw float axes
  and a button bitfield. The game drops out-of-order seq and brakes to a stop after 250 ms
  without a packet.

## Decisions already made (don't relitigate without asking the maintainer)
- First person is the default view; vehicle classes (sedan, SUV, transit van, semi tractor,
  dump truck) are CarSpec data, each with its own eye height, mass, gearing and handling.
- Cities are data: one `pipeline/cities/<id>.yaml` each. Bend, Shreveport, Manhattan and
  Milton Keynes exist; the game and rules code never name a city. Driving side comes from
  `TileWorld.side_sign()` (traffic lane offsets, signal masts, roundabout exit signal, the
  `wrong_side` rule); never assume right-hand traffic in code.
- AI traffic is Phase 7, driven on the road graph with the same rules module as the player.
- Rules enforcement is a goal; the sim is a teaching tool first (roundabouts, driver ed).
- The relay stays dumb and forwards all raw inputs; the game binds only the ~4 axes, ~12 buttons
  and 1 hat it needs (table in `docs/spec.md`, "Input inventory"). Only the device that
  steers must be live for the wheel to count as connected; an unplugged shifter reads as
  released (DriverInput). A restarted relay's packet count is accepted while the client
  is not connected (RelayClient).
- Force feedback is nice-to-have: the T248's own firmware centering spring is enough for v1.
- Future co-pilot runs on the Mac, not the Quest, fed by the rules event stream. Keep events
  structured JSON so that stays possible.
- This is a Facet Build, LLC project, MIT licensed (`LICENSE`). The repo will be public: no
  personal details, home network addresses or machine paths in tracked files (machine-local
  settings go in gitignored files such as `relay/config.local.toml`). CLAUDE.md is a living
  knowledge base; keep it current.
- This repo is the public driving platform. Games built on it that are not open (the
  long-distance highway run) live in their own private repos and consume this one; keep
  their game-specific content (objectives, scoring, police tuning) out of here. Generic
  pieces they need (highway regions, fuel, tolls in the map data) belong here.

## Hardware (confirmed in Phase 0 notes)
- Thrustmaster T248 (Xbox/PC): macOS HID "Thrustmaster Advance Racer" 044f:b696. Godot sees
  11 axes, SDL (IOKit backend) 8 axes, 26 buttons, 1 hat; no standard mapping. Pedals wired to
  the base. At rest SDL reads steering ~0 and the pedal axes at +1.0 (released = +1).
- Thrustmaster TH8A: macOS HID "T500 RS Gear Shift" 044f:b660, 2 axes, 10 buttons. Seven
  forward gears plus reverse: captured 2026-11-01 as buttons 0..6 = gears 1..7, button 7 =
  reverse. The profile has gear_1..gear_7 and gear_r; a vehicle with fewer ratios treats higher
  positions as top gear.
- Quest direct USB-C is partial (steering, D-pad, brake only). The Mac relay is primary.
- Godot caps joypad axes at JOY_AXIS_MAX = 10; the T248 exposes 11. The relay sends all axes.

## Phases
0 hardware smoke test → 1 flat plane drive → 2 flat Bend roads → 3 elevation → 4 VR →
5 manual transmission → 6 rules enforcement + lessons → 7 polish. Each phase has acceptance criteria in `docs/spec.md`.
Do not start a phase before the previous one's demo passes.
