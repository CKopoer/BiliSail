"""Check the final Android split against the pinned NDK, including dlopen assets."""

import argparse
from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
import zipfile

from verify_android_tv_manifest import verify_badging


TARGETS = json.loads(Path(__file__).with_name("android-targets.json").read_text("utf-8"))
NDK_VERSION = "28.2.13676358"
REQUIRED = {
    "libapp.so", "libflutter.so", "libbili_mux.so", "libdartjni.so",
    "libmedia_kit_event_loop.so", "libmediakitandroidhelper.so",
    "libmpv.so", "libsqlite3.so",
}
EXPORTS = {
    "libbili_mux.so": {f"bili_mux_{suffix}@BILI_MUX_2" for suffix in
                       ("abi", "create", "run", "cancel", "progress", "destroy")},
    "libsqlite3.so": {"sqlite3_open_v2", "sqlite3_step", "sqlite3_close_v2"},
    "libmpv.so": {"mpv_create", "mpv_initialize", "mpv_wait_event", "mpv_terminate_destroy"},
    "libmedia_kit_event_loop.so": {"media_kit_event_loop_create", "media_kit_event_loop_destroy"},
    "libmediakitandroidhelper.so": {
        f"Java_com_alexmercerind_mediakitandroidhelper_MediaKitAndroidHelper_{method}"
        for method in ("newGlobalObjectRef", "deleteGlobalObjectRef")
    },
    "libdartjni.so": {"GetJavaVM", "GetJniEnv", "Dart_InitializeApiDL"},
}


@dataclass
class Library:
    needed: set[str]
    imports: set[str]
    exports: set[str]


def run(*command):
    return subprocess.check_output(command, encoding="utf-8", errors="replace")


def check_entries(names, abi, mode):
    if mode != "debug" and "assets/flutter_assets/kernel_blob.bin" in names:
        raise ValueError("AOT splits must not contain a debug kernel")
    entries = [name for name in names if name.startswith("lib/") and not name.endswith("/")]
    prefix = f"lib/{abi}/"
    if any(not re.fullmatch(prefix + r"lib[\w.+-]+\.so", name) for name in entries):
        raise ValueError(f"Unexpected library path outside the {abi} split")
    files = {name[len(prefix):] for name in entries}
    expected = REQUIRED.copy()
    if mode == "debug":
        expected.remove("libapp.so")
        # The pinned Flutter engine bundles this layer only in its arm64 debug jar.
        if abi == "arm64-v8a":
            expected.add("libVkLayer_khronos_validation.so")
    elif mode == "profile":
        expected.add("libvmservice_snapshot.so")
    if len(files) != len(entries) or files != expected:
        raise ValueError(f"Expected one copy of each {mode} library. "
                         f"Missing {sorted(expected - files)}, unexpected {sorted(files - expected)}")
    return sorted(files)


def check_header(header, target):
    if (header[:4] != b"\x7fELF" or header[4:7] != bytes([target["elfClass"], 1, 1])
            or header[16:20] != struct.pack("<HH", 3, target["elfMachine"])):
        raise ValueError(f"Expected a little-endian {target['abi']} ELF shared object")


def check_mux_assets(archive, abi):
    prefix = "assets/bili_mux/"
    expected = {f"{prefix}{abi}/{file}" for file in ("source.txt", "COPYING.LGPLv2.1", "configure.log")}
    assets = [info for info in archive.infolist() if info.filename.startswith(prefix) and not info.is_dir()]
    if (len(assets) != len(expected) or {info.filename for info in assets} != expected
            or any(not info.file_size for info in assets)):
        raise ValueError(f"Missing, stale or empty mux licensing materials for {abi}")


def symbols(report):
    if "Symbol table '.dynsym'" not in report:
        raise ValueError("Missing dynamic symbol table")
    imports, exports = set(), set()
    for line in report.splitlines():
        row = line.split()
        if len(row) < 8 or row[4] not in ("GLOBAL", "WEAK") or not row[0].endswith(":"):
            continue
        name = row[7]
        if row[6] == "UND":
            if row[4] == "GLOBAL":
                imports.add(name)
        elif row[5] in ("DEFAULT", "PROTECTED"):
            exports.add(name.replace("@@", "@"))
            if "@@" in name:
                exports.add(name.split("@")[0])
    return imports, exports


def check_mpv_patches(payload):
    # Guard against switching back to an unpatched upstream Android bundle.
    for marker in (b"current-opensles-performance-mode", b"setPerformanceMode",
                   b"AudioTrack output disconnected, reloading"):
        if marker not in payload:
            raise ValueError(f"Missing BiliSail Android mpv patch marker {marker!r}")


