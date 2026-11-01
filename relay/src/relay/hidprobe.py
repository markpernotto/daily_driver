"""`relay --probe-hid`: ask IOKit directly what it will show this process, bypassing SDL.

Prints the IOHIDManager open result and every HID device it enumerates, so a permission
problem (kIOReturnNotPermitted, 0xe00002e2) is visible as such instead of as an empty list.
"""

from __future__ import annotations

import ctypes
import ctypes.util

K_IO_RETURN_NOT_PERMITTED = 0xE00002E2
K_CF_STRING_ENCODING_UTF8 = 0x08000100
K_CF_NUMBER_SINT32 = 3

cf = ctypes.cdll.LoadLibrary(ctypes.util.find_library("CoreFoundation"))
iokit = ctypes.cdll.LoadLibrary(ctypes.util.find_library("IOKit"))

cf.CFStringCreateWithCString.restype = ctypes.c_void_p
cf.CFStringCreateWithCString.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_uint32]
cf.CFStringGetCString.restype = ctypes.c_bool
cf.CFStringGetCString.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_long, ctypes.c_uint32]
cf.CFSetGetCount.restype = ctypes.c_long
cf.CFSetGetCount.argtypes = [ctypes.c_void_p]
cf.CFSetGetValues.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_void_p)]
cf.CFNumberGetValue.restype = ctypes.c_bool
cf.CFNumberGetValue.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
cf.CFDictionaryCreateMutable.restype = ctypes.c_void_p
cf.CFDictionaryCreateMutable.argtypes = [
    ctypes.c_void_p,
    ctypes.c_long,
    ctypes.c_void_p,
    ctypes.c_void_p,
]
cf.CFDictionarySetValue.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p]
cf.CFNumberCreate.restype = ctypes.c_void_p
cf.CFNumberCreate.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
cf.CFArrayCreate.restype = ctypes.c_void_p
cf.CFArrayCreate.argtypes = [
    ctypes.c_void_p,
    ctypes.POINTER(ctypes.c_void_p),
    ctypes.c_long,
    ctypes.c_void_p,
]
iokit.IOHIDManagerSetDeviceMatchingMultiple.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
cf.CFGetTypeID.restype = ctypes.c_ulong
cf.CFGetTypeID.argtypes = [ctypes.c_void_p]
cf.CFStringGetTypeID.restype = ctypes.c_ulong
cf.CFNumberGetTypeID.restype = ctypes.c_ulong
iokit.IOHIDManagerCreate.restype = ctypes.c_void_p
iokit.IOHIDManagerCreate.argtypes = [ctypes.c_void_p, ctypes.c_uint32]
iokit.IOHIDManagerSetDeviceMatching.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
iokit.IOHIDManagerOpen.restype = ctypes.c_int
iokit.IOHIDManagerOpen.argtypes = [ctypes.c_void_p, ctypes.c_uint32]
iokit.IOHIDManagerCopyDevices.restype = ctypes.c_void_p
iokit.IOHIDManagerCopyDevices.argtypes = [ctypes.c_void_p]
iokit.IOHIDDeviceGetProperty.restype = ctypes.c_void_p
iokit.IOHIDDeviceGetProperty.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
iokit.IOHIDDeviceOpen.restype = ctypes.c_int
iokit.IOHIDDeviceOpen.argtypes = [ctypes.c_void_p, ctypes.c_uint32]
iokit.IOHIDDeviceClose.restype = ctypes.c_int
iokit.IOHIDDeviceClose.argtypes = [ctypes.c_void_p, ctypes.c_uint32]


def _cfstr(s: str):
    return cf.CFStringCreateWithCString(None, s.encode(), K_CF_STRING_ENCODING_UTF8)


def _prop(dev, key: str):
    v = iokit.IOHIDDeviceGetProperty(dev, _cfstr(key))
    if not v:
        return None
    tid = cf.CFGetTypeID(v)
    if tid == cf.CFStringGetTypeID():
        buf = ctypes.create_string_buffer(256)
        ok = cf.CFStringGetCString(v, buf, 256, K_CF_STRING_ENCODING_UTF8)
        return buf.value.decode(errors="replace") if ok else "?"
    if tid == cf.CFNumberGetTypeID():
        n = ctypes.c_int32()
        cf.CFNumberGetValue(v, K_CF_NUMBER_SINT32, ctypes.byref(n))
        return n.value
    return "?"


def _ioreturn(code: int) -> str:
    code &= 0xFFFFFFFF
    if code == 0:
        return "ok"
    if code == K_IO_RETURN_NOT_PERMITTED:
        return f"kIOReturnNotPermitted (0x{code:08x}): this app lacks Input Monitoring permission"
    return f"IOReturn 0x{code:08x}"


def _cfnum(v: int):
    n = ctypes.c_int32(v)
    return cf.CFNumberCreate(None, K_CF_NUMBER_SINT32, ctypes.byref(n))


def _joystick_matching():
    """Same usage pairs SDL asks for: Generic Desktop joystick, gamepad, multi-axis."""
    dicts = []
    for usage in (4, 5, 8):
        d = cf.CFDictionaryCreateMutable(None, 0, None, None)
        cf.CFDictionarySetValue(d, _cfstr("DeviceUsagePage"), _cfnum(1))
        cf.CFDictionarySetValue(d, _cfstr("DeviceUsage"), _cfnum(usage))
        dicts.append(d)
    arr = (ctypes.c_void_p * len(dicts))(*dicts)
    return cf.CFArrayCreate(None, arr, len(dicts), None)


def run() -> int:
    # 1. Joystick-only matching, as SDL does. If this open fails, SDL gives up silently.
    joy = iokit.IOHIDManagerCreate(None, 0)
    iokit.IOHIDManagerSetDeviceMatchingMultiple(joy, _joystick_matching())
    rc = iokit.IOHIDManagerOpen(joy, 0)
    print("IOHIDManagerOpen (joystick matching, SDL's way):", _ioreturn(rc))
    jd = iokit.IOHIDManagerCopyDevices(joy)
    print(f"  joystick-class devices matched: {cf.CFSetGetCount(jd) if jd else 0}")
    # 2. Everything, to see what the OS shows this process at all.
    mgr = iokit.IOHIDManagerCreate(None, 0)
    iokit.IOHIDManagerSetDeviceMatching(mgr, None)  # every HID device
    print("IOHIDManagerOpen (all devices):", _ioreturn(iokit.IOHIDManagerOpen(mgr, 0)))
    devs = iokit.IOHIDManagerCopyDevices(mgr)
    n = cf.CFSetGetCount(devs) if devs else 0
    print(f"HID devices visible to this process: {n}")
    if n == 0:
        print("  none. macOS is hiding HID devices from this app (Input Monitoring permission).")
        return 1
    arr = (ctypes.c_void_p * n)()
    cf.CFSetGetValues(devs, arr)
    found = 0
    for d in arr:
        vid, pid = _prop(d, "VendorID"), _prop(d, "ProductID")
        page, usage = _prop(d, "PrimaryUsagePage"), _prop(d, "PrimaryUsage")
        name = _prop(d, "Product") or ""
        joy = page == 1 and usage in (4, 5, 8)
        mark = "  <- joystick" if joy else ""
        print(f"  {vid or 0:04x}:{pid or 0:04x} page {page} usage {usage}  {name}{mark}")
        if joy:
            found += 1
            print("     IOHIDDeviceOpen:", _ioreturn(iokit.IOHIDDeviceOpen(d, 0)))
            iokit.IOHIDDeviceClose(d, 0)
    print(f"joystick-class devices: {found}")
    return 0 if found else 1
