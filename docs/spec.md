# Bend Drive Sim: Build Spec

Oct 30, 2026 · gmarqu3. Amended Oct 31, 2026: rules enforcement moved from non-goal to goal
(see "Rules enforcement and driver education").

## Overview

Build a low-poly driving sim of the real street network of Bend, Oregon, driven with a physical
wheel, pedals and H-shifter, viewable on a flat screen or in a Meta Quest 3. Graphics stay
deliberately simple: flat-shaded roads, terrain and box buildings. The value is the real road
layout and elevation, plus real controls, plus real traffic rules.

## Goals

- Drive any public road inside Bend city limits, on real elevation.
- Use the existing wheel, pedals and H-shifter as primary input.
- Run in VR on a Quest 3 (seated, wheel in hands) or on a monitor, from one codebase.
- Keep the map pipeline reproducible: one command rebuilds Bend from open data.
- Enforce real traffic rules (speed limits, stop/yield, signals, one-way, roundabout entry and
  lane discipline) and report infractions, so the sim works as a practice tool for new drivers
  learning Bend's roundabouts and, potentially, in driver education programs.

## Non-goals (v1)

- No Google Maps data of any kind. Its terms forbid extracting geometry for use in another
  engine. All map data comes from OpenStreetMap and USGS.
- No AI traffic or pedestrians in v1. Rules enforcement starts with the player's own behavior
  against static controls; interacting traffic is a later phase.
- No photoreal textures, weather or day/night cycle.
- No multiplayer, no PC VR streaming. (A flat-screen Windows build was added to the plan
  on 2026-11-16; it is not VR.)
- No realistic tire model; arcade-plausible physics is the bar.

## Rules enforcement and driver education (added Oct 31, 2026)

Purpose: help new drivers get used to Bend's roundabouts and general road rules in a safe
place; possibly usable in driver education. This shapes three things:

1. **Pipeline keeps traffic-control data.** From OSM: `maxspeed`, `oneway`, `lanes`,
   `turn:lanes`, `junction=roundabout`, `highway=stop`, `highway=give_way`,
   `highway=traffic_signals` (with `direction` and `stop` tags), `highway=crossing`,
   `restriction` relations (no_left_turn etc.), `highway=mini_roundabout`. These are written to
   `tiles.json` as a road graph with per-edge attributes and per-node controls. Default speed
   limits per road class live in `pipeline/config.yaml` (Oregon statutory: 25 mph residential,
   20 mph business district, 15 mph alleys) for ways without `maxspeed`.
2. **A rules module in the game** (`game/scripts/rules/`) observes the car against the graph:
   current edge, direction of travel vs oneway, speed vs limit, approach to a stop node
   (must reach ~0 before the line), yield at roundabout entry (v1: yield line stop-or-slow
   check; with traffic in a later phase, true gap acceptance), lane position in multi-lane
   roundabouts, signaling (wheel buttons as indicators; v1 checks indicator before exit of a
   roundabout). Each infraction is an event with time, position, rule id and severity; a
   session log is written to `user://sessions/`.
3. **Teaching modes.** Free drive (infractions shown as HUD toasts), Lesson (scripted route,
   e.g. "enter Reed Market / 15th roundabout from the east, take the third exit"), and
   Assessment (scored run, report at the end). Lesson definitions are data files
   (`game/resources/lessons/*.tres`), not code.

Open: whether "driver education" implies an instructor view or export of session reports.
Keep the session log format simple JSON so either is possible later.

## Hardware and platform

The sim runs natively on the Quest 3 as a standalone app. The wheel, pedals and shifter plug
into the Mac, and a small relay app streams their state to the Quest over local Wi-Fi. No
PC is involved in VR, and the low-poly look is what makes standalone rendering feasible. A
flat-screen Windows build is planned (2026-11-16) so the sim also runs on a PC without the Mac.

