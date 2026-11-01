import struct

import pytest

from relay.protocol import (
    MAGIC_STATE,
    DeviceInfo,
    DeviceState,
    Ffb,
    ProtocolError,
    State,
    decode_beacon,
    decode_ffb,
    decode_info,
    decode_state,
    encode_beacon,
    encode_ffb,
    encode_hello,
    encode_info,
    encode_state,
    is_hello,
    pack_buttons,
    unpack_buttons,
)


def test_beacon_roundtrip():
    port, name = decode_beacon(encode_beacon(47801, "marks-mac"))
    assert (port, name) == (47801, "marks-mac")


def test_hello():
    assert is_hello(encode_hello())
    assert not is_hello(b"BDRS\x01")


def test_buttons_bitfield():
    b = [True, False, False, False, False, False, False, True, True]
    packed = pack_buttons(b)
    assert packed == bytes([0b10000001, 0b00000001])
    assert unpack_buttons(packed, 9) == b


def test_state_roundtrip():
    s = State(
        seq=0xFFFFFFFF + 5,
        t_us=123456789012,
        devices=[
            DeviceState(0, [0.5, -1.0, 0.0] + [0.1] * 8, [i % 3 == 0 for i in range(26)], [1]),
            DeviceState(1, [0.0, 0.0], [False] * 6 + [True] + [False] * 3, []),
        ],
    )
    d = decode_state(encode_state(s))
    assert d.seq == 4  # wrapped
    assert d.t_us == s.t_us
    assert len(d.devices) == 2
    assert d.devices[0].axes == pytest.approx(s.devices[0].axes)
    assert d.devices[0].buttons == s.devices[0].buttons
    assert d.devices[0].hats == [1]
    assert d.devices[1].buttons[6] is True


def test_state_layout_is_documented_bytes():
    """Pin the byte layout so the GDScript decoder can be checked against it."""
    s = State(7, 1000, [DeviceState(0, [1.0], [True, False, True], [8])])
    buf = encode_state(s)
    assert buf[:4] == MAGIC_STATE and buf[4] == 1
    count, seq, t = struct.unpack_from("<BIQ", buf, 5)
    assert (count, seq, t) == (1, 7, 1000)
    idx, na, nb, nh = struct.unpack_from("<BBBB", buf, 18)
    assert (idx, na, nb, nh) == (0, 1, 3, 1)
    assert struct.unpack_from("<f", buf, 22)[0] == 1.0
    assert buf[26] == 0b101 and buf[27] == 8 and len(buf) == 28


def test_info_roundtrip():
    infos = [
        DeviceInfo(0, 0x044F, 0xB696, bytes(range(16)), 11, 26, 1, "Thrustmaster Advance Racer"),
        DeviceInfo(1, 0x044F, 0xB660, b"\x01" * 16, 2, 10, 0, "T500 RS Gear Shift"),
    ]
    out = decode_info(encode_info(infos))
    assert out == infos


def test_ffb_roundtrip():
    f = decode_ffb(encode_ffb(Ffb(0, 1, -0.25, 500)))
    assert (f.index, f.effect, f.duration_ms) == (0, 1, 500)
    assert f.strength == pytest.approx(-0.25)


def test_bad_magic():
    with pytest.raises(ProtocolError):
        decode_state(b"XXXX\x01" + b"\0" * 20)
    with pytest.raises(ProtocolError):
        decode_state(b"BDRS\x02" + b"\0" * 20)
