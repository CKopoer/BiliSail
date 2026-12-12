"""Test the bundled libmpv against a private PulseAudio server with a null sink."""

import ctypes as C
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time


def exercise(lib, source, codec, carrier_rate):
    player = lib.mpv_create()
    if not player:
        raise RuntimeError("mpv_create failed")
    try:
        for key, value in {
            "config": "no", "video": "no", "ao": "pulse", "idle": "yes",
            "pause": "yes", "audio-spdif": codec,
        }.items():
            if lib.mpv_set_option_string(player, key.encode(), value.encode()) < 0:
                raise RuntimeError(f"Rejected {key}")
        if lib.mpv_initialize(player) < 0:
            raise RuntimeError("mpv_initialize failed")
        command = (C.c_char_p * 3)(b"loadfile", os.fsencode(source), None)
        if lib.mpv_command(player, command) < 0:
            raise RuntimeError("Failed to load fixture")
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            streams = json.loads(subprocess.check_output(
                ["pactl", "--format=json", "list", "sink-inputs"], timeout=3))
            if streams:
                break
            time.sleep(.05)
        else:
            raise TimeoutError(f"{source.name} did not reach the PulseAudio sink")
        stream, = streams
        print(source.name, stream["format"], stream["sample_specification"], flush=True)
        expected = f"{codec}-iec61937" if codec else "pcm"
        if (stream["format"].split(",")[0] != expected or
                f" {carrier_rate}Hz" not in stream["sample_specification"]):
            raise AssertionError(f"Expected {expected} at {carrier_rate} Hz")
    finally:
        lib.mpv_terminate_destroy(player)


def verify(library, root):
    lib = C.CDLL(str(library.resolve(strict=True)))
    for name, args, result in (
        ("mpv_create", [], C.c_void_p),
        ("mpv_initialize", [C.c_void_p], C.c_int),
        ("mpv_set_option_string", [C.c_void_p, C.c_char_p, C.c_char_p], C.c_int),
        ("mpv_command", [C.c_void_p, C.POINTER(C.c_char_p)], C.c_int),
        ("mpv_terminate_destroy", [C.c_void_p], None),
    ):
        fn = getattr(lib, name)
        fn.argtypes, fn.restype = args, result

    def fixture(codec, rate=48000):
        source = root / ("audio.wav" if codec == "pcm_s16le" else f"audio.{codec}")
        subprocess.run([
            "ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i",
            f"anullsrc=r={rate}:cl=stereo", "-t", "2", "-c:a", codec, str(source),
        ], check=True, timeout=10)
        return source

    # A high-rate PCM stream guards against dividing by four based on rate alone.
    exercise(lib, fixture("pcm_s16le", 192000), "", 192000)
    exercise(lib, fixture("ac3"), "ac3", 48000)
    ddp = fixture("eac3")
    exercise(lib, ddp, "", 48000)
    exercise(lib, ddp, "eac3", 192000)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        # Never attach to the user's audio daemon or load real output modules.
        cookie = root / "cookie"
        cookie.write_bytes(os.urandom(256))
        os.environ.update(HOME=directory, XDG_CONFIG_HOME=directory, XDG_CACHE_HOME=directory,
                          PULSE_RUNTIME_PATH=directory, PULSE_STATE_PATH=directory,
                          PULSE_CONFIG_PATH=directory, PULSE_COOKIE=str(cookie),
                          PULSE_SERVER=f"unix:{root}/native", PULSE_SINK="isolated")
        with subprocess.Popen([
            "pulseaudio", "-n", "--daemonize=no", "--use-pid-file=no", "--exit-idle-time=20",
            f"--load=module-native-protocol-unix auth-cookie={cookie}",
            '--load=module-null-sink sink_name=isolated formats="pcm;ac3-iec61937;eac3-iec61937"',
        ]) as server:
            try:
                for _ in range(100):
                    if server.poll() is not None:
                        raise RuntimeError("Private PulseAudio server exited")
                    if (root / "native").is_socket():
                        break
                    time.sleep(.03)
                else:
                    raise TimeoutError("Private PulseAudio server did not start")
                verify(Path(sys.argv[1]), root)
            finally:
                server.terminate()