| Component | Role | Connection |
| --- | --- | --- |
| Meta Quest 3 | Runs the sim standalone (Android + OpenXR): physics, rendering, head tracking | Wi-Fi to home LAN; USB-C to Mac only for deploying builds |
| Mac | Reads wheel, pedals, shifter; runs the relay; dev machine; runs the flat-screen build | USB to wheel; ideally wired Ethernet |
| Wheel base | Steering axis, buttons, force feedback (later) | USB to Mac |
| Pedals | Throttle, brake, clutch axes | Via the wheel base |
| H-shifter | Gears 1–6 + R as buttons; none pressed = neutral | USB to Mac |
| Router | Carries relay packets Mac → Quest | Quest on 5 GHz or 6 GHz band |

Constraints:

- No PC VR streaming. The Quest build must be self-contained.
- One Godot project, two export targets today: Quest (Android, OpenXR, Meta vendor plugin) and
  macOS (flat-screen, reads the wheel directly, no relay needed). A third, Windows flat-screen,
  is planned; the relay is portable Python, so it can also feed a PC if direct reading falls short.
- Input relay: a small macOS app reads raw axes and buttons through SDL and sends them as UDP
  packets at 250 Hz or more. Each packet carries a sequence number, timestamp, raw axes and raw
  buttons. Calibration stays in the game, so the relay stays dumb.
- The Quest uses only the newest packet and drops out-of-order ones. If no packet arrives for
  250 ms, the car brakes to a stop and shows a "wheel disconnected" notice.
- Discovery: the relay broadcasts on the LAN and the Quest locks onto the first relay it hears;
  a manual IP in the relay config is the fallback.
- Never hard-code device names or axis indices. Every binding comes from a saved input profile
  built in a calibration screen.

## Tech stack

| Layer | Choice | Why |
| --- | --- | --- |
| Engine | Godot 4.x latest stable, Mobile renderer | Open source, exports to Quest and macOS from a Mac, VehicleBody3D |
| Game code | GDScript with static typing | Fast iteration; C# only if profiling demands it |
| VR | Godot OpenXR + Godot OpenXR Vendors plugin (Meta) | Native standalone Quest builds |
| Input relay | Python 3.12 + PySDL2, UDP | Reads wheel HID on macOS, streams to the Quest |
| Pipeline | Python 3.12, managed with uv | Mature geo libraries |
| Map data | OpenStreetMap via Overpass API | Free, ODbL, Bend is mapped in detail |
| Elevation | USGS 3DEP DEM (1 m where available, else 1/3 arc-second) | Free, public domain |
| Geo libraries | shapely, pyproj, rasterio, numpy | Parsing, projection, raster sampling |
| Mesh output | trimesh → .glb tiles + JSON metadata | Godot imports glTF natively |

Performance budget: the Quest 3 has a mobile GPU. Keep draw calls and triangle counts low from
day one. Flat-shaded, unlit-or-simple materials only; no real-time shadows in v1.

## Map data pipeline

`uv run pipeline build` fetches OSM and DEM data for Bend and writes tiled `.glb` meshes plus
metadata into the Godot project. Raw downloads are cached and gitignored; outputs are
regenerated, not committed.

### Coordinate system

- Project lat/lon to UTM zone 10N (EPSG:32610), in meters.
- Local origin: downtown Bend near Wall St and Oregon Ave (about 44.058, −121.315), stored in
  `pipeline/config.yaml`.
- Godot axes: UTM east → +X, UTM north → −Z, elevation → +Y. Subtract a base elevation so the
  world sits near Y = 0.
- Bounding box starts as Bend city limits plus a margin, configurable.

### Steps

1. Fetch roads: ways tagged `highway` in drivable classes (motorway, trunk, primary, secondary,
   tertiary, residential, unclassified, service, and `_link` variants). Keep lanes, width,
   oneway, junction, name, maxspeed, bridge, layer, turn:lanes. Also fetch traffic-control nodes
   and turn-restriction relations (see rules section).
2. Fetch elevation: 3DEP DEM tiles covering the bbox, mosaicked into one GeoTIFF.
3. Build terrain: resample the DEM into a heightmap mesh per tile at about 10 m spacing.
4. Build road ribbons: densify centerlines to ~5 m, sample the DEM, smooth heights along the
   way, extrude a flat ribbon at road width raised ~0.15 m above terrain.
