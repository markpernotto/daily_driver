"""Guided terminal calibration: `uv run relay --capture [--fake]`.

One control at a time, no timers. Each step watches the devices until you press Enter to
accept what it detected, `r` to retry, `s` to skip, `b` to go back, or `q` to save and quit.
Progress is saved after every accepted step and picked up again on the next run. Writes an
input profile (docs/input-profile.md); the game's calibration screen does the same job in VR.
"""

from __future__ import annotations

import json
import queue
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
    ("gear_7", "Shift into 7th gear and hold it (s to skip on a 6-speed shifter)."),
    ("gear_r", "Shift into REVERSE and hold it."),
    ("indicator_left", "Press the wheel button you want for LEFT indicator."),
    ("indicator_right", "Press the wheel button you want for RIGHT indicator."),
    ("recenter_view", "Press the wheel button you want for RECENTER VR VIEW."),
    ("reset_car", "Press the wheel button you want for RESET CAR."),
    ("camera_toggle", "Press the wheel button you want for CAMERA TOGGLE."),
    ("horn", "Press the wheel button you want for HORN."),
]
STEPS = [(n, p, "axis") for n, p in AXIS_STEPS] + [(n, p, "button") for n, p in BUTTON_STEPS]
MIN_AXIS_TRAVEL = 0.3
KEYS = "Enter = accept   r = retry   s = skip   b = back   q = save and quit"


def _dev_key(j) -> str:
    return f"{j.info.vendor:04x}:{j.info.product:04x}"


def _read_all(sticks) -> list[DeviceState]:
    joysticks.pump()
    return [joysticks.read_state(j) for j in sticks]


class _Keys:
    """Lines typed on stdin, delivered without blocking the sampling loop."""

    def __init__(self) -> None:
        self.q: queue.Queue[str | None] = queue.Queue()
        threading.Thread(target=self._reader, daemon=True).start()

    def _reader(self) -> None:
        for line in sys.stdin:
            self.q.put(line.strip().lower() or "enter")
        self.q.put(None)  # stdin closed

    def poll(self) -> str | None:
        """A typed line ("enter" for a bare Enter), None when stdin closed, "" when nothing."""
        try:
            return self.q.get_nowait()
        except queue.Empty:
            return ""


def _status(line: str) -> None:
    sys.stdout.write("\r" + line[:110].ljust(110))
    sys.stdout.flush()


def _describe(b: dict | None) -> str:
    if not b:
        return "nothing detected yet"
    if "min" in b:
        rng = f"[{b['min']:+.2f}, {b['max']:+.2f}]"
        return f"{b['device']} axis {b['index']}  rest {b['rest']:+.2f}  {rng}"
    if "hat" in b:
        return f"{b['device']} hat {b['hat']} = {b['value']}"
    return f"{b['device']} button {b['index']}"


class _AxisWatch:
    def __init__(self, sticks, rest, name) -> None:
        self.sticks, self.rest, self.name = sticks, rest, name
        self.reset()

    def reset(self) -> None:
        self.lo = [list(r.axes) for r in self.rest]
        self.hi = [list(r.axes) for r in self.rest]

    def feed(self, now: list[DeviceState]) -> None:
        for d, st in enumerate(now):
            for a, v in enumerate(st.axes):
                self.lo[d][a] = min(self.lo[d][a], v)
                self.hi[d][a] = max(self.hi[d][a], v)

    def best(self) -> dict | None:
        found = None
        for d, j in enumerate(self.sticks):
            for a in range(j.info.n_axes):
                travel = self.hi[d][a] - self.lo[d][a]
                if travel >= MIN_AXIS_TRAVEL and (found is None or travel > found[0]):
                    found = (travel, d, a)
        if found is None:
            return None
        _, d, a = found
        return {
            "device": _dev_key(self.sticks[d]),
            "index": a,
            "rest": round(self.rest[d].axes[a], 4),
            "min": round(self.lo[d][a], 4),
            "max": round(self.hi[d][a], 4),
            "deadzone": 0.01 if self.name == "steering" else 0.03,
        }


class _ButtonWatch:
    def __init__(self, sticks, rest, name) -> None:
        self.sticks, self.rest, self.name = sticks, rest, name
        self.reset()

    def reset(self) -> None:
        self.last: dict | None = None

    def feed(self, now: list[DeviceState]) -> None:
        for d, j in enumerate(self.sticks):
            for b in range(j.info.n_buttons):
                if now[d].buttons[b] and not self.rest[d].buttons[b]:
                    self.last = {"device": _dev_key(j), "index": b}
            for h in range(j.info.n_hats):
                if now[d].hats[h] != self.rest[d].hats[h]:
                    self.last = {"device": _dev_key(j), "hat": h, "value": now[d].hats[h]}

    def best(self) -> dict | None:
        return self.last


