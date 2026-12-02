"""Compare RPU bytes from MP4 samples to the same presented mpv frames."""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys


def packet_rpus(path):
    data = path.read_bytes()
    probe = subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-read_intervals", "%+4",
        "-show_entries", "packet=pts_time,pos,size", "-of", "json", str(path),
    ])
    for packet in json.loads(probe)["packets"]:
        pos = int(packet["pos"])
        end = pos + int(packet["size"])
        while pos < end:
            # Both checked fixtures use four-byte MP4 NAL length fields.
            size = int.from_bytes(data[pos:pos + 4], "big")
            pos += 4
            if size < 2 or pos + size > end:
                raise ValueError(f"Invalid NAL in {path} at {pos}")
            if data[pos] >> 1 & 63 == 62:
                yield float(packet["pts_time"]), pos, data[pos + 2:pos + size]
            pos += size


def prepare(root):
    source = root / "p84.mp4"
    data = bytearray(source.read_bytes())
    removed = 0
    for pts, pos, _ in packet_rpus(source):
        if pts >= 1.5:
            # Change only the NAL type to UNSPEC63. Preserve lengths, timing,
            # HEVC picture bytes, the Dolby container tag and the HLG base.
            data[pos] = data[pos] & 0x81 | 63 << 1
            removed += 1
    if removed != 36:
        raise ValueError(f"Expected to remove 36 of the 72 RPUs, got {removed}")
    (root / "p84-missing.mp4").write_bytes(data)


def verify(root, log):
    expected = {name: {round(pts, 6): hashlib.sha256(raw).hexdigest()
                       for pts, _, raw in packet_rpus(root / filename)}
                for name, filename in [("p5", "p5-joc.mp4"), ("p8", "p84.mp4")]}
    frames = {}
    for sample, mode, decoder, pts, digest in re.findall(
        r"APPLE_DOVI_FRAME sample=(p[58]) mode=(automatic|software) decoder=(\w+) "
        r"frame=([0-9.]+)/([0-9a-f]{64})", log
    ):
        if digest != expected[sample].get(round(float(pts), 6)):
            raise ValueError(f"RPU differs from source at {sample} {mode} {pts}")
        frames.setdefault((sample, mode), set()).add(pts)
        print(f"{sample} {mode} {decoder} PTS={pts} original RPU verified")
    for sample in expected:
        for mode in ("automatic", "software"):
            if len(frames.get((sample, mode), ())) != 5:
                raise ValueError(f"Missing {sample} {mode} samples")
    restored = re.search(r"APPLE_DOVI_RECOVERED frame=0\.750000/([0-9a-f]{64})", log)
    if not restored or restored[1] != expected["p8"][0.75]:
        raise ValueError("Software seek did not restore the original RPU at 0.75s")
    if "APPLE_DOVI_MISSING" not in log:
        raise ValueError("Missing Profile 8 fallback result")


if __name__ == "__main__":
    if sys.argv[1] == "prepare":
        prepare(Path(sys.argv[2]))
    else:
        verify(Path(sys.argv[2]), Path(sys.argv[3]).read_text())