5. Road width: `width` if present; else `lanes × 3.5 m`; else a per-class default from config.
6. Intersections v1: let ribbons overlap; add a filled disc at each junction sized to the widest
   connecting road; offset heights a few mm by class to avoid z-fighting.
7. Roundabouts: `junction=roundabout` closed ways render as ribbons; add a raised center island.
8. Bridges: `bridge=yes` interpolates height linearly between endpoints.
9. Buildings (later): extrude footprints, height from `building:levels × 3 m`, else 6 m.
10. Tile and export: 500 m tiles, `tile_<x>_<z>.glb` with separate road and terrain meshes,
    plus `tiles.json` with bounds, origin, road graph, controls and spawn points.

Collision: trimesh collision generated on import (ConcavePolygonShape3D), coarser than render
meshes if needed. Attribution: "© OpenStreetMap contributors" on a credits screen and README.

## Vehicle and input

Every vehicle is one VehicleBody3D scene (`game/scenes/car.tscn`) shaped at load from a CarSpec
resource in `game/resources/vehicles/`. The driver sees the road first-person from the spec's
eye point; the chase camera is a flat-screen toggle. Physics tick 90 Hz.

### Vehicle classes (added 2026-11-01)

Mark's point: a sedan is only one view of Bend's streets. SUVs sit higher, transit vans higher
still, trucks higher again, and each has its own mass, gearing, steering ratio and roll
behaviour. A CarSpec carries all of it, so a class is a data file, not code:

| Spec | Eye height | Mass | Notes |
| --- | --- | --- | --- |
| `sedan.tres` | 1.15 m | 1,400 kg | Teaching default. RWD, 6-speed, ±32° steer, 15:1. |
| `suv.tres` | 1.50 m | 2,200 kg | 8-speed, higher centre of mass and roll influence. |
| `transit_van.tres` | 1.80 m | 2,800 kg | Diesel torque curve, 4,300 rpm redline, long body. |
| `semi_tractor.tres` | 2.40 m | 8,500 kg | Bobtail day cab, 10-speed, 22:1 steering, 2,100 rpm. |
| `dump_truck.tres` | 2.50 m | 16,000 kg | Loaded tri-axle, 8-speed auto, 24:1 steering. |

Heights in a spec are measured from the ground at rest; CarController converts them to body
offsets, placing wheels, body and cabin boxes, collision and the driver eye. In VR the XR
origin goes at the same eye point (Phase 4). Godot's VehicleBody3D needs two corrections
that live in CarSpec/CarController, not in the numbers: wheel attachment points are cached on
tree entry (wheels are re-entered after repositioning), and the wheel ray scales by
(rest + r)/(rest + 2r), so rest height is derived from that formula and the drawn wheel is
lifted to sit on the road. Tall vehicles get lower `wheel_friction_slip` so they slide before
they roll. The menu cycles vehicles with V; `tests/vehicles_test.gd` drives every spec.

Still open: per-class rules (truck routes, lane position for wide vehicles), trailers for the
semi, and tuning each class against Mark's hands on the wheel.

| Control | Device input | Behavior |
| --- | --- | --- |
| Steering | Wheel axis | Full rotation (profile, e.g. 900°) → steer angle via ratio, default 15:1 |
| Throttle | Pedal axis | 0–1; inversion and deadzone in profile |
| Brake | Pedal axis | 0–1, optional mild non-linear curve |
| Clutch | Pedal axis | 0–1; engaged below threshold, slips between |
| Gears 1–6, R | Shifter buttons | Gear = pressed button; none = neutral |
| Indicators L/R | Wheel buttons | Needed for rules checks on turns and roundabout exits |
| Recenter VR | Wheel button | Resets head to driver seat |
| Reset car | Wheel button | Upright on nearest road |
| Camera toggle | Wheel button | Cockpit / chase (flat-screen only) |

Calibration screen: lists every joypad with live raw values; guided flow detects axes and
min/max; saves `user://input_profile.json`; keyboard fallback for dev. Transmission modes:
H-pattern with clutch, H-pattern auto-clutch, automatic. Force feedback later via the relay.

