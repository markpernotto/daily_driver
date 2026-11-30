class_name XrConfig
extends Resource
## Tunables for the VR rig (resources/xr.tres). Cockpit geometry (wheel, dash) is per vehicle
## in CarSpec; this is what applies to every car.

## Asked of the headset when the session begins, when it offers that rate.
@export var target_refresh_rate: float = 90.0
## Shadows cost more than the Quest's GPU has to spare; the rig turns the sun's off unless this is on.
@export var shadows: bool = false
## Pixel size of the dash panel's render target. The HUD was laid out for 1600x900; the
## panel keeps that aspect roughly and the quad in the cockpit takes its size from the CarSpec.
@export var dash_pixels: Vector2i = Vector2i(1400, 700)
## Show the cockpit steering wheel in the headset. Off by default: the real wheel is in the
## driver's hands and a virtual one that does not sit exactly on it reads as clutter (and
## hides the bottom of the dash). The flat screen always shows it.
@export var show_steering_wheel: bool = false
## Corner map size on the dash panel, in panel pixels (the flat HUD uses 240).
@export var minimap_px: int = 400
## Font size of the HUD's small numbers (gear, rpm, pedals) on the dash; the flat screen's
## 14 px cannot be read from the driver's seat.
@export var small_font_px: int = 22
## Seconds after the XR session begins before the first automatic recenter (tracking settles).
@export var recenter_after_s: float = 1.5
## How often to print the frame rate to the log (adb logcat -s godot). 0 disables.
@export var fps_log_interval_s: float = 10.0
## A frame that takes at least this long counts as a stall in that log line (the headset
## shows a frozen then blank view when the app stops delivering frames).
@export var stall_ms: int = 50
## Headset off for at least this long, then on again: a new driver (fresh drive, infraction
## count cleared, own drive record). Short lifts to talk stay under it. 0 turns it off.
@export var new_driver_off_s: float = 20.0
