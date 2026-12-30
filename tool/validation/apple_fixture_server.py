"""Serve local Apple playback fixtures, requiring production headers on DASH reads."""
import http.server
import os
import re
import subprocess
import sys
from pathlib import Path


def verify_composite(screenshot):
    # Inspect the simulator compositor, including Flutter above the video plane.
    # Scaling to a square keeps the center independent of orientation and DPR.
    pixels = subprocess.check_output([
        "ffmpeg", "-v", "error", "-i", screenshot, "-vf", "scale=144:144",
        "-frames:v", "1", "-pix_fmt", "rgb24", "-f", "rawvideo", "-",
    ], timeout=15)
    center = (72 * 144 + 72) * 3
    marker = pixels[center:center + 3]
    if len(marker) != 3 or any(abs(c - target) > 30 for c, target in zip(marker, (236, 125, 53))):
        raise ValueError("Flutter foreground marker is missing")
    # The iPhone probe has a dark gray backing behind the viewport. A fitted
    # 16:9 video in portrait must still have the texture's black letterbox.
    with screenshot.open("rb") as image:
        header = image.read(24)
    if int.from_bytes(header[16:20], "big") < int.from_bytes(header[20:24], "big"):
        for y in (24, 120):
            offset = (y * 144 + 72) * 3
            if max(pixels[offset:offset + 3]) > 3:
                raise ValueError("Video letterbox is not black")
    colors = [0, 0, 0]
    for y in range(58, 86):
        for x in range(4, 140):
            offset = (y * 144 + x) * 3
            rgb = pixels[offset:offset + 3]
            if max(rgb) > 145 and sorted(rgb)[1] < 95:
                colors[rgb.index(max(rgb))] += 1
    if min(colors) < 50:
        raise ValueError(f"Video color bars are missing: {colors}")
    print(f"Composite {screenshot.name}: marker={list(marker)} bars={colors}", flush=True)


class Handler(http.server.SimpleHTTPRequestHandler):
    def do_POST(self):
        simulator = os.environ.get("APPLE_SIMULATOR")
        capture = re.fullmatch(r"/capture/(compatible|layeredGpu|layered|layered24)", self.path)
        if not simulator or not capture or os.environ.get("GITHUB_ACTIONS") != "true":
            return self.send_error(404)
        screenshot = Path(self.directory).parent / f"apple-{capture[1]}.png"
        try:
            # A busy simulator may need several seconds to establish the
            # first IO connection. Retry only that timeout, never bad pixels.
            for attempt in range(2):
                try:
                    subprocess.run(["xcrun", "simctl", "io", simulator, "screenshot", screenshot],
                                   check=True, timeout=20)
                    break
                except subprocess.TimeoutExpired:
                    if attempt:
                        raise
            verify_composite(screenshot)
        except (subprocess.SubprocessError, OSError, ValueError) as error:
            print(f"Could not verify {screenshot.name}: {error}", flush=True)
            return self.send_error(500)
        self.send_response(204)
        self.end_headers()

    def do_GET(self):
        if not self.path.startswith("/dash/"):
            return super().do_GET()
        name = self.path.removeprefix("/dash/")
        if name not in {"video.mp4", "joc.m4a"} or self.headers.get("Referer") != "https://fixture.example/":
            return self.send_error(403)
        data = Path(self.directory, name).read_bytes()
        match = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        start = int(match[1]) if match else 0
        end = min(int(match[2]) if match and match[2] else len(data) - 1, len(data) - 1)
        if start > end:
            return self.send_error(416)
        self.send_response(206 if match else 200)
        self.send_header("Accept-Ranges", "bytes")
        if match:
            self.send_header("Content-Range", f"bytes {start}-{end}/{len(data)}")
        self.send_header("Content-Length", str(end - start + 1))
        self.end_headers()
        try:
            self.wfile.write(data[start:end + 1])
        except (BrokenPipeError, ConnectionResetError):
            pass


if __name__ == "__main__":
    from functools import partial
    with http.server.ThreadingHTTPServer(("127.0.0.1", 18085), partial(Handler, directory=sys.argv[1])) as server:
        server.serve_forever()