## VR integration

Seated cockpit parented to the car. XROrigin3D under the car at the driver's head; XRCamera3D
follows tracking; local/seated reference space; recenter via wheel button. Visible steering
wheel mesh rotates with the real wheel. Hold 72 Hz minimum. No camera shake or forced motion.
Mirrors out of scope. HUD is on the dash mesh, not screen-space.

## Project structure

```
bend-drive/
├── CLAUDE.md, README.md, CHANGELOG.md
├── docs/               spec, relay protocol, setup notes
├── pipeline/           uv project; src/pipeline/{fetch_osm,fetch_dem,terrain,roads,buildings,export}.py
├── relay/              uv project; src/relay/{protocol,main}.py
├── data/raw, data/build   gitignored
└── game/               Godot project
    ├── world/tiles/<city>/  generated, gitignored
    ├── scenes/         main, car, drive_city, drive_flat, calibration, menu, lessons
    ├── scripts/{input,vehicle,world,xr,rules}/, scripts/session.gd
    └── resources/      vehicles/*.tres, materials, lessons/
```

## Cities (added 2026-11-01)

The pipeline is city-agnostic. `pipeline/config.yaml` holds shared tunables; each city is
`pipeline/cities/<id>.yaml` with its UTM zone, origin, bounding box, state fallback speed
limits and default spawn street, deep-merged over the base. `uv run pipeline --city <id> build`
writes `game/world/tiles/<id>/`, and `tiles.json` carries the city block. The game lists the
city folders it finds (M cycles them in the menu); `drive_city` spawns on the city's default
street. Nothing in the game or rules code knows the city name.

| City | EPSG | Status |
| --- | --- | --- |
| `bend` (Bend, Oregon) | 32610 | 997 tiles, 140 roundabout segments, 432 stops, 79 signals |
| `shreveport` (Shreveport, Louisiana) | 32615 | 2,386 tiles, 20 roundabout segments, 45 stops, 651 signals; Bossier City excluded; OSM stop-sign coverage is thin |

A new city is one YAML file plus a build; the rules module's statutory defaults come from that
file. Rules that differ by state (right turn on red, roundabout signalling) are a Phase 6
concern and go in the city file too.

## Traffic (planned, Phase 7)

The road graph already has what AI traffic needs: directed edges with lanes, one-way, turn
lanes, turn restrictions, roundabout membership and control nodes. Traffic vehicles will be the
same CarSpec classes driven by a path follower on that graph, obeying the same rules module as
the player (so yield-to-traffic in roundabouts is checked against real cars, not a script).
That is also the base the hazard scenarios build on. Not before Phase 6: rules checks against
no traffic must work first.

## Build phases

0. **Hardware smoke test.** Input debug scene; OpenXR floor-and-cube on the Quest; relay
   prototype; direct USB-C test. Done when every control shows distinct values, the cube is
   stable, and relayed inputs reach the Quest with no noticeable lag.
1. **Drive on a flat plane.** Car, engine, automatic gearbox, calibration, profile save/load,
   cockpit and chase cameras.
2. **Flat Bend roads.** Pipeline exports ribbons and junction discs; spawn and reset-to-road.
   Done when Wall St to the Old Mill District matches OSM, including roundabouts.
3. **Elevation.** DEM, terrain tiles, draped roads, bridges, tile streaming. Done when Awbrey
   Butte and the Pilot Butte summit road are drivable with no gaps.
4. **VR.** XR toggle, seated rig, recenter, animated wheel, dash HUD. 15 min at ≥72 Hz.
5. **Manual transmission.** H-shifter, clutch, stall/slip, three modes.
6. **Rules enforcement.** Road-graph tracking, speed/stop/yield/one-way/roundabout checks,
   indicators, infraction log, HUD toasts, Lesson and Assessment modes with a first roundabout
   lesson set. Done when a scripted lap through two Bend roundabouts scores correctly for a
   clean run and flags a deliberately bad one.
7. **Polish and traffic.** Buildings, force feedback, minimap, engine sound, AI traffic on the
   road graph for yield practice (see "Traffic").
