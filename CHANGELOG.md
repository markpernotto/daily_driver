# Changelog

## Phase 0 — Hardware smoke test (in progress, started 2026-10-31)

- Repo scaffold: pipeline, relay, Godot project, docs.
- Relay protocol defined (`docs/relay-protocol.md`) with a shared Python encoder/decoder and tests.
- Godot input debug scene showing every joypad's name, axes and buttons live, plus relay packets.
- Minimal OpenXR floor-and-cube scene for the Quest, selected by the `android` feature tag.
- Pipeline foundations: config, UTM projection, road width rules, tiling, with unit tests.

Hardware findings so far are recorded in `CLAUDE.md` and `docs/spec.md`.
