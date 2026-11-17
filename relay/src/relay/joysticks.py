"""SDL2 joystick access. Raw values only; calibration belongs in the game."""

from __future__ import annotations

import ctypes
from dataclasses import dataclass

import sdl2

from relay.protocol import DeviceInfo, DeviceState


@dataclass
class Joystick:
    index: int
    handle: object  # SDL_Joystick*
    info: DeviceInfo


def init() -> None:
    sdl2.SDL_SetHint(sdl2.SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS, b"1")
    # SDL's MFI backend (Apple GameController framework) returns an empty joystick list on
    # macOS 26/27 and shadows the IOKit backend, so the T248 and TH8A vanish. IOKit alone
    # sees both. Found 2026-11-01; see `relay --probe-hid`.
    sdl2.SDL_SetHint(b"SDL_JOYSTICK_MFI", b"0")
    if sdl2.SDL_Init(sdl2.SDL_INIT_JOYSTICK | sdl2.SDL_INIT_HAPTIC) != 0:
        raise RuntimeError(sdl2.SDL_GetError().decode())


def _guid_bytes(guid: sdl2.SDL_JoystickGUID) -> bytes:
    return bytes(guid.data)


_last_seen = -1  # SDL's joystick count at the last open_all/rescan


def rescan(
    sticks: list[Joystick], include: list[tuple[int, int]] | None = None
) -> list[Joystick] | None:
    """Hot-plug: when SDL's device count has changed since the last scan (a shifter plugged
    in after the relay started, a wheel unplugged), close everything and open again. Returns
    the new list, or None when nothing changed. Devices are matched by the game on
    vendor/product/guid, never index, so a re-numbering is harmless once INFO goes out."""
    global _last_seen
    sdl2.SDL_PumpEvents()
    n = sdl2.SDL_NumJoysticks()
    if n == _last_seen:
        return None
    for j in sticks:
        sdl2.SDL_JoystickClose(j.handle)
    return open_all(include)


def open_all(include: list[tuple[int, int]] | None = None) -> list[Joystick]:
    """Open every joystick SDL sees, or only those whose (vendor, product) is in `include`."""
    global _last_seen
    sticks: list[Joystick] = []
    # macOS fills the device list from IOKit callbacks; give it a few pumps (up to ~3 s).
    for _ in range(60):
        sdl2.SDL_PumpEvents()
        sdl2.SDL_JoystickUpdate()
        if sdl2.SDL_NumJoysticks() > 0:
            break
        import time

        time.sleep(0.05)
    _last_seen = sdl2.SDL_NumJoysticks()
    for i in range(sdl2.SDL_NumJoysticks()):
        h = sdl2.SDL_JoystickOpen(i)
        if not h:
            continue
        vendor = sdl2.SDL_JoystickGetVendor(h)
        product = sdl2.SDL_JoystickGetProduct(h)
        if include and (vendor, product) not in include:
            sdl2.SDL_JoystickClose(h)
            continue
        name_ptr = sdl2.SDL_JoystickName(h)
        name = (
            ctypes.cast(name_ptr, ctypes.c_char_p).value.decode(errors="replace")
            if name_ptr
            else ""
        )
        info = DeviceInfo(
            index=len(sticks),
            vendor=vendor,
            product=product,
            guid=_guid_bytes(sdl2.SDL_JoystickGetGUID(h)),
            n_axes=sdl2.SDL_JoystickNumAxes(h),
            n_buttons=sdl2.SDL_JoystickNumButtons(h),
            n_hats=sdl2.SDL_JoystickNumHats(h),
            name=name,
        )
        sticks.append(Joystick(len(sticks), h, info))
    return sticks


class FakeJoystick:
    """Synthetic devices shaped like the T248 and TH8A, for dev and tests without the rig."""

    def __init__(self, index: int, info: DeviceInfo):
        self.index = index
        self.info = info

    def read(self) -> DeviceState:
        import math
        import time

        t = time.monotonic()
        axes = [math.sin(t + a) for a in range(self.info.n_axes)]
        hot = int(t * 2) % max(1, self.info.n_buttons)
        buttons = [b == hot for b in range(self.info.n_buttons)]
        hats = [1 << (int(t) % 4) for _ in range(self.info.n_hats)]
        return DeviceState(self.index, axes, buttons, hats)


def fake_set() -> list[FakeJoystick]:
    return [
        FakeJoystick(
            0,
            DeviceInfo(
                0, 0x044F, 0xB696, bytes(range(16)), 11, 26, 1, "Fake Thrustmaster Advance Racer"
            ),
        ),
        FakeJoystick(
            1,
            DeviceInfo(
                1, 0x044F, 0xB660, bytes(range(16, 32)), 2, 10, 0, "Fake T500 RS Gear Shift"
            ),
        ),
    ]


def read_state(j: Joystick | FakeJoystick) -> DeviceState:
    if isinstance(j, FakeJoystick):
        return j.read()
    h = j.handle
    axes = [sdl2.SDL_JoystickGetAxis(h, a) / 32767.0 for a in range(j.info.n_axes)]
    buttons = [bool(sdl2.SDL_JoystickGetButton(h, b)) for b in range(j.info.n_buttons)]
    hats = [int(sdl2.SDL_JoystickGetHat(h, k)) for k in range(j.info.n_hats)]
    return DeviceState(j.index, [max(-1.0, min(1.0, a)) for a in axes], buttons, hats)


def pump() -> None:
    sdl2.SDL_JoystickUpdate()


def describe(sticks: list[Joystick]) -> str:
    lines = []
    for j in sticks:
        i = j.info
        lines.append(
            f"[{i.index}] {i.name}  vid:pid {i.vendor:04x}:{i.product:04x}  "
            f"axes {i.n_axes} buttons {i.n_buttons} hats {i.n_hats}"
        )
    if lines:
        return "\n".join(lines)
    return (
        "(no joysticks found)\n"
        "  Run `uv run relay --probe-hid` to ask IOKit directly. If it lists the wheel, SDL's\n"
        "  backend selection is at fault (we disable SDL_JOYSTICK_MFI for that reason). If it\n"
        "  reports kIOReturnNotPermitted, grant your terminal Input Monitoring in System\n"
        "  Settings > Privacy & Security. Quit any browser tab holding the wheel (WebUSB)."
    )
