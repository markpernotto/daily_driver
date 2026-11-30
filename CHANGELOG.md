# Changelog

## 2026-11-30: 0.1.0, first downloadable builds

- `game/tools/release.sh <version> <city> ...` builds the release files into
  `game/export/release/<version>/`: a universal Mac app (ad-hoc signed, not notarized) with
  the named cities, one release-signed Quest apk per city, CREDITS.txt, SHA256SUMS.txt.
  0.1.0: Bend and Manhattan (Mac 1.0 GB zipped, Quest 797 MB and 374 MB).
- The macOS preset now exports `*.json` (it had no tiles.json, so no cities).
- README "Download and drive".

## 2026-11-23: renamed Daily Driver

- The project is Daily Driver (was Bend Drive): ordinary driving in a town you know, Bend
  first. Android package `com.facetbuild.dailydriver`, so the headset sees a new app;
  `quest.sh install` removes the old `com.facetbuild.benddrive` the first time. On the Mac
  the save folder is `app_userdata/Daily Driver` (calibration and sessions were copied over).
- Free drive opens with a start card on the dash: the town, "no goal, no score, no clock",
  and how many lessons the town has and how to open them. It goes when the car passes
  5 mph or after 25 s. Lesson reports share the card's dark panel, clear of the minimap.
- `quest.sh record` saves the headset's view and sound to `game/export/videos/`.
- New driver (for people trying it): the headset off for `new_driver_off_s` (20 s, xr.tres)
  or "New driver" in the pause menu starts a fresh drive: own record, no infractions, free
  drive, traffic laws on, default traffic, the town's usual street. The worn sensor is
  OpenXR user presence (`xr/openxr/extensions/user_presence`), with app pauses and a long
  frame gap as fallbacks. `quest.sh demo` starts the relay and the game and mirrors the
  driver's view on the Mac. Drive records started in the same second no longer overwrite
  each other. `tests/new_driver_test.gd -- --city bend`.
- The relay no longer exits when the headset drops off Wi-Fi ("No route to host"); it
  reports the failed sends once and carries on until the headset is back.
- Map credit on screen: "© OpenStreetMap" in the minimap's corner, the full credit (with the
  city's elevation source, from tiles.json) on the start card and the main menu. README
  notice: practice tool only, rules data can be wrong, no affiliation, collects nothing.
- On the headset: wheel over the relay, mirror, menu "New driver" and the automatic
  hand-over (11 minutes off, asleep, woke into a fresh drive) all checked 2026-11-27.

## 2026-11-18: one city per headset build, streaming rework

- `quest.sh build <city>` (or `quest.sh <city>`) puts one city in the headset app; the
  Manhattan install is 380 MB (both cities were 754 MB, before that 1.1 GB).
- Map tiles: layers merged with colours per vertex (17 meshes a tile to 7), collision baked
  at import, terrain heights carried in the tile for a height field built off the main
  thread, a one-mesh far version of every tile. The game keeps a full-detail ring around
  the car and where it is heading, far tiles beyond, instancing on a worker thread, one
  layer added per frame, recently left tiles cached.
- Traffic lights: four batched draws for all of them (were six per light head), built a
  few per frame.
- Headset, Manhattan at 100 mph (debug glide): 71 fps, about 6 frames a minute over 50 ms
  (55 to 67 ms), 115 draws, 330 MB. Before: 41 to 59 fps, 18 to 22 stalls a minute up to
  108 ms, 500 to 1180 draws, 500 MB. Standing with 24 traffic cars: 72 fps (was 67 with
  none).
- Known: adding a tile's terrain body costs the headset 11 to 13 ms (any shape type), and
  physics runs 7 ms a frame at rest; the remaining stalls are there.
- Tools: `tools/stream_bench.gd`, `FrameCost` per-system timings, debug glide keys.

## 2026-11-18: Ready to go public

- MIT licence (`LICENSE`, © Facet Build, LLC); README says what it covers and that built
  map tiles stay under OpenStreetMap's licence.
- The relay reads an optional, gitignored `relay/config.local.toml` over `config.toml`;
  the headset's home Wi-Fi address moved there and `manual_peers` is empty in the repo.
- Notes reworded so they name no one; the roadmap says "highway regions" for the
  long-distance mode, which will live in its own private repo on top of this one.

## 2026-11-18: Manhattan grey view in the headset fixed

- Manhattan showed for a second in the headset, then each eye went to one blurred grey.
  Bench-tested on the Quest with new debug keys: any foveation setting caused it, off fixed
  it at the same frame rate (about 69 fps, GPU about 82 %). Foveation is now off.
- Tile meshes import without Godot's generated LODs; the Quest apk went from 1.1 GB to 754 MB.
- Pause menu lists each other city by name ("Drive in Manhattan, New York") instead of
  "City: Bend (next)".
- Debug builds: F1..F12 bench keys over adb (city switch, hide parts of the scene, foveation,
  MSAA, render stats).

## Phase 0: Hardware smoke test (in progress, started 2026-10-31)

- Repo scaffold: pipeline, relay, Godot project, docs.
- Relay protocol defined (`docs/relay-protocol.md`) with a shared Python encoder/decoder and tests.
- Godot input debug scene showing every joypad's name, axes and buttons live, plus relay packets.
- Minimal OpenXR floor-and-cube scene for the Quest, selected by the `android` feature tag.
- Pipeline foundations: config, UTM projection, road width rules, tiling, with unit tests.
- Godot 4.7.2 (brew cask) verified: project imports headlessly, both Phase 0 scenes boot.
- `uv run relay --fake` synthesizes T248/TH8A-shaped devices; `game/tests/relay_smoke.gd`
  proves the GDScript decoder against the Python encoder over real UDP (discovery → HELLO →
  INFO + STATE at 250 Hz). Passing on 2026-10-31.
- Scope change 2026-10-31: rules enforcement moved from non-goal to goal (driver education /
  roundabout practice). Pipeline now carries speed limits, one-way, lanes, turn lanes,
  stop/yield/signal/crossing nodes and turn restrictions into `tiles.json`. New Phase 6.

- 2026-11-01: Claude Code's command sandbox cannot open HID devices (IOKit returns
  kIOReturnNotPermitted), so `uv run relay --capture` and `--haptic-test` must be run from a
  normal terminal. Android SDK 34, OpenJDK 17 (brew formula), Godot 4.7.2 export templates and
  the OpenXR Vendors plugin 5.1.0 are installed; `adb` sees no headset yet.

## Phase 1: Drive on a flat plane (in progress, started 2026-11-01)

- Input layer: InputProfile JSON, LocalJoypadSource, RelaySource, DriverInput with keyboard
  fallback and dead-man; guided calibration scene; menu. Headless test over the fake relay.
- Car: CarSpec resource, Drivetrain (engine rpm, clutch engagement, automatic shifting),
  CarController on VehicleBody3D, chase/cockpit cameras, HUD, flat marker plane. Headless
  drive test passes (accelerate, brake, steer left, reverse). Not yet driven with the real wheel.

