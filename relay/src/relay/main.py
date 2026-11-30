"""`uv run relay [--list|--probe-hid|--capture|--haptic-test|--monitor|--fake] [--config path]`."""

from __future__ import annotations

import argparse
import socket
import sys
import time
import tomllib
from pathlib import Path

from relay import joysticks
from relay.protocol import (
    MAGIC_FFB,
    MAGIC_HELLO,
    State,
    decode_ffb,
    encode_beacon,
    encode_info,
    encode_state,
    peek_magic,
)


def load_config(path: Path) -> dict:
    """Read `path`, then overlay `config.local.toml` beside it if present (gitignored:
    this machine's own settings, such as the headset's address in `manual_peers`)."""
    with path.open("rb") as f:
        cfg = tomllib.load(f)
    local = path.with_name("config.local.toml")
    if local.exists():
        with local.open("rb") as f:
            for section, values in tomllib.load(f).items():
                if isinstance(values, dict):
                    cfg.setdefault(section, {}).update(values)
                else:
                    cfg[section] = values
    return cfg


def _parse_include(items: list[str]) -> list[tuple[int, int]]:
    out = []
    for s in items:
        v, p = s.split(":")
        out.append((int(v, 16), int(p, 16)))
    return out


def run(cfg: dict, monitor: bool = False, fake: bool = False) -> int:
    net = cfg["network"]
    if fake:
        sticks = joysticks.fake_set()
    else:
        joysticks.init()
        sticks = joysticks.open_all(_parse_include(cfg["devices"].get("include", [])))
    print(joysticks.describe(sticks))
    if not sticks and not fake:
        print("No joysticks yet. Plug in the wheel; the relay picks devices up as they appear.")
    include = _parse_include(cfg["devices"].get("include", []))

    ctl = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    ctl.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    ctl.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    ctl.bind(("0.0.0.0", net["relay_port"]))
    ctl.setblocking(False)

    peer_port = int(net["peer_port"])
    peers: dict[str, float] = {}  # ip → expiry (inf for manual)
    for ip in net.get("manual_peers", []):
        peers[ip] = float("inf")

    period = 1.0 / float(net["rate_hz"])
    beacon_period = 1.0 / float(net["beacon_hz"])
    timeout = float(net["peer_timeout_s"])
    beacon = encode_beacon(int(net["relay_port"]), socket.gethostname())
    info = encode_info([j.info for j in sticks])
    seq = 0
    next_tick = time.perf_counter()
    next_beacon = 0.0
    last_print = 0.0
    send_errors: dict[str, str] = {}  # peer -> last error, printed once per change

    def send(data: bytes, ip: str) -> None:
        # A headset that left Wi-Fi or went to sleep gives "No route to host": keep going,
        # it comes back. This crashed the relay mid-session once (2026-11-27).
        try:
            ctl.sendto(data, (ip, peer_port))
        except OSError as e:
            if send_errors.get(ip) != str(e):
                print(f"send to {ip} failed: {e} (still trying)", file=sys.stderr)
            send_errors[ip] = str(e)
            return
        if ip in send_errors:
            del send_errors[ip]
            print(f"send to {ip} working again", file=sys.stderr)

    print(f"relay up: {len(sticks)} device(s), {net['rate_hz']} Hz → port {peer_port}")
    try:
        while True:
            now = time.perf_counter()
            # Inbound HELLO / FFB.
            while True:
                try:
                    data, (ip, _port) = ctl.recvfrom(2048)
                except BlockingIOError:
                    break
                magic = peek_magic(data)
                if magic == MAGIC_HELLO:
                    if ip not in peers:
                        print(f"peer joined: {ip}")
                    if peers.get(ip) != float("inf"):
                        peers[ip] = now + timeout
                elif magic == MAGIC_FFB:
                    f = decode_ffb(data)
                    if monitor:
                        print(f"ffb from {ip}: {f}")
            for ip in [ip for ip, exp in peers.items() if exp < now]:
                print(f"peer left: {ip}")
                del peers[ip]
            # Beacon + INFO at 1 Hz, and a look for devices plugged in or pulled since.
            if now >= next_beacon:
                next_beacon = now + beacon_period
                if not fake:
                    changed = joysticks.rescan(sticks, include)
                    if changed is not None:
                        sticks = changed
                        info = encode_info([j.info for j in sticks])
                        print("devices changed:\n" + (joysticks.describe(sticks) or "  (none)"))
                try:
                    ctl.sendto(beacon, ("255.255.255.255", int(net["beacon_port"])))
                except OSError as e:
                    print(f"beacon failed: {e}", file=sys.stderr)
                for ip in peers:
                    send(info, ip)
            # STATE at rate_hz.
            if not fake:
                joysticks.pump()
            state = State(
                seq, int(time.monotonic() * 1_000_000), [joysticks.read_state(j) for j in sticks]
            )
            pkt = encode_state(state)
            for ip in peers:
                send(pkt, ip)
            seq += 1
            if monitor and now - last_print > 0.1:
                last_print = now
                line = " | ".join(
                    f"d{d.index} ax "
                    + " ".join(f"{a:+.2f}" for a in d.axes)
                    + " btn "
                    + "".join("1" if b else "." for b in d.buttons)
                    for d in state.devices
                )
                print("\r" + line[:200].ljust(200), end="", flush=True)
            next_tick += period
            sleep = next_tick - time.perf_counter()
            if sleep > 0:
                time.sleep(sleep)
            else:
                next_tick = time.perf_counter()
    except KeyboardInterrupt:
        print("\nbye")
    return 0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="relay")
    ap.add_argument("--config", default=str(Path(__file__).resolve().parents[2] / "config.toml"))
    ap.add_argument("--list", action="store_true", help="list joysticks and exit")
    ap.add_argument(
        "--probe-hid", action="store_true", help="ask IOKit directly (macOS), bypassing SDL"
    )
    ap.add_argument("--monitor", action="store_true", help="print live values to the console")
    ap.add_argument("--fake", action="store_true", help="synthesize T248+TH8A-shaped devices")
    ap.add_argument("--capture", action="store_true", help="guided calibration to relay/captures/")
    ap.add_argument("--haptic-test", action="store_true", help="probe force feedback via SDL")
    args = ap.parse_args(argv)
    cfg = load_config(Path(args.config))
    if args.capture:
        from relay import capture

        return capture.run(Path(args.config).parent / "captures", fake=args.fake)
    if args.haptic_test:
        from relay import haptics

        return haptics.run()
    if args.probe_hid:
        from relay import hidprobe

        return hidprobe.run()
    if args.list:
        joysticks.init()
        print(joysticks.describe(joysticks.open_all()))
        return 0
    return run(cfg, monitor=args.monitor, fake=args.fake)


if __name__ == "__main__":
    sys.exit(main())
