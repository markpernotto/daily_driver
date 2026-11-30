# Daily Driver

A driving simulator for ordinary, everyday driving in a town you already know. The roads,
hills, buildings and trees come from public map data, so the streets are where they really
are and you can practise the drives you actually make. You drive from the driver's seat with
a real steering wheel, pedals and shifter, on a Mac screen or in a Meta Quest 3. The goal is
a practice tool for new drivers and driver education: the sim knows the speed limits, stop
signs, one-way streets and roundabout rules and will coach you on them.

It started with Bend, Oregon and its roundabouts: Wall Street, the Colorado Avenue
roundabouts and the climb up Awbrey Butte are where they really are. Any city with a map can
be added. Shreveport, Louisiana, Manhattan and Milton Keynes, England are the others. Milton
Keynes drives on the left: the other cars keep left, its roundabouts run clockwise, and the
sim tells you off for drifting onto the right-hand half.

A Facet Build, LLC project.

**Please read:** Daily Driver is a practice tool, not a substitute for a licensed driving
instructor, a driver education course or real time behind the wheel. Speed limits, signs and
traffic rules come from OpenStreetMap volunteers and can be missing, wrong or out of date;
the road always wins over the sim. It is not affiliated with or endorsed by the City of
Bend, any state DMV or any road authority. The game collects nothing and never goes online
(apart from the wheel relay on your own network); drive records stay on your device.

## Download and drive

