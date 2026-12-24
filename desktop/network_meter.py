"""Read only the Linux default-route device. Never generate test traffic."""
import json
import time
from pathlib import Path


def sample(route=Path("/proc/net/route"), devices=Path("/sys/class/net")):
    routes = [line.split() for line in route.read_text().splitlines()[1:]]
    names = [(int(r[6]), r[0]) for r in routes
             if len(r) >= 8 and r[1] == r[7] == "00000000" and int(r[3], 16) & 1]
    if not names:
        return None
    name = min(names)[1]
    stats = devices / name / "statistics"
    return dict(device=name, time=time.monotonic(),
                rx=int((stats / "rx_bytes").read_text()),
                tx=int((stats / "tx_bytes").read_text()))


if __name__ == "__main__":
    while True:
        try:
            reading = sample()
        except (OSError, ValueError):
            reading = None
        try:
            print(json.dumps(reading), flush=True)
        except BrokenPipeError:
            break
        time.sleep(2)
