"""Wire format for the relay (see docs/relay-protocol.md). Pure functions, no sockets."""

from __future__ import annotations

import struct
from dataclasses import dataclass, field

VERSION = 1
MAGIC_BEACON = b"BDRB"
MAGIC_HELLO = b"BDRH"
MAGIC_STATE = b"BDRS"
MAGIC_INFO = b"BDRI"
MAGIC_FFB = b"BDRF"

FFB_STOP = 0
FFB_CONSTANT = 1


class ProtocolError(ValueError):
    pass


@dataclass
class DeviceInfo:
    index: int
    vendor: int
    product: int
    guid: bytes
    n_axes: int
    n_buttons: int
    n_hats: int
    name: str


@dataclass
class DeviceState:
    index: int
    axes: list[float] = field(default_factory=list)
    buttons: list[bool] = field(default_factory=list)
    hats: list[int] = field(default_factory=list)


@dataclass
class State:
    seq: int
    t_us: int
    devices: list[DeviceState]


@dataclass
class Ffb:
    index: int
    effect: int
    strength: float
    duration_ms: int


def _header(magic: bytes) -> bytes:
    return magic + struct.pack("<B", VERSION)


def _check(buf: bytes, magic: bytes) -> None:
    if len(buf) < 5 or buf[:4] != magic:
        raise ProtocolError(f"expected {magic!r}")
    if buf[4] != VERSION:
        raise ProtocolError(f"version {buf[4]} != {VERSION}")


def peek_magic(buf: bytes) -> bytes:
    return bytes(buf[:4])


def encode_beacon(relay_port: int, name: str) -> bytes:
    nb = name.encode()[:255]
    return _header(MAGIC_BEACON) + struct.pack("<HB", relay_port, len(nb)) + nb


def decode_beacon(buf: bytes) -> tuple[int, str]:
    _check(buf, MAGIC_BEACON)
    port, n = struct.unpack_from("<HB", buf, 5)
    return port, buf[8 : 8 + n].decode(errors="replace")


def encode_hello() -> bytes:
    return _header(MAGIC_HELLO)


def is_hello(buf: bytes) -> bool:
    try:
        _check(buf, MAGIC_HELLO)
        return True
    except ProtocolError:
        return False


def pack_buttons(buttons: list[bool]) -> bytes:
    out = bytearray((len(buttons) + 7) // 8)
    for i, b in enumerate(buttons):
        if b:
            out[i >> 3] |= 1 << (i & 7)
    return bytes(out)


def unpack_buttons(data: bytes, n: int) -> list[bool]:
    return [bool(data[i >> 3] & (1 << (i & 7))) for i in range(n)]


def encode_state(state: State) -> bytes:
    if len(state.devices) > 255:
        raise ProtocolError("too many devices")
    out = bytearray(_header(MAGIC_STATE))
    out += struct.pack("<BIQ", len(state.devices), state.seq & 0xFFFFFFFF, state.t_us)
    for d in state.devices:
        out += struct.pack("<BBBB", d.index, len(d.axes), len(d.buttons), len(d.hats))
        out += struct.pack(f"<{len(d.axes)}f", *d.axes)
        out += pack_buttons(d.buttons)
        out += bytes(h & 0xFF for h in d.hats)
    return bytes(out)


def decode_state(buf: bytes) -> State:
    _check(buf, MAGIC_STATE)
    off = 5
    count, seq, t_us = struct.unpack_from("<BIQ", buf, off)
    off += 13
    devices = []
    for _ in range(count):
        idx, na, nb, nh = struct.unpack_from("<BBBB", buf, off)
        off += 4
        axes = list(struct.unpack_from(f"<{na}f", buf, off))
        off += 4 * na
        nbytes = (nb + 7) // 8
        buttons = unpack_buttons(buf[off : off + nbytes], nb)
        off += nbytes
        hats = list(buf[off : off + nh])
        off += nh
        devices.append(DeviceState(idx, axes, buttons, hats))
    return State(seq, t_us, devices)


def encode_info(devices: list[DeviceInfo]) -> bytes:
    out = bytearray(_header(MAGIC_INFO)) + struct.pack("<B", len(devices))
    for d in devices:
        nb = d.name.encode()[:255]
        guid = (d.guid + b"\0" * 16)[:16]
        out += struct.pack("<BHH", d.index, d.vendor, d.product) + guid
        out += struct.pack("<BBBB", d.n_axes, d.n_buttons, d.n_hats, len(nb)) + nb
    return bytes(out)


def decode_info(buf: bytes) -> list[DeviceInfo]:
    _check(buf, MAGIC_INFO)
    off = 5
    (count,) = struct.unpack_from("<B", buf, off)
    off += 1
    devices = []
    for _ in range(count):
        idx, vendor, product = struct.unpack_from("<BHH", buf, off)
        off += 5
        guid = bytes(buf[off : off + 16])
        off += 16
        na, nb, nh, nlen = struct.unpack_from("<BBBB", buf, off)
        off += 4
        name = buf[off : off + nlen].decode(errors="replace")
        off += nlen
        devices.append(DeviceInfo(idx, vendor, product, guid, na, nb, nh, name))
    return devices


def encode_ffb(ffb: Ffb) -> bytes:
    return _header(MAGIC_FFB) + struct.pack(
        "<BBfH", ffb.index, ffb.effect, ffb.strength, ffb.duration_ms
    )


def decode_ffb(buf: bytes) -> Ffb:
    _check(buf, MAGIC_FFB)
    idx, effect, strength, dur = struct.unpack_from("<BBfH", buf, 5)
    return Ffb(idx, effect, strength, dur)
