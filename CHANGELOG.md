# Changelog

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

- 2026-11-01, wheel found: `relay --list` showed no joysticks in Mark's terminal and in the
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

- Mark's first wheel session: the car sat in neutral (automatic mode needs the shifter in a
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
- Sedan: eye 0.25 m closer to the windshield and hood 5 cm lower (Mark: "front a little
  long for comfort").

## Third drive feedback and Phase 6 start (2026-11-02)

- Distances in the city's units: `units: imperial` in `cities/<id>.yaml` reaches
  `tiles.json`; the HUD and the spoken prompts say feet and miles in Bend and Shreveport.
- Trees among the buildings: residential, park, grass and cemetery areas filled at 22 m,
  street trees every 24 m on both sides of residential, tertiary and unclassified streets,
  2 m clear of footprints. Bend has about 470k trees now (418 MB of tiles).
- Spoken directions through the OS text-to-speech (`VoiceGuide`), each maneuver at 250 m
  and 60 m, plus arrivals, new destinations and rules toasts. Mark may record his own
  clips later; phrases are fixed strings for that reason.
- "Stuck?" hint after 2 s of throttle with no motion; the scene-change errors from Mark's
  log silenced.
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
- From the seat only the hood is drawn now, one piece, full width (Mark: pillars, wheel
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
  Bend's mesh spacing is 5 m (20k triangles per tile of terrain). Mark's cap: keep the
  map under 10 GB. `--spacing 10` builds a lighter set for the Quest.

## Bridges and underpasses (2026-11-03)

- Mark: "it doesn't look that much different ... I haven't tried going under a bridge yet".
  Checked before he did: `uv run pipeline --city bend clearance` (new) found 52 road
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

- Mark now makes every commit himself; Claude names commit points.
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