Ready-made builds are on the [Releases page](https://github.com/markpernotto/daily_driver/releases).
Each release lists which cities it has (the first: Bend, Oregon and Manhattan).

**Mac** (Apple silicon or Intel, macOS 11 or later): download `DailyDriver-<version>-mac.zip`,
open it, and drag Daily Driver into Applications. The app is not from the App Store, so
the first time macOS refuses to open it: open System Settings, Privacy & Security, scroll
down and press "Open Anyway". The keyboard drives (arrow keys: up for gas, down to brake); a Thrustmaster
T248 works as it comes, and any other wheel works after C (calibrate) in the menu.

**Meta Quest 3**: download the `quest-<city>.apk` for the city you want (a headset build
holds one city). Turn on Developer Mode for the headset in the Meta Horizon phone app,
then install the file with [SideQuest](https://sidequestvr.com) or `adb install`. Daily
Driver then shows under Unknown Sources in the headset's library. It needs a wheel: plug
the wheel into a Mac on the same Wi-Fi and run the relay from this repository
(`cd relay && uv run relay`, see Developer setup). A Thrustmaster T248 and TH8A shifter
work as they come; other wheels are not supported in the headset yet.

Building everything yourself instead is below; making the release files is
`game/tools/release.sh <version> <city> ...`.

## Drive it (Mac)

You need the wheel plugged in and this repository on your Mac. One command starts the
wheel reader and the game together and stops both when you close the window:

```
cd ~/Code/daily_driver && ./play.sh
```

In the menu:

| Key | Does |
| --- | --- |
| B | Drive the selected city |
| S | Pick a starting point on the city map, then drive |
| D | Drive on a flat test plane |
| 1 to 5 | Choose the vehicle: 1 sedan, 2 SUV, 3 transit van, 4 semi tractor, 5 dump truck (V cycles) |
| M | Next city |
| L | Lessons: coached drives and scored runs in this city (then press the lesson's number) |
| C | Calibrate the wheel, pedals and shifter |
| I | Show raw input values |
| Esc | Quit |

While driving, the wheel does everything. The car is an automatic: put the shifter in any
forward gear to drive or in reverse to back up. The keyboard still works for a few things:

| Key | Does |
| --- | --- |
| Esc | Pause menu: a list (arrows and Enter, or the letter keys below): keep driving, back on the road, turn around, gear (drive or reverse, for a drive without a shifter), start somewhere else, drive to a street, random destination, free drive, lessons, traffic, next vehicle where you are, next city, main menu, quit. In the headset: the wheel's menu or view button opens it, the indicator buttons move, the horn chooses |
| N | Pick a destination on the city map (X in the pause menu picks one at random) |
| G | Pick a new starting point on the city map and move the car there |
| F | Free drive: drop the destination and the directions |
| L | In the pause menu: pick a lesson for this city |
| T / Y / H | In the pause menu: traffic density (off, light, normal, heavy), driver skill (all careful, a few erratic, many erratic), and whether cars are solid or you can drive through them |
| R | Put the car back on the nearest road |
| V | Switch between the driver's seat and a chase view |

On the map: drag to pan, scroll to zoom, click a road to choose it. Arrow keys pan,
plus and minus zoom, Enter chooses the crosshair, Esc cancels. Press T to type a street
name and the map jumps there.

What you see: your speed and the speed limit sign top right (your speed turns red when
you're over), the street you're on top left, and a map in the corner. You start in free
drive with no destination. Press N to pick one on the map; then the next turn shows top
left, the route is blue on the corner map, the destination green, and directions are
spoken. F goes back to free drive.

The first launch after a map rebuild takes about a minute while the game imports the
tiles. After that it starts in a few seconds.

## In the headset

Plug the Quest 3 into the Mac (Developer Mode on, and accept the USB debugging prompt the
headset shows) and run:

```
cd ~/Code/daily_driver
game/tools/quest.sh
```

That builds the app, installs it, starts it and shows its log. The headset goes straight
into Bend. After that first install the cable can come off: every day it is just the
wheel and shifter into the Mac (any order, any time), `cd relay && uv run relay` in a
terminal, and the headset picks the wheel up over Wi-Fi (if it does not, its Wi-Fi address
goes in `relay/config.toml` under `manual_peers`). `game/tools/quest.sh mirror` shows the
headset's view in a window on the Mac and `quest.sh shot` saves a screenshot; both need the
cable. Speed, road, the streets coming up and which side they are on, directions and the
corner map sit on a panel in the dash. The wheel's recenter button puts your head back in the seat; the
view also recenters by itself a moment after the app starts. The shifter is optional:
without it the car is an automatic in Drive. On the Mac, the game is unchanged, and the
wheel in the cockpit is drawn there only (in the headset the real one is in your hands).

## Letting other people drive

Headset plugged into the Mac with its cable, wheel plugged in, then:

```
cd ~/Code/daily_driver
game/tools/quest.sh demo
```

That starts the wheel relay, starts the game in the headset, and shows the driver's view in
a window on the Mac (Cmd+F for full screen) so everyone can watch. Close the window to stop.

Each driver starts in free drive with traffic and the traffic laws on. When the headset is
off for 20 seconds or more (the hand-over to the next person), the next person gets a fresh
start: the infraction count is cleared, traffic is back to normal and the car is back on the
town's usual street. "New driver" in the pause menu does the same on the spot. Every
driver's drive is kept as its own record (`quest.sh report` shows the latest).

To film a drive instead: `game/tools/quest.sh record` saves the view (picture only; the Quest keeps its sound to itself, so use the headset's own recorder for sound) to
`game/export/videos/`.

## Lessons

A lesson moves you to a starting point, gives you a destination through one or more
roundabouts, talks you through each one as you approach, and scores the drive: 100 to
start, points off for each infraction the rules engine catches (too fast into the
roundabout, not giving way, no signal on the way out, and the ordinary ones like speeding
or a missed stop). The report card appears when you arrive and is saved under the game's
session folder. An assessment is the same drive with no coaching and a higher pass mark.
Bend has Reed Market and 15th, and the two Colorado Avenue roundabouts in both forms;
Milton Keynes has a keep-left run along Childs Way. Lessons are data files in
`game/resources/lessons/`, so adding one is a matter of two map points and some text.

## What's done and what's next

Built and working: the map pipeline, real elevation, buildings, trees, curbs and lane
paint for Bend, Shreveport, Manhattan and Milton Keynes; five vehicle classes with their own size, seat height,
weight and gearing; wheel, pedal and shifter input over the Mac relay; turn-by-turn
navigation with voice; traffic lights; rules enforcement with fines and a session log;
other cars that obey the same rules, in four density and skill presets; roundabout lessons
and assessments with a score card.

The Quest 3 build drives Bend in the headset at 72 Hz with the HUD on the dash and the
pause menu on the wheel's buttons. Next, in order: a manual transmission mode with clutch, a
flat-screen Windows build, highway regions for long-distance driving, and scripted hazard
scenarios. The full plan and the acceptance test for each phase are in
`docs/spec.md`; the history is in `CHANGELOG.md`.

## Parts

| Folder | What | Language |
| --- | --- | --- |
| `game/` | The simulator. Godot 4 project; exports to macOS and Meta Quest 3 | GDScript |
| `pipeline/` | Turns OpenStreetMap and USGS elevation data into map tiles | Python |
| `relay/` | Reads the wheel, pedals and shifter and streams them to the game | Python |
| `docs/` | Spec, protocol notes, Quest setup | |

Godot is the game engine, installed at `/Applications/Godot.app`. `uv` runs the Python
parts. Everything runs on the Mac; the game never touches the network except to talk to
the relay on your own LAN.

## Building a city

```
cd pipeline
uv run pipeline --city bend build          # with elevation (fetches USGS data once)
uv run pipeline --city bend build --flat   # roads on a flat plane
```

Each city is one file in `pipeline/cities/`: its map projection, center, bounding box,
speed-limit defaults, spawn street, units, driving side and terrain detail. Copy
`bend.yaml`, change those, and run the build. Roads come from OpenStreetMap anywhere in
the world; elevation comes from the USGS in the US and from a WCS elevation service
elsewhere (`milton_keynes.yaml` shows the Environment Agency lidar for England). Map data is cached under `data/raw/`; generated tiles
land in `game/world/tiles/<city>/` and are not committed.

Terrain detail is two numbers in the city file: which USGS elevation product to fetch
(Bend uses the 0.5 m lidar tiles, 2.4 GB; the 10 m product is about 400 MB per cell and
the default for new cities) and the mesh spacing the game draws (Bend 5 m; `--spacing 10`
on the build command makes a lighter set for the Quest). Bridges are built from rules
rather than the survey, because lidar cannot see under a deck: every underpass gets at
least 4.6 m of headroom, and `uv run pipeline --city bend clearance` lists them all.

## Developer setup (macOS, Apple silicon)

1. `brew install --cask godot` (Godot 4.7.2). For Quest builds also install the Android
   SDK and export templates; see `docs/setup-quest.md`.
2. `cd pipeline && uv sync && uv run pytest`
3. `cd relay && uv sync && uv run relay --list` to see your devices. If it lists none, run
   `uv run relay --probe-hid` and read what it says.
4. No wheel attached? `uv run relay --fake` streams synthetic devices and the game falls
   back to the arrow keys.

Headless checks live in `game/tests/` and run with
`/Applications/Godot.app/Contents/MacOS/Godot --headless --path game -s tests/<name>.gd`.
Project conventions for contributors and for Claude are in `CLAUDE.md`.

## Licence

Code is MIT © Facet Build, LLC (see `LICENSE`). Map tiles you build with the pipeline
are derived from OpenStreetMap and fall under its licence below.

## Attribution

Map data © OpenStreetMap contributors, licensed under the
[Open Database License](https://www.openstreetmap.org/copyright). Elevation data from the
USGS 3D Elevation Program (public domain). Milton Keynes elevation: Environment Agency
LIDAR Composite DTM, Open Government Licence v3.0. No Google Maps data is used. The game
shows the map credit on the minimap, the start card and the main menu.