8. **Co-pilot and hazards (future).** Mac-side companion using the Claude API over the rules
   event stream; scripted hazard scenarios for defensive driving. See the section above.

## Input inventory (what the game actually consumes)

The relay forwards every raw axis and button because it is deliberately dumb and the cost is
about 100 bytes per packet. The game uses only what the calibration profile binds:

| Need | Count | Source |
| --- | --- | --- |
| Steering, throttle, brake, clutch | 4 axes | T248 (of its 11) |
| Gears 1–6 and R | 7 buttons | TH8A (of its 10) |
| Indicator L/R, recenter, reset car, camera toggle | 5 buttons | T248 (of its 26) |
| Menu navigation | 1 hat (D-pad) | T248 |

Everything else is ignored. After the first calibration the relay can optionally be told which
indices to send (`[devices] axes = [...]` in `relay/config.toml`), but that is a bandwidth
nicety, not a requirement. Godot's 10-axis cap only matters for the macOS build reading the
wheel directly, and only if one of the four needed axes happens to be index 10.

## Future: AI co-pilot and simulated hazards (not scheduled)

Mark's direction: a real-time co-pilot giving feedback, and simulated situations that teach
defensive driving. Design implications to honor now, cheaply:

- The rules module emits structured events (time, position, speed, rule id, severity, context
  such as "roundabout entry, vehicle approaching from left"). That event stream is the
  co-pilot's input; keep it clean JSON over the session log and the relay link.
- The Quest never calls an LLM. A Mac-side companion beside the relay receives events over the
  same UDP link, calls the Claude API, and returns short spoken feedback (TTS audio or text) to
  the headset. Latency budget: a few seconds, so feedback is "after the roundabout", not mid-turn.
- Hazard scenarios (car pulling out, pedestrian at a crossing, stopped vehicle around a bend)
  are data files triggered by position on the road graph, built on the AI-traffic phase.

## Open questions

- [x] Hardware: Thrustmaster T248 (Xbox/PC) + TH8A. macOS reads both as generic HID. Quest
      direct USB is partial. Mac relay is the confirmed path. Force feedback on macOS unknown.
- [x] Mac is Apple silicon (aarch64). Wired Ethernet near the rig: unknown.
- [x] Force feedback: nice-to-have (decided 2026-11-01). The T248's firmware applies a fixed
      centering spring on its own, with no driver, which covers v1. Game-driven effects would add
      speed-scaled centering and road feel; test SDL haptics on macOS in Phase 0, no hardware
      changes if it fails.
- [ ] Map extent beyond city limits (Sunriver, Tumalo, Mt. Bachelor)?
- [ ] Private or open source? Affects ODbL share-alike on distributed derived data.
- [x] Facet Build, LLC is Mark's company; projects ship under it (facet.build, Facet Puzzles).
      Sibling repos in ~/Code keep a CLAUDE.md as a living knowledge base with a "decisions
      already made" section. Facet Puzzles is MIT © Facet Build, LLC; license here still open.
- [ ] Driver education: is an instructor view or exported session report needed?

## Risks

| Risk | Impact | Mitigation |
| --- | --- | --- |
| Godot caps joypads at 10 axes; T248 has 11 | A pedal may be invisible to the Mac build | Relay sends all axes; Mac build can also consume the relay locally |
| Overlapping ribbons at complex junctions | Visual glitches, bumpy collision | Accept for v1; v2 builds junction polygons with shapely unions |
| DEM noise makes roads lumpy | Bouncy car | Smooth heights per way; tune window in config |
| Quest can't hold frame rate | Missed 72 Hz | Coarse collision, nearby-tile collision only, visibility ranges, no shadows |
| Wi-Fi jitter on the relay | Steering lag or stuck input | 5/6 GHz, wired Mac, 250 ms dead-man stop |
| OSM gaps or wrong tags | Missing roads, wrong speed limits or missing stop signs | Report upstream; local overrides file in pipeline config; rules checks degrade gracefully when a control is missing |
| Rules checks feel wrong (false infractions) | Undermines the teaching use | Tunable thresholds in config; every infraction logged with position for review |