## Phase 2: Flat Bend roads (in progress, started 2026-11-01)

- `uv run pipeline build --flat` against live Overpass: 11,300 drivable ways, 75,234 nodes,
  140 roundabout segments, 165 turn restrictions, 432 stop signs, 79 signal nodes, 2,718
  crossings, 997 tiles (38 MB of glb), one spawn per named street (2,000). Bugs fixed on the
  way: Overpass rejects library User-Agents (406), and tagged nodes were being overwritten by
  their tagless skeleton copies.
- TileWorld streams tiles around the car with trimesh collision; drive_bend spawns on NW Wall
  St and reset snaps to the nearest road. Headless bend_test passes.
- Export: Quest APK builds headlessly with the Meta vendor plugin (export/benddrive-quest.apk,
  not yet installed on a headset); macOS app exports ad-hoc signed. `game/android/.gdignore`
  is required or Godot double-registers the plugin from the Gradle build output.
- Not yet: driven by a human with the real wheel; roundabout visual check; junction discs
  reviewed at complex intersections.

## Vehicle classes and cities (2026-11-01, between Phase 2 and 3)

- First person is now the default camera in both drive scenes; V toggles the chase view.
- CarSpec grew identity, dimensions and a driver-eye point; CarController shapes the one car
  scene from the spec (wheels, body, cabin, collision, eye) and scales the chase camera. Five
  specs in `game/resources/vehicles/`: sedan, SUV, transit van, semi tractor (bobtail), loaded
  dump truck. Two Godot VehicleBody3D quirks fixed on the way (cached wheel attachment points,
  ray-scaled rest height); details in CLAUDE.md. `tests/vehicles_test.gd` drives each spec:
  settles at its spec'd eye height within 2 cm, accelerates, holds a town-speed turn upright,
  stops.
- Pipeline split into shared `config.yaml` plus `cities/<id>.yaml`; `--city` flag; tiles go to
  `game/world/tiles/<id>/` and `tiles.json` carries the city and default spawn street.
  Shreveport, Louisiana built flat: 26,871 ways, 2,386 tiles, 651 signals, 45 stop signs, 20
  roundabout segments, 94 restrictions. `Session` (static) holds vehicle and city; the menu
  cycles them with V and M. `bend_test` became `city_test --city <id>`.
- Traffic recorded as Phase 7 design in the spec (path followers on the road graph, same rules
  module as the player).

- 2026-11-01, wheel found: `relay --list` showed no joysticks in the developer's terminal and in the
  sandbox although macOS had both devices matched as HID joysticks. Cause: SDL 2.32's MFI
  backend (GameController framework) returns nothing on macOS 27 and shadows the IOKit
  backend. `joysticks.init()` now sets SDL_JOYSTICK_MFI=0; both devices list and stream.
  New `relay --probe-hid` asks IOKit directly (via ctypes) and distinguishes a permission
  denial from a backend problem. The earlier "sandbox cannot open HID" note was wrong for
  joystick-class devices.

Still to do for Phase 0 (needs the rig and the headset): record real T248/TH8A axis and button
indices, Quest export with the OpenXR Vendors plugin, latency check, direct USB-C retest.

Hardware findings so far are recorded in `CLAUDE.md` and `docs/spec.md`.

## First drive feedback (2026-11-02, between Phase 2 and 3)

- First wheel session: the car sat in neutral (automatic mode needs the shifter in a
  gear), Esc and R were dead while the wheel was connected, and leaving a road ribbon meant
  falling forever because flat builds had no ground.
- `play.sh` starts the relay, launches the game and stops the relay when the window closes.
- Keyboard keys for menu, reset, camera and indicators stay live alongside the wheel.
- HUD: "IN NEUTRAL: SHIFT INTO GEAR" hint, current road name with its speed limit, one-way
  and roundabout flags.
- Pipeline: yellow center lines, white lane dividers and edge lines broken at junctions;
  flat builds get a ground quad per tile; glb materials color asphalt, paint and ground;
  `tiles.json` carries `flat`. Rebuilt Bend (1000 tiles) and Shreveport.
- City drive: 30 m fall below the nearest road snaps the car back to it; heading-up minimap
  in the bottom-left corner (second orthographic camera, marker on render layer 2).

## Phase 3: Elevation (2026-11-02)

- USGS 3DEP 1/3 arc-second DEM (about 10 m, two 1-degree cells for Bend) fetched through
  The National Map, newest edition per cell, cropped to the city bbox. 1 m DEM stays an
  option in `config.yaml` for a finer `terrain.spacing_m`.
- One heightfield (10 m grid, tile aligned) feeds both the terrain mesh and the road
  profiles, using the mesh's own triangle interpolation, so roads never dip under the
  ground between grid points. The ground is graded to road level under every non-bridge
  road (half-width + 4 m, 5 cm below, 1 m samples); ribbon edges and junction rims rise
  with the cross-slope. Bridges keep straight-line heights and no grading.
- Bend: 1125 tiles, roads from 131 m below to 183 m above downtown (971..1292 m). Headless
  city test gained `--street`, wheel-contact and road-height checks; passes downtown, on
  Northwest Summit Drive (Awbrey Butte) and Northeast Pilot Butte Drive for the sedan and
  the semi.