def inspect_library(readelf, path, target):
    with path.open("rb") as library:
        check_header(library.read(20), target)
    if path.name == "libmpv.so":
        check_mpv_patches(path.read_bytes())
    # Relocation tables can be much larger than the library itself.
    subprocess.run([readelf, "-rW", path], stdout=subprocess.DEVNULL, check=True)
    report = run(readelf, "-hldW", "--dyn-syms", path)
    loads = [line.split() for line in report.splitlines() if line.strip().startswith("LOAD ")]
    page = 16384 if target["elfClass"] == 2 else 4096
    if not loads or any(int(row[-1], 16) < page or
                        (int(row[1], 16) - int(row[2], 16)) % page for row in loads):
        raise ValueError(f"{path.name} has invalid LOAD alignment for {page}-byte pages")
    needed = set(re.findall(r"\(NEEDED\).*?\[(.*?)\]", report))
    imports, exports = symbols(report)
    missing = EXPORTS.get(path.name, set()) - exports
    if missing:
        raise ValueError(f"{path.name} lacks required exports {sorted(missing)}")
    print(f"  {path.name}: {len(loads)} LOAD, {len(imports)} strong imports, "
          f"needs {', '.join(sorted(needed)) or 'none'}")
    return Library(needed, imports, exports)


def unresolved(libraries, system):
    failures = {}
    for name, library in libraries.items():
        pending = library.needed.copy()
        seen, available, missing = set(), set(), set()
        while pending:
            dependency = pending.pop()
            if dependency in seen:
                continue
            seen.add(dependency)
            if dependency in libraries:
                available.update(libraries[dependency].exports)
                pending.update(libraries[dependency].needed)
            elif dependency in system:
                available.update(system[dependency])
            else:
                missing.add(dependency)
        missing.update(library.imports - available)
        if missing:
            failures[name] = sorted(missing)
    return failures


def verify(apk, sdk, target, mode, staging=None):
    ndk = sdk / "ndk" / NDK_VERSION
    host = {"win32": "windows", "darwin": "darwin", "linux": "linux"}[sys.platform]
    llvm = ndk / "toolchains/llvm/prebuilt" / f"{host}-x86_64"
    suffix = ".exe" if os.name == "nt" else ""
    readelf = llvm / "bin" / ("llvm-readelf" + suffix)
    abi = target["abi"]
    triple = json.loads((ndk / "meta/abis.json").read_text())[abi]["triple"]
    public = json.loads((ndk / "meta/system_libs.json").read_text())
    tools = max((d for d in (sdk / "build-tools").iterdir() if re.fullmatch(r"\d+\.\d+\.\d+", d.name)),
                key=lambda d: tuple(map(int, d.name.split("."))))
    aapt = tools / ("aapt" + suffix)
    badging = run(aapt, "dump", "badging", apk)
    verify_badging(badging)
    if (f"native-code: '{abi}'" not in badging.splitlines() or "sdkVersion:'24'" not in badging.splitlines()
            or "targetSdkVersion:'36'" not in badging.splitlines()):
        raise ValueError("APK must target SDK 36 with minSdk 24 and only " + abi)
    run(aapt, "dump", "xmltree", apk, "AndroidManifest.xml")
    run(tools / ("zipalign" + suffix), "-c", "-P", "16", "-v", "4", apk)
    libraries = {}
    with zipfile.ZipFile(apk) as archive, tempfile.TemporaryDirectory() as tmp:
        check_mux_assets(archive, abi)
        for name in check_entries(archive.namelist(), abi, mode):
            entry = f"lib/{abi}/{name}"
            path = Path(archive.extract(entry, tmp))
            libraries[name] = inspect_library(readelf, path, target)
            if staging and name in staging:
                if hashlib.sha256(path.read_bytes()).digest() != hashlib.sha256(staging[name].read_bytes()).digest():
                    raise ValueError(f"APK {name} differs from the selected native build")
    needed = set().union(*(lib.needed for lib in libraries.values())) & public.keys()
    for api in range(24, 29):
        system = {}
        for name in sorted(needed):
            stub = llvm / "sysroot/usr/lib" / triple / str(api) / name
            if int(public[name]) <= api and stub.is_file():
                system[name] = symbols(run(readelf, "--dyn-syms", "-W", stub))[1]
        failures = unresolved(libraries, system)
        if failures and api == 28:
            raise ValueError(f"Unresolved dependencies on API 28: {failures}")
        if failures:
            print(f"WARNING: API {api} unresolved dependencies: {failures}")
        else:
            print(f"API {api}: all declared dependencies and strong imports resolved")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apk", required=True, type=Path)
    parser.add_argument("--sdk", required=True, type=Path)
    parser.add_argument("--target", required=True, choices=TARGETS)
    parser.add_argument("--mode", choices=("release", "debug", "profile"), default="release")
    parser.add_argument("--check-staging", action="store_true", help="Compare packaged media-kit and mux libraries with this build")
    args = parser.parse_args()
    spec = TARGETS[args.target]
    repo = Path(__file__).resolve().parent.parent
    native = repo / "build/app/intermediates/flutter" / args.mode / "native_assets/jniLibs/lib" / spec["abi"]
    staging = {
        "libmpv.so": native / "libmpv.so",
        "libmediakitandroidhelper.so": native / "libmediakitandroidhelper.so",
        "libbili_mux.so": repo / "packages/bili_mux/native/prebuilt" / args.target / "libbili_mux.so",
    } if args.check_staging else None
    verify(args.apk, args.sdk, spec, args.mode, staging)