def _capture_rest(sticks) -> list[DeviceState]:
    frames = []
    for _ in range(100):
        frames.append(_read_all(sticks))
        time.sleep(0.005)
    # Median-ish: the last frame is fine for buttons; average axes.
    rest = frames[-1]
    for d in range(len(sticks)):
        n = len(frames)
        rest[d].axes[:] = [sum(f[d].axes[a] for f in frames) / n for a in range(len(rest[d].axes))]
    return rest


def _save(profile: dict, out: Path) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(profile, indent=2))


def _summary(profile: dict) -> None:
    print("\nSUMMARY")
    for name, _, kind in STEPS:
        b = profile["axes" if kind == "axis" else "buttons"].get(name)
        print(f"  {name:16s} {_describe(b) if b else '-'}")


def _load_previous(out_dir: Path) -> tuple[dict, Path] | None:
    files = sorted(out_dir.glob("*.json")) if out_dir.exists() else []
    if not files:
        return None
    path = files[-1]
    try:
        return json.loads(path.read_text()), path
    except (OSError, ValueError):
        return None


def run(out_dir: Path, steering_range_deg: int = 900, fake: bool = False) -> int:
    if fake:
        sticks = joysticks.fake_set()
    else:
        joysticks.init()
        sticks = joysticks.open_all()
    print(joysticks.describe(sticks))
    if not sticks:
        print("No joysticks found.", file=sys.stderr)
        return 2
    out = out_dir / f"{date.today().isoformat()}.json"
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
        "rest_raw": {},
    }
    prev = _load_previous(out_dir)
    if prev:
        old, path = prev
        done = len(old.get("axes", {})) + len(old.get("buttons", {}))
        print(f"\nPrevious capture {path.name} has {done} of {len(STEPS)} controls.")
        print("   Enter = continue it (you can redo any step)   n = start fresh")
        ans = sys.stdin.readline().strip().lower()
        if ans != "n":
            profile["axes"] = dict(old.get("axes", {}))
            profile["buttons"] = dict(old.get("buttons", {}))
            out = path

    print("\nHands off everything, shifter in neutral, then press Enter to record rest values.")
    sys.stdin.readline()
    rest = _capture_rest(sticks)
    profile["rest_raw"] = {
        _dev_key(j): [round(v, 4) for v in rest[d].axes] for d, j in enumerate(sticks)
    }
    for d, j in enumerate(sticks):
        print(
            f"   rest {_dev_key(j)}: "
            + " ".join(f"a{i}={v:+.2f}" for i, v in enumerate(rest[d].axes))
        )
    print(f"\nSaving to {out} after every step.\n{KEYS}")
    keys = _Keys()  # started only now so it cannot eat the prompts above

    i = 0
    try:
        while i < len(STEPS):
            name, prompt, kind = STEPS[i]
            table = profile["axes" if kind == "axis" else "buttons"]
            have = table.get(name)
            print(f"\n[{i + 1}/{len(STEPS)}] {name}: {prompt}")
            if have:
                print(f"   already captured: {_describe(have)}   (Enter keeps it)")
            rest = _capture_rest(sticks) if kind == "button" else rest
            watch = (
                _AxisWatch(sticks, rest, name)
                if kind == "axis"
                else _ButtonWatch(sticks, rest, name)
            )
            step = None
            while step is None:
                watch.feed(_read_all(sticks))
                _status(f"   watching: {_describe(watch.best())}")
                key = keys.poll()
                if key == "":
                    time.sleep(0.01)
                    continue
                print()
                if key is None or key == "q":
                    _save(profile, out)
                    print(f"Saved {out}")
                    _summary(profile)
                    return 0
                if key == "r":
                    watch.reset()
                    print("   retry: move it again")
                elif key == "s":
                    step = "skip"
                elif key == "b":
                    step = "back"
                elif key == "enter":
                    step = "accept"
                else:
                    print(f"   ? {KEYS}")
            if step == "back":
                i = max(0, i - 1)
                continue
            if step == "accept":
                b = watch.best()
                if b:
                    table[name] = b
                    print(f"   ✓ {name} = {_describe(b)}")
                elif have:
                    print(f"   ✓ {name} kept: {_describe(have)}")
                else:
                    print("   nothing detected; move the control, or s to skip")
                    continue
            else:
                print("   skipped")
            _save(profile, out)
            i += 1
    except KeyboardInterrupt:
        print()
    _save(profile, out)
    print(f"\nSaved {out}")
    _summary(profile)
    return 0
