# Bend Drive Sim

A low-poly driving sim of the real street network of Bend, Oregon (and any other city with a
config file; Shreveport, Louisiana is the second). Drive a sedan, SUV, transit van, semi
tractor or dump truck from the driver's seat with a physical wheel, pedals and H-shifter, on a
monitor or seated in a Meta Quest 3.

Flat-shaded roads, terrain and box buildings on purpose. The value is the real road layout
and elevation plus real controls.

## Parts

| Folder | What | Run |
| --- | --- | --- |
| `pipeline/` | Builds a city from OpenStreetMap + USGS 3DEP into glTF tiles | `cd pipeline && uv run pipeline --city bend build` |
| `relay/` | Streams wheel/pedal/shifter state from the Mac to the Quest over UDP | `cd relay && uv run relay` |
| `game/` | Godot 4 project, exports to Quest (Android/OpenXR) and macOS | open in Godot |

## Setup (macOS, Apple silicon)

1. `brew install --cask godot` (Godot 4.7.2 at time of writing). For Quest builds also install the Android
   SDK and export templates; see `docs/setup-quest.md`.
2. `brew install sdl2` (already present if you have it).
3. `cd pipeline && uv sync && uv run pytest`
4. `cd relay && uv sync && uv run relay --list` to see your devices.
5. No rig attached? `uv run relay --fake` streams synthetic devices. Check the Godot side with
   `godot --headless --path game -s tests/relay_smoke.gd` (prints PASS).

## Attribution

Map data © OpenStreetMap contributors, licensed under the
[Open Database License](https://www.openstreetmap.org/copyright). Elevation data from the
USGS 3D Elevation Program (public domain). No Google Maps data is used.

## Status

Phases 0 through 2 are built and pass headless tests, with five vehicle classes and two cities
(Bend, Shreveport); none has been driven with the real wheel yet. See `CHANGELOG.md`.
