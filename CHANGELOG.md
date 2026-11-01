# Changelog

## Phase 0 — Hardware smoke test (in progress, started 2026-10-31)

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

## Phase 1 — Drive on a flat plane (in progress, started 2026-11-01)

- Input layer: InputProfile JSON, LocalJoypadSource, RelaySource, DriverInput with keyboard
  fallback and dead-man; guided calibration scene; menu. Headless test over the fake relay.
- Car: CarSpec resource, Drivetrain (engine rpm, clutch engagement, automatic shifting),
  CarController on VehicleBody3D, chase/cockpit cameras, HUD, flat marker plane. Headless
  drive test passes (accelerate, brake, steer left, reverse). Not yet driven with the real wheel.

Still to do for Phase 0 (needs the rig and the headset): record real T248/TH8A axis and button
indices, Quest export with the OpenXR Vendors plugin, latency check, direct USB-C retest.

Hardware findings so far are recorded in `CLAUDE.md` and `docs/spec.md`.
