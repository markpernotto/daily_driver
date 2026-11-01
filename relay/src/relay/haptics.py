"""`uv run relay --haptic-test`: can SDL drive the wheel's motor on macOS?"""

from __future__ import annotations

import ctypes
import time

import sdl2

from relay import joysticks

EFFECT_NAMES = {
    "constant": sdl2.SDL_HAPTIC_CONSTANT,
    "sine": sdl2.SDL_HAPTIC_SINE,
    "spring": sdl2.SDL_HAPTIC_SPRING,
    "damper": sdl2.SDL_HAPTIC_DAMPER,
    "friction": sdl2.SDL_HAPTIC_FRICTION,
    "ramp": sdl2.SDL_HAPTIC_RAMP,
    "autocenter": sdl2.SDL_HAPTIC_AUTOCENTER,
    "gain": sdl2.SDL_HAPTIC_GAIN,
}


def run() -> int:
    joysticks.init()
    sticks = joysticks.open_all()
    print(joysticks.describe(sticks))
    found = False
    for j in sticks:
        is_h = bool(sdl2.SDL_JoystickIsHaptic(j.handle))
        print(
            f"\n[{j.index}] {j.info.name}: SDL_JoystickIsHaptic={is_h} "
            f"rumble={bool(sdl2.SDL_JoystickHasRumble(j.handle))}"
        )
        if not is_h:
            continue
        h = sdl2.SDL_HapticOpenFromJoystick(j.handle)
        if not h:
            print("   open failed:", sdl2.SDL_GetError().decode())
            continue
        found = True
        q = sdl2.SDL_HapticQuery(h)
        print(
            "   supports:",
            [n for n, k in EFFECT_NAMES.items() if q & k],
            "axes",
            sdl2.SDL_HapticNumAxes(h),
            "effect slots",
            sdl2.SDL_HapticNumEffects(h),
        )
        if q & sdl2.SDL_HAPTIC_AUTOCENTER:
            print("   autocenter 0% for 2 s (wheel should go loose)...")
            sdl2.SDL_HapticSetAutocenter(h, 0)
            time.sleep(2.0)
            print("   autocenter 100% (wheel should stiffen)...")
            sdl2.SDL_HapticSetAutocenter(h, 100)
            time.sleep(1.0)
        if q & sdl2.SDL_HAPTIC_CONSTANT:
            eff = sdl2.SDL_HapticEffect()
            eff.type = sdl2.SDL_HAPTIC_CONSTANT
            eff.constant.direction.type = sdl2.SDL_HAPTIC_CARTESIAN
            eff.constant.direction.dir[0] = 1
            eff.constant.length = 1000
            eff.constant.level = 12000
            eid = sdl2.SDL_HapticNewEffect(h, ctypes.byref(eff))
            if eid < 0:
                print("   constant effect failed:", sdl2.SDL_GetError().decode())
            else:
                print("   constant force one way for 1 s...")
                sdl2.SDL_HapticRunEffect(h, eid, 1)
                time.sleep(1.2)
                eff.constant.direction.dir[0] = -1
                sdl2.SDL_HapticUpdateEffect(h, eid, ctypes.byref(eff))
                print("   ...and the other way for 1 s")
                sdl2.SDL_HapticRunEffect(h, eid, 1)
                time.sleep(1.2)
                sdl2.SDL_HapticDestroyEffect(h, eid)
        sdl2.SDL_HapticClose(h)
    if not found:
        print(
            "\nRESULT: SDL cannot drive any haptic device here. Force feedback on macOS is a "
            "no-go via SDL2; the wheel's own centering spring still works."
        )
    else:
        print(
            "\nRESULT: haptic device opened. Did the wheel go loose, stiffen, then push each way?"
        )
    return 0
