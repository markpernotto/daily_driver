"""Guided terminal calibration: `uv run relay --capture`.

Walks the user through each control, detects which raw axis or button moved, and writes an
input profile (docs/input-profile.md) plus a human-readable summary. Dev tool; the game's
calibration screen does the same job in VR.
"""

from __future__ import annotations

import json
import sys
import threading
import time
from datetime import date
from pathlib import Path

from relay import joysticks
from relay.protocol import DeviceState

AXIS_STEPS = [
    ("steering", "Turn the wheel fully LEFT, then fully RIGHT, then back to center."),
    ("throttle", "Press the THROTTLE all the way down, then release."),
    ("brake", "Press the BRAKE all the way down, then release."),
    ("clutch", "Press the CLUTCH all the way down, then release."),
]
BUTTON_STEPS = [
    ("gear_1", "Shift into 1st gear and hold it."),
    ("gear_2", "Shift into 2nd gear and hold it."),
    ("gear_3", "Shift into 3rd gear and hold it."),
    ("gear_4", "Shift into 4th gear and hold it."),
    ("gear_5", "Shift into 5th gear and hold it."),
    ("gear_6", "Shift into 6th gear and hold it."),
    ("gear_r", "Shift into REVERSE and hold it."),
    ("indicator_left", "Press the wheel button you want for LEFT indicator."),
    ("indicator_right", "Press the wheel button you want for RIGHT indicator."),
    ("recenter_view", "Press the wheel button you want for RECENTER VR VIEW."),
    ("reset_car", "Press the wheel button you want for RESET CAR."),
    ("camera_toggle", "Press the wheel button you want for CAMERA TOGGLE."),
    ("horn", "Press the wheel button you want for HORN (or Enter to skip)."),
]
MIN_AXIS_TRAVEL = 0.3
STEP_SECONDS = 6.0


def _dev_key(j) -> str:
    return f"{j.info.vendor:04x}:{j.info.product:04x}"


def _read_all(sticks) -> list[DeviceState]:
    joysticks.pump()
    return [joysticks.read_state(j) for j in sticks]


def _wait_enter(flag: threading.Event) -> None:
    try:
        sys.stdin.readline()
    finally:
        flag.set()


def _sample(sticks, seconds: float):
    """Sample all devices at ~200 Hz for `seconds` or until Enter. Returns list of frames."""
    done = threading.Event()
    threading.Thread(target=_wait_enter, args=(done,), daemon=True).start()
    frames = []
    end = time.perf_counter() + seconds
    while time.perf_counter() < end and not done.is_set():
        frames.append(_read_all(sticks))
        time.sleep(0.005)
    return frames


def _axis_step(sticks, name: str, prompt: str, rest: list[DeviceState]) -> dict | None:
    print(f"\n[{name}] {prompt}\n   You have {STEP_SECONDS:.0f} s (or press Enter when done)...")
    frames = _sample(sticks, STEP_SECONDS)
    best = None
    for d, j in enumerate(sticks):
        for a in range(j.info.n_axes):
            vals = [f[d].axes[a] for f in frames]
            lo, hi = min(vals), max(vals)
            travel = hi - lo
            if travel >= MIN_AXIS_TRAVEL and (best is None or travel > best[0]):
                best = (travel, d, a, lo, hi)
    if best is None:
        print("   nothing moved far enough; skipped")
        return None
    travel, d, a, lo, hi = best
    r = rest[d].axes[a]
    print(f"   → {_dev_key(sticks[d])} axis {a}: rest {r:+.3f} min {lo:+.3f} max {hi:+.3f}")
    return {
        "device": _dev_key(sticks[d]),
        "index": a,
        "rest": round(r, 4),
        "min": round(lo, 4),
        "max": round(hi, 4),
        "deadzone": 0.01 if name == "steering" else 0.03,
    }


def _button_step(sticks, name: str, prompt: str, rest: list[DeviceState]) -> dict | None:
    print(f"\n[{name}] {prompt}")
    done = threading.Event()
    threading.Thread(target=_wait_enter, args=(done,), daemon=True).start()
    end = time.perf_counter() + 15.0
    while time.perf_counter() < end and not done.is_set():
        now = _read_all(sticks)
        for d, j in enumerate(sticks):
            for b in range(j.info.n_buttons):
                if now[d].buttons[b] and not rest[d].buttons[b]:
                    print(f"   → {_dev_key(j)} button {b}")
                    return {"device": _dev_key(j), "index": b}
            for h in range(j.info.n_hats):
                if now[d].hats[h] != rest[d].hats[h]:
                    print(f"   → {_dev_key(j)} hat {h} value {now[d].hats[h]}")
                    return {"device": _dev_key(j), "hat": h, "value": now[d].hats[h]}
        time.sleep(0.005)
    print("   skipped")
    return None


def run(out_dir: Path, steering_range_deg: int = 900) -> int:
    joysticks.init()
    sticks = joysticks.open_all()
    print(joysticks.describe(sticks))
    if not sticks:
        print("No joysticks found.", file=sys.stderr)
        return 2
    print("\nHands off everything, shifter in neutral. Capturing rest values in 2 s...")
    time.sleep(2.0)
    rest = _read_all(sticks)
    for d, j in enumerate(sticks):
        print(
            f"   rest {_dev_key(j)}: "
            + " ".join(f"a{i}={v:+.2f}" for i, v in enumerate(rest[d].axes))
        )
    profile = {
        "version": 1,
        "steering_range_deg": steering_range_deg,
        "devices": {
            _dev_key(j): {
                "name": j.info.name,
                "axes": j.info.n_axes,
                "buttons": j.info.n_buttons,
                "hats": j.info.n_hats,
            }
            for j in sticks
        },
        "axes": {},
        "buttons": {},
        "rest_raw": {
            _dev_key(j): [round(v, 4) for v in rest[d].axes] for d, j in enumerate(sticks)
        },
    }
    for name, prompt in AXIS_STEPS:
        r = _axis_step(sticks, name, prompt, rest)
        if r:
            profile["axes"][name] = r
    for name, prompt in BUTTON_STEPS:
        input("   (release everything, then press Enter to arm the next step)")
        rest = _read_all(sticks)
        r = _button_step(sticks, name, prompt, rest)
        if r:
            profile["buttons"][name] = r
    out_dir.mkdir(parents=True, exist_ok=True)
    out = out_dir / f"{date.today().isoformat()}.json"
    out.write_text(json.dumps(profile, indent=2))
    print(f"\nSaved {out}")
    print("\nSUMMARY")
    for k, v in profile["axes"].items():
        rng = f"[{v['min']:+.2f}, {v['max']:+.2f}]"
        print(f"  {k:16s} {v['device']} axis {v['index']}  rest {v['rest']:+.2f}  {rng}")
    for k, v in profile["buttons"].items():
        what = f"button {v['index']}" if "index" in v else f"hat {v['hat']}={v['value']}"
        print(f"  {k:16s} {v['device']} {what}")
    return 0
