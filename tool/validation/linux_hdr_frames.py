"""Compare Linux gpu-next frames with original Dolby RPUs and HDR controls."""

import ctypes
from hashlib import sha256
from pathlib import Path
import sys
import tempfile
import time

from apple_dovi_rpu import packet_rpus, prepare


def exercise(library, path, *, transfer=None, dolby=False, missing=False):
    p = ctypes.c_void_p
    s = ctypes.c_char_p
    lib = ctypes.CDLL(str(library))
    for name, args, result in (
        ("mpv_create", [], p),
        ("mpv_initialize", [p], ctypes.c_int),
        ("mpv_set_option_string", [p, s, s], ctypes.c_int),
        ("mpv_command", [p, ctypes.POINTER(s)], ctypes.c_int),
        ("mpv_get_property_string", [p, s], p),
        ("mpv_free", [p], None),
        ("mpv_terminate_destroy", [p], None),
    ):
        fn = getattr(lib, name)
        fn.argtypes, fn.restype = args, result
    player = lib.mpv_create()
    if not player:
        raise RuntimeError("Could not create libmpv player")

    def read(key):
        ptr = lib.mpv_get_property_string(player, key.encode())
        if not ptr:
            return ""
        try:
            return ctypes.string_at(ptr).decode()
        finally:
            lib.mpv_free(ptr)

    def command(*args):
        argv = (s * (len(args) + 1))(*(arg.encode() for arg in args), None)
        if lib.mpv_command(player, argv) < 0:
            raise RuntimeError(f"Rejected {args[0]}")

    try:
        for key, value in {
            "config": "no", "idle": "yes", "pause": "yes", "audio": "no",
            "vo": "gpu-next", "gpu-context": "x11egl", "gpu-api": "opengl",
            "gpu-sw": "yes", "hwdec": "no", "target-trc": "srgb",
            "bilisail-linux-dovi": "yes" if dolby else "no",
        }.items():
            if lib.mpv_set_option_string(player, key.encode(), value.encode()) < 0:
                raise ValueError(f"Rejected option {key}")
        if lib.mpv_initialize(player) < 0:
            raise RuntimeError("mpv_initialize failed")
        command("loadfile", str(path.resolve()))
        expected = {round(pts, 6): sha256(rpu).hexdigest()
                    for pts, _, rpu in packet_rpus(path)} if dolby else {}
        for target in ([0, .5, 1, 2, .75] if dolby else [0, .5]):
            if target:
                command("seek", str(target), "absolute+exact")
            deadline = time.monotonic() + 15
            while time.monotonic() < deadline:
                pos = read("time-pos")
                frame = read("bilisail-dovi-frame")
                gamma = read("video-out-params/gamma")
                matrix = read("video-out-params/colormatrix")
                if (not pos or abs(float(pos) - target) > .1 or
                        read("seeking") == "yes" or read("current-vo") != "gpu-next"):
                    time.sleep(.03)
                    continue
                if dolby and not (missing and target >= 1.5):
                    pts, sep, digest = frame.partition("/")
                    if (sep and abs(float(pts) - target) < .1 and
                            digest == expected.get(round(float(pts), 6)) and
                            matrix == "dolbyvision"):
                        break
                elif not frame and gamma == transfer:
                    break
                time.sleep(.03)
            else:
                raise AssertionError(f"{path.name} seek={target} pos={pos} frame={frame} "
                                     f"matrix={matrix} transfer={gamma} vo={read('current-vo')}")
            print(path.name, target, matrix, gamma, frame, flush=True)
    finally:
        lib.mpv_terminate_destroy(player)


if __name__ == "__main__":
    library, p5, fixtures = map(Path, sys.argv[1:])
    exercise(library, p5, dolby=True)
    exercise(library, fixtures / "p84.mp4", dolby=True)
    for filename, transfer in (("hdr10", "pq"), ("hlg", "hlg")):
        exercise(library, fixtures / f"{filename}.mp4", transfer=transfer)
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        (root / "p84.mp4").write_bytes((fixtures / "p84.mp4").read_bytes())
        prepare(root)
        exercise(library, root / "p84-missing.mp4", dolby=True, missing=True, transfer="hlg")
