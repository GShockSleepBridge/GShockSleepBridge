"""Prepare ephemeral fixtures from the two pinned, public GShockAPI captures."""
from datetime import datetime, timedelta, timezone
from hashlib import sha256
from pathlib import Path
import urllib.request

BASE = ("https://raw.githubusercontent.com/izivkov/GShockAPI/"
        "4f4e3431e9fee8e68fa21d1eba30f4826b3bb723/api/src/test/resources/")


def capture(name, checksum):
    with urllib.request.urlopen(BASE + name, timeout=30) as response:
        data = response.read()
    if sha256(data).hexdigest() != checksum:
        raise ValueError(f"Unexpected digest for {name}")
    return data.decode().splitlines()


night, stages = [bytes.fromhex(line) for line in capture(
    "h5600_night_2026-11-28.txt",
    "a2f7b98f9fe8cdae3d5cc63e95cd91abdac6af4f640c3fcdf583aa7eda158996",
) if line and not line.startswith("#")]
assert (len(night), len(stages)) == (55, 2016)
raw = capture("h5600_lifelog_2026-10-28.txt",
              "2f8bedbc7f9fcba9405a9aa96dabd35863b79bb0f7f5282a10d946af07d12872")
fixture_dir = Path("Tests/Fixtures")
fixture_dir.mkdir(exist_ok=True, parents=True)
(fixture_dir / "real-night.txt").write_text(f"{night.hex()}\n{stages.hex()}\n")
(fixture_dir / "real-transport.txt").write_text("\n".join(raw) + "\n")

anchor = datetime.strptime(night[:3].hex(), "%y%m%d").replace(hour=night[48], minute=night[49], tzinfo=timezone.utc)
first = anchor
checks = [first + timedelta(seconds=seconds) for seconds in (0, 30, 14520)]
(fixture_dir / "real-night-expected-utc.txt").write_text(
    "\n".join(date.strftime("%Y-%m-%dT%H:%M:%SZ") for date in checks) + "\n"
)

# Only the two payloads come from the sleep trace. The envelope models the
# documented handshake and chunk layout. No checksum algorithm is assumed.
frames = ["C000000", "C0400", "C0400", "C060000000000000000", "C060000000000000000"]
blocks = [(0, b"\x00\x0f" + bytes(18))]
for tag, payload in [(0x53, stages), (0x5A, night)]:
    blocks.append((tag, bytes([tag]) + (len(payload) + 5).to_bytes(4, "little") + payload))
bulk = bytearray()
for tag, block in blocks:
    frames.append("R002e" + bytes([tag]).hex() + len(block).to_bytes(3, "little").hex())
    for i in range(0, len(block), 512):
        bulk.extend(byte ^ 255 for byte in block[i:i + 512])
        bulk.extend(b"\x00\x00")
frames.extend("C05" + bulk[i:i + 19].hex() for i in range(0, len(bulk), 19))
frames.append("R042e")
Path("SimulatorTests/replay.txt").write_text("\n".join(frames) + "\n")
