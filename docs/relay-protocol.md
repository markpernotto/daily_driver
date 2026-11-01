# Relay protocol v1

UDP, all integers little-endian. The relay is dumb: raw SDL joystick values, no calibration.
A shared Python implementation lives in `relay/src/relay/protocol.py`; the Godot decoder is
`game/scripts/input/relay_client.gd`. Both have tests/fixtures from the same byte layouts.

| Port | Who binds | Purpose |
| --- | --- | --- |
| 47800 | Quest (and Mac dev build) | Receives BEACON broadcasts |
| 47801 | Relay | Receives HELLO and (later) FFB |
| 47802 | Quest | Receives STATE and INFO |

Ports live in `relay/config.toml` and the Godot `RelayClient` exports; defaults match.

## Flow

1. Relay broadcasts BEACON to 255.255.255.255:47800 once per second.
2. Game hears a BEACON, remembers the relay address, sends HELLO to relay:47801 once per second
   while it wants data. The relay adds the HELLO's source IP as a peer (port 47802) and expires
   it 3 s after the last HELLO. Manual peers in `relay/config.toml` never expire.
3. Relay sends STATE to every peer at `rate_hz` (default 250) and INFO once per second.
4. Game keeps only the newest `seq`; out-of-order packets are dropped. If no STATE arrives for
   250 ms the game treats the wheel as disconnected: brake to a stop, show a notice.

## Packets

All start with a 4-byte ASCII magic and a `u8` version (currently 1).

### BEACON `BDRB` (relay → broadcast)
| field | type |
| --- | --- |
| relay_port | u16 |
| name_len | u8 |
| name | utf-8 bytes (host name) |

### HELLO `BDRH` (game → relay)
No payload beyond magic + version.

### STATE `BDRS` (relay → peer)
| field | type |
| --- | --- |
| device_count | u8 |
| seq | u32, wraps |
| t_us | u64, relay monotonic clock in microseconds |
| devices | device_count × DeviceState |

DeviceState:
| field | type |
| --- | --- |
| index | u8, stable for the relay process lifetime |
| n_axes | u8 |
| n_buttons | u8 |
| n_hats | u8 |
| axes | n_axes × f32, raw SDL int16 scaled to −1..1 |
| buttons | ceil(n_buttons / 8) bytes, bit i = button i, LSB first |
| hats | n_hats × u8, SDL hat bitmask (1 up, 2 right, 4 down, 8 left) |

### INFO `BDRI` (relay → peer, 1 Hz)
| field | type |
| --- | --- |
| device_count | u8 |
| devices | device_count × DeviceInfo |

DeviceInfo:
| field | type |
| --- | --- |
| index | u8 |
| vendor | u16 |
| product | u16 |
| guid | 16 bytes, SDL joystick GUID |
| n_axes, n_buttons, n_hats | u8 each |
| name_len | u8 |
| name | utf-8 |

The game matches a saved input profile to a device by (vendor, product, guid), never by index.

### FFB `BDRF` (game → relay, later phase)
| field | type |
| --- | --- |
| index | u8 |
| effect | u8: 0 stop, 1 constant force |
| strength | f32, −1..1 |
| duration_ms | u16 |

Relay v1 logs FFB packets and does nothing else.