- Drivetrain: the automatic's torque converter now lets the engine rev to a stall speed
  against stationary wheels instead of being dragged to idle (launching on a 3 degree
  grade took 2.5 s before), cuts all torque during a shift (engine braking through a
  truck's 51:1 first gear was shoving it backward), and the shifter only means reverse or
  drive in automatic mode. Trucks launch in `auto_start_gear` (semi 3rd, dump 2nd) so
  they are not shifting every second.
- Build time for Bend with terrain: about 8 s after the DEM is cached.

## Second drive feedback (2026-11-02)

- Stopped car drifting backward: engine braking was a fixed negative torque through the
  gearbox. Now it opposes wheel motion and fades at rest; the automatic creeps at idle
  like a real one, and the brakes hold it.
- "Car too big for the road": OSM lanes=1 carriageways were 3.5 m ribbons and residential
  defaults 7 m. Widths are now lanes x 3.6 m plus 1 m shoulders, floored at US-scale class
  defaults (residential 9.5 m). Cockpit FOV 75 to 85 degrees. Both cities rebuilt.
- "No idea where I am or the limit": HUD redesigned (big speed, SPEED LIMIT sign, speed
  red when over, road name, next turn, destination) and a navigator: A* over the road
  graph, random named-street destinations 0.6 to 2.5 km away, route and destination drawn
  on the minimap, turn-by-turn text with roundabout entry/exit, reroute when off course,
  N for a new destination. `tests/nav_test.gd -- --city bend --to "<street>"`.

## Buildings, trees, curbs (2026-11-02)

- Second Overpass query per city for building footprints, tree nodes and wood/forest
  areas (`pipeline/src/pipeline/scenery.py`, cached in `data/raw/`). Buildings extruded to
  tagged height, `building:levels` x 3.2 m or a per-type default (`config.yaml`
  `buildings.height_by_type`), sunk 0.3 m into the lowest ground corner. Trees: tagged
  trees plus a 16 m jittered fill of wood areas, 9 m clear of road centerlines, square
  trunk (collides) and cone canopy (no collision). Curbs 0.3 m wide, 0.15 m tall along
  non-service roads, broken at junctions.
- Bend: 38,397 buildings, about 211k trees, 2652 tiles, 314 MB of glb. Shreveport:
  56,129 buildings, 54k trees, 564 MB. Build 24 s, Godot import 38 s. Quest will need
  tree LOD or culling; noted for Phase 4.
- Sedan: eye 0.25 m closer to the windshield and hood 5 cm lower (playtest: "front a little
  long for comfort").

## Third drive feedback and Phase 6 start (2026-11-02)

- Distances in the city's units: `units: imperial` in `cities/<id>.yaml` reaches
  `tiles.json`; the HUD and the spoken prompts say feet and miles in Bend and Shreveport.
- Trees among the buildings: residential, park, grass and cemetery areas filled at 22 m,
  street trees every 24 m on both sides of residential, tertiary and unclassified streets,
  2 m clear of footprints. Bend has about 470k trees now (418 MB of tiles).
- Spoken directions through the OS text-to-speech (`VoiceGuide`), each maneuver at 250 m
  and 60 m, plus arrivals, new destinations and rules toasts. The developer may record
  their own clips later; phrases are fixed strings for that reason.
- "Stuck?" hint after 2 s of throttle with no motion; the scene-change errors from the
  playtest log silenced.
- Car trim from the seat: sloping hood, fenders, mirrors, dash, A-pillars, tinted
  windshield and a steering wheel that turns with the real one (`CarSpec.hood_drop_m`).
- README rewritten for someone who wants to drive it, not build it.
- Phase 6 begins: `RulesEngine` with `RulesConfig` (`resources/rules.tres`) and a JSONL
  session log under `user://sessions/`. Rules: speeding (grace 3 mph, 3 s), stop signs
  (min speed through a 14 m approach window above 1.5 mph), yields (above 12 mph),
  roundabout entry speed (20 mph) and right signal on exit, turning without a signal
  (40 degrees in 4 s), wrong way on a one-way (1.5 s), turn restrictions from OSM.
  HUD toast and running count; `tests/rules_test.gd` runs a stop sign, stops properly,
  and speeds on Northeast Revere Avenue: PASS. Signals, lessons and scoring are next.

## Traffic lights, typed destinations, hood only (2026-11-02)

- `TrafficSignals`: every OSM traffic_signals node gets its approaches grouped into two
  axes by heading; phases alternate green 18 s, yellow 3.5 s, all-red 1.5 s, offset per
  node from a hash of its id so intersections are not in step; single-axis signals
  (mid-block crossings) go red 8 s in every 60. Far-side signal heads on 5 m poles with
  lit lamps, built within 700 m of the car. Timing in `resources/signals.tres`.
  Rule `red_light` ($265, spoken) when the stop line (4 m before the node) is crossed on
  red; crossing on yellow is legal; every signal pass is logged with its state.
  `tests/signals_test.gd`: red crossing flagged, green crossing clean, on Southeast 3rd
  Street. Bend has 79 signals, Shreveport 651.
- Pause menu N (or N while driving) asks for a street name with live matches; Enter on an
  empty field picks a random destination.
- From the seat only the hood is drawn now, one piece, full width (playtest: pillars, wheel
  and dash were distracting and the fenders made the front look segmented).

## Hanging signals, building colors, truck seats (2026-11-02)

- Signal heads hang from mast arms over the approach lanes (pole on the far-right
  corner, arm out to the middle of the oncoming lanes), as in Bend.
- Buildings: eight wall colors chosen per building from its OSM id, darker roofs as a
  separate layer, and the sun now casts shadows (180 m) so blocks read as separate
  buildings. Shadows are the first thing to turn off if the Quest struggles.
- Vehicles: `CarSpec.hood_top_m` separates the hood from the bed. The dump truck's 2.6 m
  bed used to extend over the hood, above the 2.5 m eye, so the road was hidden; its hood
  is now 1.6 m and the seat looks over it. Body box starts at the cab front.
- Map picker replaced the address prompts; free drive is the default; Esc resume fixed
  (consumed press re-opened the menu); G moves the car to a map pick while driving.

## Phase 7 start: traffic (2026-11-02)

- `TrafficManager` and `TrafficCar` (`game/scripts/traffic/`): scripted, offline cars on
  the road graph. Each follows its lane (right side, a quarter width out on two-way
  roads), picks turns favouring straight-on and respecting one-way and turn
  restrictions, stops for red (goes on yellow only when it can clear the line before
  red), serves stop signs with a 1 s stop and yields, waits for a gap before entering a
  roundabout, takes turns at uncontrolled junctions one street at a time, and keeps a
  headway to the car or player ahead. Blinkers before turns. Spawn ring 130 to 450 m
  around the player, despawn at 650 m. Presets cycled with T: off / light, careful (10)
  / normal (24, 15% erratic) / heavy, some erratic (45, 35%). Erratic drivers speed,
  tailgate, roll stops, run fresh reds, skip signals, wander and brake-check.
  `resources/traffic.tres`.
- Rule `yield_traffic` ($265, spoken): entering a roundabout with a car inside within
  22 m of the entry.
- `tests/traffic_test.gd`: 10 careful cars for 25 s, all on the road, no overlaps, no red
  crossings. No language model anywhere; "AI" in conversation meant computer-driven.
- Trucks: the body is now three sections (hood to cab front, cab floor to the hood line,
  rear at bed height), so the dump truck has a 1.8 m hood at 1.9 m ahead of a cab whose
  seat is at 2.5 m, and the semi a 1.4 m hood at 1.6 m.
- Terrain: sloped embankments and cuttings (1:2, max 40 m) instead of terraces; bridges
  get a 1 m deck with side faces and 1.1 m railings.
- Traffic follow-up: density (T) and driver skill (Y) are separate settings; H toggles
  solid cars (default solid; the player's collision mask gains layer 2). Cars brake for
  anything in an 18 m box ahead, the player included, so cutting in front of one or
  stopping in its lane makes it stop (tested: closest approach 3.2 m). A car that has not
  moved for 20 s with no red ahead is removed and respawned elsewhere (the "parked in the
  middle of the road" case was a path dead end or a junction claim deadlock).

## Lidar terrain for Bend (2026-11-02)

- The National Map has no 1 m DEM for Bend, but its Original Product Resolution lidar
  (OR_Western_D23, 2026 edition, 0.5 m, 434 GeoTIFF tiles of 750 m, 2.4 GB) covers the
  whole bbox. The pipeline now pages the product listing, downloads in parallel, strips
  the compound CRS, and mosaics at `terrain.mosaic_res_m` (Bend 2.5 m) with averaging.
  Bend's mesh spacing is 5 m (20k triangles per tile of terrain). The cap: keep the
  map under 10 GB. `--spacing 10` builds a lighter set for the Quest.

## Bridges and underpasses (2026-11-03)

- Playtest: "it doesn't look that much different ... I haven't tried going under a bridge yet".
  Checked before the next drive: `uv run pipeline --city bend clearance` (new) found 52 road
  crossings under bridges and 10 with under 1.3 m of headroom, Franklin under the Parkway
  at zero. Three causes: bare-earth lidar fills the void under a deck at ground level, so
  the lower road rode over the fill; some OSM bridge ways stop short of the abutments, so
  the deck sampled the blurred embankment edge 3 m low (Murphy, 3rd Street, Baker Road);
  and the Cooley Road and Empire interchange structures are newer than the 2023 survey.
- Pipeline rules (tunables under `terrain:`): a deck end takes the highest ground within
  `abutment_margin_m` beyond the end; approach ways are pinned to it; a road crossing
  under a deck is dug to `underpass_clearance_m` below the deck underside at no more than
  `underpass_grade`, with the void fill replaced by a straight line first; the dig carries
  across way boundaries through shared nodes. After the rebuild every Bend crossing has
  at least 4.6 m in the mesh.
- Graph nodes now follow the profile: extra nodes (ids from 10^12 up) are inserted wherever the
  road leaves the node-to-node line by more than `roads.graph_height_tol_m` (0.3 m). Traffic
  cars and spawns ride on graph lines, so this stops them floating in dips and on hills
  between sparse OSM nodes. Bend: 4858 extra nodes on 75k.
- Junction discs follow the graded ground instead of sitting flat at the node height,
  floored at the lowest arm's ribbon at the disc edge. On a 4.5 % grade the old flat disc
  left a 0.2 m lip on its downhill side; the SUV test on Northwest Franklin Avenue
  (Bond to Wall) got two wheels airborne at 37 mph from it.
- Traffic: stops at signals and stop signs are planned on the comfortable brake rate to
  end `stop_margin_m` before the line (was the full brake rate to the line itself, so lag
  carried a car over the line, and 1 m past it the signal check stopped applying and the
  car went through a long-standing red at walking pace). A slow car that still overshoots
  holds until green. The cut-in test now picks a car on a straight run.
- Known, not fixed: two cars from opposite approaches on the same green can meet when one
  turns left across the other (no protected-left logic yet). Shows up as a rare overlap in
  `traffic_test.gd`.

## New cities: Manhattan and Milton Keynes; left-hand traffic (2026-11-14)

- The developer now makes every commit; Claude names commit points.
- Manhattan (`cities/manhattan.yaml`, Battery to 125th St, NYC 25 mph default). The whole
  bbox timed every Overpass mirror out, so `fetch_elements` now splits a failing box into
  quadrants (twice at most) and merges elements by id; mirrors get a second round after
  30 s.
- Milton Keynes, England (`cities/milton_keynes.yaml`): `drive_side: left`, `units: uk`
  (yards, miles, mph). Elevation from the Environment Agency LIDAR Composite DTM (1 m,
  OGL v3) through the Defra WCS: 4 km chunks at half scale, one at a time with a pause,
  doubling backoff on 429. New `sources.dem_wcs` and `dem_attribution` config.
- Driving side is data: `TileWorld.side_sign()` mirrors traffic lane offsets, the signal
  masts and the roundabout exit-signal check. New rule `wrong_side` (two-way road, more
  than `wrong_side_offset_m` onto the oncoming half for `wrong_side_sustain_s` above
  `wrong_side_min_mph`), fine 265, spoken. Units gained a `uk` mode.
- `traffic_test.gd -- --city <id>` now also asserts every car on a two-way road is on the
  city's side of the centre line (judged against the car's own edge when aligned with it).
  Milton Keynes: 0 wrong-side samples, 0 red crossings, cut-in stop from a 60 mph road.

## Phase 6 lessons: roundabout lesson and assessment (2026-11-14)

- `LessonSpec` resources (data, not code, as the spec asked) and a `Lesson` runner: the car
  is moved to the start on the carriageway that leads to the destination, the Navigator
  routes and narrates, the lesson coaches before each roundabout on the route (lesson
  mode) or stays quiet (assessment), scores 100 minus per-rule deductions, and shows and
  saves a report card on arrival. Main menu L and pause menu L list the city's lessons.
- Lessons: Bend "Reed Market and 15th: third exit", "Colorado Avenue: two roundabouts"
  (lesson and assessment), Milton Keynes "Childs Way: keep left through two roundabouts".
- `tests/lesson_test.gd` is the Phase 6 acceptance: a scripted clean lap through the two
  Colorado roundabouts scores 100 and passes; a 27 mph unsignalled lap is docked for speed
  and signal at both and fails.
- Found by the lesson test, both pre-existing: the roundabout yield check assigned a JSON
  node position (an Array) to a Vector3, which threw and aborted the whole roundabout check
  before the entry-speed test (so "too fast into the roundabout" never fired once traffic
  was on); and the Navigator never reset its arrival timer when a destination was cleared,
  so a second arrival in a session went unannounced and it wandered off to a random
  destination.

## Phase 4: VR on the Quest 3 (started 2026-11-15)

- `XrRig` (`scripts/xr/xr_rig.gd`): with OpenXR running (always on the Quest) it turns the
  viewport to stereo, parents an XROrigin3D and XRCamera3D to the car's `CockpitEye` so the
  headset sits where the first-person camera sat and rides with the car, asks for 90 Hz,
  and recenters on the runtime gesture, the wheel's recenter button, and 1.5 s after the
  session begins (position and yaw only; head tilt is kept). Tracking continues while the
  pause menu freezes the world. Frame rate goes to the log every 10 s (`xr: N fps`).
  Numbers in `resources/xr.tres` (`XrConfig`).
- Dash HUD: a headset draws no 2D, so the HUD and pause menu CanvasLayers move into a
  SubViewport shown on a quad in the cockpit. Position, width and tilt per vehicle in the
  CarSpec "Cockpit" group.
- Steering wheel in the cockpit: rim, spokes and hub built from the CarSpec under the eye,
  spun by the real wheel's angle. Visible on the flat screen too. Trucks get a bigger,
  flatter wheel.
- Boot: a headset drives the selected city straight away (`--xr-smoke` for the Phase 0
  floor-and-cube). `--xr` on the Mac builds the same rig around a plain camera: a flat
  preview of the cockpit.
- Build and deploy in one command: `game/tools/quest.sh` copies the Mac's calibrated
  profile into the APK (`res://input_profile.json`, used when the device has none),
  exports, installs, starts the app and tails its log. The Quest preset ships Bend only
  (883 MB, was 1.7 GB), with 4x MSAA, OpenXR foveation level 3 (dynamic) and the sun's
  shadows off in VR.
- `tests/xr_test.gd` is the headless acceptance for the rig: camera at the eye and
  current, recenter puts an offset turned head back at the eye facing along the car, the
  wheel mesh turns with a right steer, the HUD lives on the dash, shadows are off.
- Headset runs leave a record: `quest.sh` saves each log under `game/export/quest_logs/`
  and prints a frame-rate summary on Ctrl-C (`quest.sh fps` repeats it); the rig's fps
  samples also go into the drive's session log as `xr_fps` events, and `quest.sh sessions`
  copies those records off the headset.
- First headset run (2026-11-15, 11:47): boots into Bend, rig attached, a flat 72.0 fps with
  25 tiles loaded and normal traffic. The 90 Hz request had missed: the XR session begins
  in the boot scene, before the drive scene's rig exists, so `attach` now applies the
  refresh rate at once when the runtime already lists rates. Object picking is off (stereo
  cannot use it) and a stale hand-tracking setting is gone.
- First look: too much car and wheel in view, the corner map hidden and tiny, and
  no speed limit signs on the roads. So: the cockpit wheel is a switch
  (`XrConfig.show_steering_wheel`, off in the headset where the real wheel is in hand, on
  for the flat screen); the corner map is 400 px on the dash (`minimap_px`); the dash
  panel stands more upright (CarSpec `dash_tilt_deg` 10); and `SpeedSigns`
  (`scripts/world/speed_signs.gd`, `resources/signs.tres`) plants roadside limit signs
  from the graph's maxspeed where a road's limit changes and every 450 m along it, kerb
  side per `side_sign()`, facing the traffic they apply to, spawned within 450 m of the
  car. Bend: 7,381 placements. Service roads and alleys get none.
- Second day (2026-11-16), the blank view: with the wheel on and everything plugged in,
  The street showed for two seconds and then each eye filled with one flat colour
  (sky-blue at half brightness, grey or near-black as the head turned). Screenshots
  over the cable (`adb shell screencap`, both eyes in one image) and a new status line in
  the log (car position, upright, speed, head-to-eye offset, input source) showed the car
  parked upright with the head exactly at the eye, and the same scene rendering fine on
  the Mac through the same rig. The one difference from the first run that worked was the
  90 Hz request, which that run had missed. Confirmed twice each way: 90 Hz blanks the
  view from the first frames on Godot 4.7.2's Mobile renderer; 72 and 80 Hz render. The
  rig now asks for 80 (`XrConfig.target_refresh_rate`), and 78 fps holds. (godotengine
  issue 112834 is a related per-eye foveation bug on Quest 3, fixed in 4.6; ours differs.)
- Input in the headset: the profile binds the shifter, so with the shifter unplugged the
  whole wheel counted as disconnected and the dead-man brake stayed on ("WHEEL
  DISCONNECTED" with the wheel in hand). Now only the device that steers must be live;
  an unplugged shifter reads as released. A restarted relay starts its packet count
  over and was refused until it caught up (half an hour); the client accepts any count
  while it is not connected. The headset sometimes misses the relay's broadcast beacon
  on Wi-Fi, so `manual_peers` in the relay config carries its address
  and the relay unicasts regardless. The HUD notice reads plain words.
- Sedan cockpit: too much car in view. The eye is 1.2 m up and 0.25 m further back,
  the hood line 0.65 m with a 0.35 m drop to the nose, and the doors and sills stop at
  a new CarSpec `sill_height_m` (0.45) with the cabin box reaching down to meet them, so
  the slab under the eye is gone and the hood edge sits about 21 degrees below the
  horizon instead of 13. All data in `sedan.tres`; the trucks are untouched.
- Bench testing with the headset on the desk, learned the hard way: an install needs
  about 2 GB free (uninstall the app first; other games can fill the 103 GB), a system dialog
  in the headset blocks every launch (`Launch is blocked because: a Reprojected OS dialog
  is currently showing`; Enter and Back over adb dismissed it), `quest.sh awake` keeps it
  rendering, and `adb shell screencap -p` is the ground truth for what the eyes get.
  The `xr_fps` session event carries the status line as `where`.
- Unattended 16 minute run on the desk (2026-11-16, 11:30, `relay --fake` feeding random
  pedal, wheel and button input, car up to 21 mph through downtown Bend): 94 samples,
  average 74.3 fps at the 80 Hz target, lowest 59.7 during the first load, one sample of
  94 under 72, no script errors, no relay packets dropped. Log in
  `game/export/quest_logs/2026-11-16_11-30-23.log`. The Phase 4 frame-rate bar is met;
  A 15 minute drive with the real wheel is the demo.
- First real drive (2026-11-16, 5 minutes, 48 mph down Bond Street): the view
  still froze and blanked for a moment now and then, the ride bounced like a trail, the
  other cars crawled 20 under and sat in a roundabout, and the driver could not find the car on
  the corner map or change city or place from the headset. The drive record showed the
  freezes: five 10 s samples spanned 10.3 to 10.4 s of wall time, each at speed crossing
  into new tiles. Every tile was loaded and had its collision built on the main thread in
  one go: 22 ms per tile on the Mac, of which 13 ms was the trimesh of the 20,000 triangle
  terrain, several times that on the headset, and a row of five tiles at once at 48 mph.
- Tiles now load on a thread (`ResourceLoader.load_threaded_request`) and are placed when
  ready; the terrain becomes a `HeightMapShape3D` built from its grid of vertices in under
  a millisecond (identical to the trimesh at 400 random points, `tile_world.gd`
  `_add_heightfield`), and the other layers get trimeshes two per frame, nearest tile
  first, all at once for the tiles around the car. The drive scene holds the car until the
  ground under it is in (`TileWorld.ground_ready`, 5 s at most) instead of a fixed half
  second, and again after a move to a new place. Under the headless renderer tiles load on
  the spot (its RID tables are not safe to feed from a loader thread).
- The rig logs stalls: any frame of `XrConfig.stall_ms` (50) or more prints `xr: stall N
  ms` with the status line, and the 10 s fps line and the `xr_fps` record carry the count
  and the longest. `quest.sh fps` sums them.
- 72 Hz: at the 80 Hz target the headset averaged 74 fps, so about one frame in twelve was
  reprojected, a steady judder. Playtesting chose 72 (the Quest 3 offers 72, 80, 90, 120); a
  solid 72 beats a stuttering 80. `target_refresh_rate` is 72.
- Traffic: a headless run of 24 cars on the default preset had them stopped 38 to 50 % of
  the time, at half the limit on average, hundreds of car-seconds stuck with nothing
  ahead. The lane index placed cars along an edge with `Array.find` on node ids; 47
  roundabout edges are closed loops whose first node is also their last, and 472 edges
  repeat a node, so cars on those got a wrong position and phantom cars "ahead". Positions
  now come from the segment (both node ids) via `_segment_on_edge`. Same run after:
  stopped 4.7 % (red lights and stop signs), 93 % of the limit (median), nothing stuck.
  Also: roundabout nodes take no junction claims (an entering car holding a claim while
  waiting for the gap stopped the car it waited for: gridlock); the gap rule counts only
  cars heading for the entry and moving, or stopped within `roundabout_block_m` of it; a
  junction claim whose holder has sat still `junction_claim_timeout_s` is dropped; each
  car carries `why` (what last lowered its target speed) for tests and the HUD.
- The ride: a scripted straight run at 33 mph on Brookswood measured the body's vertical
  acceleration at 1.7 m/s² rms (a real road is under 0.5). The dampers were a tenth of
  critical in compression (0.9 per kg against a critical 6.7 for stiffness 45), so every
  ridge set the body bouncing. All five vehicles now sit near 0.3 of critical in
  compression and 0.5 in rebound (sedan 2.2 / 3.4, CarSpec comment explains the sum):
  0.9 m/s² on the same run. The road itself is the other half: a raycast scan down the
  right lane (`game/tools/road_scan.gd`) finds 3 to 8 cm steps on Wall Street where
  ribbons and junction discs overlap, 10 to 30 cm ones where the lane line lands on a
  curb or a cross street's ribbon, and the ride test (`game/tools/ride_test.gd`) shows
  the body reacting to them. That is pipeline work for Phase 7: junction discs and
  crossing ribbons at one height, curbs clear of the lane on narrow streets.
- The corner map's car marker was a 14 m red arrow in the 3D scene, ten pixels on the
  dash and red on grey. It is now a 2D arrow drawn over the middle of the map (yellow with
  a black edge, 26 px, `MiniMap.marker_px`), so it reads at any zoom and for any colour
  vision.
- Pause menu as a list (`PauseMenu.show_list`): a cursor over entries the drive scene
  supplies (`_menu_entries`): keep driving, back on the road, start somewhere else (streets
  by first letter), drive to a street, random destination, free drive, lessons, traffic
  density, driver skill, solid or ghost cars, next vehicle, next city (when more than one
  is installed), main menu (flat screen only), quit. In the headset the indicator buttons
  move the cursor (and repeat when held), the horn chooses, and the menu or view button
  opens and closes it (the view button because there is no other view in VR and not every
  profile binds `menu`). On a keyboard: arrows, Enter, and the old letter keys still work
  (listed in the footer, hidden in the headset). The car's input keeps running while the
  tree is paused (`PROCESS_MODE_ALWAYS`) so the wheel is read in the menu; the XR rig's
  recenter button now works while paused too. `tests/menu_test.gd` walks the list
  headless: start somewhere else moves the car, drive to sets a destination, cycling
  traffic keeps the cursor.
- `quest.sh mirror` shows the headset's view on the Mac (both eyes, through scrcpy:
  `brew install scrcpy` once) and `quest.sh shot` saves a screenshot and opens it.
- Headset bench for the loader (the pause menu driven over adb to teleport the car to five
  streets across Bend, the worst case: 25 tiles at once): before, each teleport brought
  stalls of 200 to 650 ms; after pacing (one tile placed per frame, one trimesh per
  frame, the car held by `ground_ready` until the nine tiles around it are solid, nothing
  built in one go) a teleport costs one to four frames of 50 to 105 ms, and the main
  thread's own share is under 20 ms (`TileWorld.slow_place_ms` logs anything slower), so
  the rest is the GPU taking the new meshes. Driving brings tiles in one at a time, 500 m
  ahead. Two more stalls turned up on the way: every pause menu page called
  `DisplayServer.tts_pause`, which blocks 200 ms on the headset (now only when something
  was said and is still speaking), and the first frame of a drive takes 2.7 s (tiles.json
  parse, road graph, 7,381 sign placements, 25 tiles): still open, it happens before the
  view matters. Logs: `game/export/quest_logs/bench_2026-11-16_*.log`.
- Bench lessons: a headset that fell asleep comes back with its lock screen up and every
  launch is `blocked ... Reprojected OS dialog`; `adb shell wm dismiss-keyguard` clears it
  when no PIN is set. Never answer a headset dialog with Enter over adb without a
  screenshot first: one of them was the shutdown confirmation.
- Known map defect found by a test drive (2026-11-16): Neff Road near the east edge of the
  Bend map (x 7770 to 7790, z -1017) drops 22 m in 20 m, a cliff in the road profile. The
  ground east of there sits at the base elevation, so the lidar coverage most likely ends
  inside the bbox and the height field falls to fill there. The car flips on it and the
  stuck reset puts it back on the same road; the pause menu's "start somewhere else" is
  the way out. Pipeline: mask nodata at the DEM edge and clip roads to covered ground.
- Second headset session (2026-11-16, afternoon): the menu works from the wheel;
  no reverse without the shifter; dropped on the centreline on every placement; Country
  Club Drive between Murphy and Knott bumpy; no stop signs or railway tracks drawn; and
  a driver should hear when they get it right, not only when they get it wrong.
- Lane placement: every way the car is put on a road (spawn, start somewhere else,
  back on the road, lesson start, the map picker) goes through
  `TileWorld.lane_transform`: a quarter of the road's width toward the kerb on the side
  traffic drives (`side_sign`: right in Bend, left in Milton Keynes), facing the chosen
  way, and a one-way road's own way regardless. Nobody starts astride the middle line
  facing oncoming traffic any more.
- Reverse without a shifter: an automatic with no shifter gear held sits in drive, so the
  pause menu gained "Gear: Drive (switch to Reverse)", a `DriverInput.gear_override` that
  a held shifter position always overrides. Also "Turn around (face the other way)",
  which re-places the car in the opposite lane (a one-way keeps its way).
- Praise (`RulesEngine._praise`, `RulesConfig` group Praise): a full stop at a stop sign,
  slowing for a yield, waiting out a red, a calm roundabout entry, signalling out of a
  roundabout, a signalled turn, and every two minutes without an infraction. Green toast
  worded "WELL DONE: ...", some spoken (`spoken_praise`), logged as `praise` events, no
  more than one per `praise_min_interval_s` (6 s). Lessons deduct nothing for them.
- `quest.sh mirror` passes the SDK's adb to scrcpy (Homebrew's scrcpy wants it on PATH).
- Country Club Drive scanned (`road_scan.gd`): 2 km, steps of 10 to 27 cm at four
  junction overlaps and 400 slope changes over 10 mm per km. Same pipeline work as above.
- Reverse with the shifter plugged in still did nothing: the relay lists devices once at
  start, and the shifter was plugged in after. `joysticks.rescan` now checks SDL's device
  count once a second and re-opens everything when it changes, prints the new list and
  sends a fresh INFO; the game matches devices by vendor and product, never index, so a
  re-numbering is harmless. The relay also starts with no devices now and waits.
- Praise lines say what and where: "FULL STOP AT THE STOP SIGN ON NE REVERE AVENUE",
  "ENTERED THE ROUNDABOUT AT 13 MPH, UNDER THE 20 LIMIT", "STOPPED AT THE RED AND WENT
  ON GREEN ON ...", "SIGNALLED BEFORE THE LEFT TURN ON ...", "2 MINUTES CLEAN: SPEED,
  LANE, STOPS AND SIGNALS ALL IN ORDER".
- Stop and yield signs (`SpeedSigns._plan_stops`, SignConfig group "Stop and yield"):
  from the graph's 432 stop and 8 give_way nodes, one sign per approach the control
  applies to (the RulesEngine rule: a directed control follows its direction, an
  undirected one at a junction belongs to the lowest-class street), 2 m before the node
  on the kerb side, facing the traffic: a red octagon reading STOP, a red triangle
  point-down reading YIELD. Bend: 466 stop, 15 yield. Found on the way: tiles.json
  numbers parse as floats in Godot, so `Array.find(int)` on a node list never matches;
  compare by value (the traffic manager's old lookup had the same flaw).
- A stall count no longer includes gaps over ten seconds (the headset asleep).
- Stop-sign tickets on the through road (playtest, 2026-11-16 evening): passing Mill View
  Way on Bond Street, and circling the Industrial Way roundabout past the Mill View exit,
  issued a ticket for Mill View Way's stop sign, which faces Mill View traffic. The nearest
  road flickers onto the side street for a tick or two at its junction, and the stop
  watch armed on it. Stops, yields and signals now count only once the car has been on
  that road for `stop_arm_after_s` (0.5 s) heading within `stop_align_deg` (45) of its
  line. `tests/rules_test.gd` run 4 drives a through road past a side street's directed
  stop sign, hugging the corner so the nearest road does flicker onto the side street
  (18 frames), and checks that its stop watch never arms and no ticket follows. On a
  straight pass the old code did not arm either; the playtest tickets came at a roundabout
  exit and a junction taken wide, where the flicker lasts longer, so the gate is the
  fix and the test is the guard rather than a reproduction.
- Cross streets ahead (playtest, 2026-11-16: "what road is coming up, if I want to turn on
  it or not"): `CrossStreets` (`scripts/world/cross_streets.gd`) walks the road graph
  from the car's segment in its direction of travel, following the same edge through
  interior nodes and the same name through junctions, and lists the next three named
  streets within 400 m with their side: "200 ft  RIGHT ->  Northwest Kansas Avenue",
  "500 ft  <- BOTH ->  Northwest Idaho Avenue", "BECOMES" when the road changes name,
  "AHEAD  Roundabout" where one starts (the walk stops there), "(traffic light)" at a
  signalled node. Only links the graph lets you take count, so a one-way you cannot
  enter is not offered; unnamed service roads and alleys are skipped. Shown under the
  destination line on the HUD, refreshed with the road label (4 Hz, 0.4 ms a call).
  `nearest_edge` hits now carry `index` and `segment`. `tests/cross_streets_test.gd
  -- --city bend` checks southbound Wall Street from Greenwood: Oregon (both), Minnesota
  (left only in OSM), Franklin (both, light), nothing facing the wrong way on the one-way.
- Dash readability (playtest, same evening): the small numbers bottom right were 14 px and
  grey, unreadable from the seat ("I think it says I'm driving a Sedan"). On the dash they
  are `XrConfig.small_font_px` (22) with a black outline and no keyboard hints; they say
  vehicle, gear, rpm, traffic preset, steer, throttle, brake, clutch and the input
  source. The praise toast ran off both sides of the dash ("LL DONE: ..."): it now spans
  the width with a margin and wraps, and sits under the street lines instead of over the
  speed. The speed readout and the report card got outlines too (white on sky before).
  `tools/dash_shot.gd` saves the dash panel as a PNG from the flat preview, which is how
  these were checked without the headset on.
- Docs pass (2026-11-16, end of day): `docs/setup-quest.md` gained the everyday wiring-in
  routine (relay hot-plug means no order to follow, no cable needed to drive), `mirror`
  and `shot` in the command table, the real package name, and a note that a flat-screen
  Windows build is now wanted; README, spec and CLAUDE.md say the same. PC VR
  streaming stays out.
- An 18 minute test drive (2026-11-17): 72 fps until traffic went to heavy, then 27 to
  45 fps with about 1,200 stalls, ending in a flat navy view in both eyes while parked.
  The headset trace showed the GPU at 10 ms a frame and the main thread at 33 ms: 45 cars
  re-planning at 90 Hz. The navy was a traffic car's paint; one sat inside the player's
  car and the stuck rule skipped cars near the player. Fixes: cars decide at `think_hz`
  (15, staggered) and move every tick (heavy traffic 2.6 to 1.1 ms a tick on the Mac,
  `tools/traffic_bench.gd`); cars within `player_clear_m` of the player are removed; a
  frame rate guard thins traffic after two samples under 60 fps, with a toast.
- Drive telemetry: `DriveTelemetry` writes `perf` (fps, stalls, process/physics/traffic
  ms, cars, tiles, memory, ride roughness) every 10 s and a `jolt` event with road and
  position for each bump, flat or in VR. `tools/drive_report.py` or `quest.sh report`
  prints the minute table, traffic changes, bumpiest roads and infractions by road.
- Bench lesson: a headset woken on the desk loses tracking and shows "Finding position
  in room", which swallows adb key events until someone wears it.
- Test drive of 2026-11-17 afternoon: 70 to 72 fps for 15 minutes with normal traffic
  (24 cars, 1.5 ms of traffic a frame), no thinning needed. Follow-ups from it:
  - Top speed was about 74 mph whatever the car: Godot's default linear damping (0.1 a
    second) acted as a wall of air. Damping is off; `CarSpec` has `drag_area_m2`,
    `rolling_resistance` and `air_density_kgm3` per vehicle. Sedan now tops out near
    150 mph, a bobtail tractor near 84, the loaded dump truck near 70; lifting off at
    60 mph leaves 39 mph after 10 s (it was 8: the old damping braked like a pedal).
  - Traffic straddled the dashed line on multi-lane roads: cars sat a quarter of the
    width from the centre, which is the line between the two lanes on a four-lane road
    (and the centreline on a two-lane one-way). Lanes now match the painted lines
    (`TileWorld.lane_offset`, tiles.json `lane_width_m`); traffic takes the inner lane
    before a turn across traffic; corners sit where the lane lines cross (the old corner
    point lay on the incoming road's centreline, so cars drifted across it before every
    turn, and the traffic test had been failing on that now and then); stop lines are
    measured to the node. The player's placement uses the same rule.
  - Blank view escape: hold the menu (or view) button 3 s to restart the drive in the
    nearest lane; "Restart this drive" in the menu; in the headset the menu draws over
    anything covering the eye. Fixed on the way: the press that closed the menu re-opened
    it (`tests/pause_test.gd` had been failing), and a restart during the ground wait
    errored.
  - Pilot Butte Road was the bumpiest road by far (50 jolts, up to 20 g). Causes, worst
    first: the height smoother averaged 7 samples, not 35 m, and densified lines keep
    their OSM nodes, so two nodes a metre apart got a step (25 cm in 1 m at the foot of
    the butte); a road edge lifted over the ground beside it followed every lump of the
    terrain grid; notches at junctions, where separately smoothed profiles disagreed and
    the underpass dig pass lowered the higher one at 7 %; kerbs on a rural road.
    Smoothing is now by distance, edge lifts are smoothed along the road
    (`edge_lift_smooth_samples`), junctions share one height eased in over
    `junction_blend_m`, and unclassified roads get no kerbs. New `tools/ride_bench.gd`
    drives a street at a set speed and counts jolts: Pilot Butte Road at 25 mph went from
    stuck after 223 m with 29 jolt ticks (rms 3.3 m/s^2) to the whole 1.9 km with 6
    (rms 0.7). Surface kinks over 15 cm a metre on that road: 35 to 5.
  - The mirror window only opens once the headset shows a picture and hid its errors;
    `quest.sh mirror` now says so, shows errors and stays on top.
  - Traffic presets can pack their cars into a smaller area: heavy is 45 cars within
    260 m, and a new rush hour preset is 70 within 220 m (the frame rate guard still
    thins it on the headset).
- 2026-11-18, after a rush hour test drive (64 to 69 fps, three hard knocks):
  - Road paint follows the real lanes. Where OSM has no `lanes` tag the pipeline counted
    lanes from the full road width, so bike lanes and parking became extra driving lanes
    (a 13 m street with bike lanes was painted as four lanes). Lanes now come from
    `lanes` (else one each way), `lanes:forward`/`backward` and a centre turn lane; bike
    lanes from `cycleway`, `cycleway:both/left/right` = lane or track get a solid line
    on their side; residential and unclassified streets are unmarked unless striped for
    bikes or tagged `lane_markings=yes`; `lane_markings=no` gets no paint.
  - tiles.json edges carry `lane_kerb` (lane centres toward the kerb, per direction) from
    that same layout; `TileWorld.lane_offset` and traffic read it, so cars and spawns sit
    where the paint says.
  - Roundabouts: the ring is its lanes wide (a single-lane ring was 11 m, a class
    default), entry discs are the ring's width (they bulged into the island), the island
    gets a concrete truck apron and a kerb, and each entry lane gets yield triangles.
  - Traffic was already keeping to the limits (new `tools/speed_probe.gd`: 82 to 85 % of
    the limit on average, nothing 5 mph over, on three parts of town).
  - Headset frame rate guard: `throttle_below_fps_xr` (69) thins traffic in the headset;
    the 60 fps threshold never fired at 64 to 69.
  - The car body's collisions are logged as `hit` events (traffic car, curbs, buildings,
    trunks...) and listed by the report. The three hard knocks in that drive had no
    kerb, building or tree within 6 m, so they were most likely other cars.
  - New `tools/road_shot.gd` (needs a window) saves a driver's-eye and a top-down picture
    of a street or spot, to check paint and roundabouts by eye.
- 2026-11-18, traffic courtesy and playtest notes:
  - Other cars give way (`TrafficManager._must_give_way`, numbers under "Giving way" in
    `traffic.tres`): after a stop or yield sign a car waits until cross traffic without
    one, the player included, is more than 5 s away; a car turning across oncoming
    traffic waits for a 5 s gap, at green lights too; at an all-way stop or unsigned
    junction it lets the player go when the player is there first; anything still in the
    junction is waited for; after 8 s a car goes anyway. 420 of Bend's 440 stop signs are
    mapped on the side street a few metres before the junction, so signs are tied to the
    first junction within 30 m (`_link_controls`). Junction claims now cover every
    junction of two or more ways (T junctions had none). `tests/give_way_test.gd`.
  - Drivers keep a habit over the limit: careful 0 to 8 mph, erratic 5 to 15 (local
    knowledge: Oregon drivers commonly run up to 10 over). Measured: half the samples over the
    limit, 151 of 2932 more than 5 mph over.
  - Signal poles stood in the lanes of the wider road at junctions of a narrow and a
    wide street (Greenwood Avenue at 3rd Street): they are now set past the widest
    crossing road.
  - "Traffic laws: on / off" in the pause menu (free driving; the other cars still obey).
  - Braking: new `tools/brake_bench.gd`. Full pedal from 60 mph: sedan 39 m (1.07 g),
    trucks 1.2 to 1.4 g (too strong, not changed yet); half pedal about 0.45 g. Perf
    events carry `brake_max` and `decel_max_g`, and the report says when the pedal never
    read fully pressed.
  - Fixed: a tile unloaded while its collision shape was queued printed script errors
    after a restart.
- 2026-11-18, road paint (`pipeline/src/pipeline/paint.py`, `roads.markings.points`):
  stop lines at stop signs (on the side street's approach lanes, out to the kerb), at
  signals (every approach, back from the crossing road) and before signalled
  crosswalks; yield triangles at yield signs; crosswalks at marked crossings (bars
  along the road, two lines where tagged `crossing:markings=lines`; unmarked ones get
  none); centre turn lanes (`lanes:both_ways`) as solid yellow outside, dashed inside.
  Point paint sits on the ribbon's own surface (`_surface_y`) and every paint triangle
  faces up (`_face_up`: downward faces shaded grey). Turn arrows were left out: only 8
  Bend ways carry `turn:lanes`. Signal poles are solid (`hit` events name them).
  The headset once refused to launch the app after an install killed it mid-run
  (system log: "Interstitial session (APP_RESUME) took more than 15 s", no process
  started); force-stop before installing, and `am start` after, cleared it.
- 2026-11-18, after a test drive (bridge ramps threw the car in the air):
  - Underpass dips are vertical curves: a 600 m radius at the bottom
    (`underpass_bottom_radius_m`) and top edges rounded by a lower-only moving average
    (`underpass_round_m`), never shallower than the plain dig. In a cutting the ground's
    flat floor reaches 1.5 grid steps past the road edge (`cutting_depth_m`): with 5 m
    between ground vertices the edges had been lifted onto the cut slope and the road
    sat 0.75 m above its dug height, with the junction patch in a hole. Franklin Avenue
    under the Parkway and the railway: 0.7 g worst at 45 mph, 1 g at 70 (it launched at
    80). Junction patches are also capped at the roads they join. New
    `tools/profile_probe.gd` (surface height every metre along a line) and `--near x,z`
    for `ride_bench.gd`.
  - No kerbs on motorways, trunks and their links (Bend Parkway).
  - Braking in the report is measured over 0.5 s while braking with every wheel down;
    the 535 g "stop" was a crash.
  - Manhattan rebuilt on the new road rules (its side streets painted:
    `markings.unmarked_classes: []`) and shipped in the headset build with Bend.
  - Known: an 11 cm step where a cross-sloped road meets a junction patch (Franklin
    Avenue at x 756); not fixed yet.
- Still open for Phase 4: the 15 minute drive, railway crossings (railways are not
  fetched yet), the hood and dash against a real seat, and
  the main menu in the headset (the drive starts straight into the selected city, so the
  pause menu covers city, vehicle and place).
