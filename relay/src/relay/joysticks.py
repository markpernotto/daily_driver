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
    if sdl2.SDL_Init(sdl2.SDL_INIT_JOYSTICK | sdl2.SDL_INIT_HAPTIC) != 0:
        raise RuntimeError(sdl2.SDL_GetError().decode())


def _guid_bytes(guid: sdl2.SDL_JoystickGUID) -> bytes:
    return bytes(guid.data)


def open_all(include: list[tuple[int, int]] | None = None) -> list[Joystick]:
    """Open every joystick SDL sees, or only those whose (vendor, product) is in `include`."""
    sticks: list[Joystick] = []
    # macOS fills the device list from IOKit callbacks; give it a few pumps.
    for _ in range(20):
        sdl2.SDL_PumpEvents()
        sdl2.SDL_JoystickUpdate()
        if sdl2.SDL_NumJoysticks() > 0:
            break
        import time

        time.sleep(0.05)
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
    return "\n".join(lines) or "(no joysticks found)"
