"""Exercise backward seeks through the bundled Linux libmpv and a two-track EDL."""

import argparse
import ctypes as C
from pathlib import Path
import subprocess
import tempfile
import time

MPV_EVENT_END_FILE = 7
MPV_EVENT_SEEK = 20
MPV_EVENT_PLAYBACK_RESTART = 21
MPV_FORMAT_DOUBLE = 5


def generate_tracks(directory):
    # A global SIDX and 157 AAC packets per fragment reproduce the Bilibili sample.
    for filename, source, codec in (
        ("audio.m4a", "anullsrc=r=32000:cl=stereo", ["-c:a", "aac", "-b:a", "64k"]),
        ("video.mp4", "color=black:s=64x64:r=30", ["-c:v", "libx264", "-preset", "ultrafast", "-g", "150"]),
    ):
        subprocess.run([
            "ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i", source, "-t", "520",
            *codec, "-movflags", "+dash+global_sidx+skip_trailer", "-frag_duration", "5000000",
            str(directory / filename),
        ], check=True)


def verify(library, directory):
    lib = C.CDLL(str(library.resolve(strict=True)))
    handle, string = C.c_void_p, C.c_char_p
    for name, args, result in (
        ("mpv_create", [], handle),
        ("mpv_initialize", [handle], C.c_int),
        ("mpv_set_option_string", [handle, string, string], C.c_int),
        ("mpv_command", [handle, C.POINTER(string)], C.c_int),
        ("mpv_get_property", [handle, string, C.c_int, handle], C.c_int),
        # event_id is the first member of mpv_event.
        ("mpv_wait_event", [handle, C.c_double], C.POINTER(C.c_int)),
        ("mpv_terminate_destroy", [handle], None),
    ):
        function = getattr(lib, name)
        function.argtypes, function.restype = args, result
    player = lib.mpv_create()
    if not player:
        raise RuntimeError("mpv_create failed")

    def command(*args):
        argv = (string * (len(args) + 1))(*(s.encode() for s in args), None)
        if lib.mpv_command(player, argv) < 0:
            raise RuntimeError(f"libmpv rejected {args[0]}")

    def position(name):
        value = C.c_double()
        if lib.mpv_get_property(player, name.encode(), MPV_FORMAT_DOUBLE, C.byref(value)) < 0:
            raise RuntimeError(f"Unavailable {name}")
        return value.value

    def wait_for(expected):
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            event = lib.mpv_wait_event(player, .05)[0]
            if event == MPV_EVENT_END_FILE:
                raise RuntimeError("Playback ended before restart")
            if event == expected:
                return
        raise TimeoutError(f"Timed out waiting for mpv event {expected}")

    def entry(filename):
        path = str((directory / filename).resolve(strict=True))
        return f"%{len(path.encode())}%{path}"

    try:
        for key, value in {
            "config": "no", "vo": "null", "ao": "null", "idle": "yes", "pause": "yes",
            "cache": "yes", "cache-secs": "16", "demuxer-hysteresis-secs": "10.67",
            "demuxer-max-bytes": str(32 * 1024 * 1024),
        }.items():
            if lib.mpv_set_option_string(player, key.encode(), value.encode()) < 0:
                raise RuntimeError(f"libmpv rejected {key}")
        if lib.mpv_initialize(player) < 0:
            raise RuntimeError("mpv_initialize failed")
        command("loadfile", f"edl://!no_chapters;{entry('video.mp4')};!new_stream;!no_chapters;{entry('audio.m4a')}")
        wait_for(MPV_EVENT_PLAYBACK_RESTART)
        command("set", "pause", "no")
        time.sleep(.28)
        for target in (153.699, 304.966, 489.033, 129.433, 22.587):
            while lib.mpv_wait_event(player, 0)[0]:
                pass
            command("seek", str(target), "absolute")
            wait_for(MPV_EVENT_SEEK)
            wait_for(MPV_EVENT_PLAYBACK_RESTART)
            restart = position("time-pos")
            started = time.monotonic()
            time.sleep(.35)
            playing, audio = position("time-pos"), position("audio-pts")
            elapsed = time.monotonic() - started
            print(f"target={target:.3f} restart={restart:.3f} playing={playing:.3f} audio={audio:.3f}", flush=True)
            if abs(restart - target) > 1 or not (0 < playing - restart <= elapsed + 1):
                raise AssertionError(f"Playback resumed at the wrong position after seek to {target}")
            if abs(audio - playing) > .5:
                raise AssertionError(f"Audio out of sync after seek to {target}")
    finally:
        lib.mpv_terminate_destroy(player)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("library", type=Path)
    parser.add_argument("--media-dir", type=Path, help="Use an existing video.mp4 and audio.m4a")
    args = parser.parse_args()
    if args.media_dir:
        verify(args.library, args.media_dir)
    else:
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            generate_tracks(directory)
            verify(args.library, directory)
