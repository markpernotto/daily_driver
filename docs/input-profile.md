# Input profile format v1

Saved by the game's calibration screen to `user://input_profile.json`, and by the dev tool
`uv run relay --capture` to `relay/captures/<date>.json`. Same shape, so a terminal capture can
be copied into the game's user folder as a starting profile.

```json
{
  "version": 1,
  "steering_range_deg": 900,
  "devices": {
    "044f:b696": {"name": "Thrustmaster Advance Racer", "axes": 11, "buttons": 26, "hats": 1},
    "044f:b660": {"name": "T500 RS Gear Shift", "axes": 2, "buttons": 10, "hats": 0}
  },
  "axes": {
    "steering": {"device": "044f:b696", "index": 0, "rest": 0.0, "min": -1.0, "max": 1.0, "deadzone": 0.01},
    "throttle": {"device": "044f:b696", "index": 2, "rest": 1.0, "min": -1.0, "max": 1.0, "deadzone": 0.03},
    "brake":    {"device": "044f:b696", "index": 5, "rest": 1.0, "min": -1.0, "max": 1.0, "deadzone": 0.03},
    "clutch":   {"device": "044f:b696", "index": 6, "rest": 1.0, "min": -1.0, "max": 1.0, "deadzone": 0.03}
  },
  "buttons": {
    "gear_1": {"device": "044f:b660", "index": 0},
    "gear_r": {"device": "044f:b660", "index": 7},
    "indicator_left": {"device": "044f:b696", "index": 4}
  }
}
```

Devices are keyed by `vendor:product` hex, never by SDL or Godot device index.

Normalization (done in the game, `InputProfile.gd`):

- **Steering**: `norm = clamp((raw - rest) / (half_range), -1, 1)` with `half_range =
  max(max - rest, rest - min)`. Steering angle in degrees = `norm × steering_range_deg / 2`.
- **Pedals**: `far` is whichever of `min`/`max` is farther from `rest`;
  `norm = clamp((raw - rest) / (far - rest), 0, 1)`, then zero below `deadzone`. This handles
  inverted pedals (rest at +1, pressed toward −1) with no separate flag.
- **Buttons**: pressed is pressed. Gear = the single pressed gear button; none = neutral. A gear
  above the vehicle's top ratio behaves as top gear (7th on a 6-speed is 6th).

Binding names the game understands:
`steering throttle brake clutch` (axes);
`gear_1 … gear_7 gear_r indicator_left indicator_right recenter_view reset_car camera_toggle
horn menu` (buttons). Unbound names are simply inactive.
