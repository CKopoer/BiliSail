"""Build patched iOS and macOS Mpv slices before Flutter embeds them."""

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
PATCHES = ROOT / "ios/native/mpv"
SHARED = ROOT / "apple/mpv"
# Same inputs as apple-native.yml and the locked media_kit Darwin bundle.
SOURCES = {
    "recipe": ("CKopoer/libmpv-darwin-build", "2c868b307e361711f705843dd27e842a275a4f11",
               "adfc9333d740bdcb4bdbc2fb6216f3fa65f1deeda38d2bb5cca8980176ce518e"),
    "mpv": ("mpv-player/mpv", "41f6a645068483470267271e1d09966ca3b9f413",
            "068960e89211f2adc80af03f637fa393fb5e407d3dd23592c8fe8c5490bb7ae4"),
    "kit": ("mpvkit/MPVKit", "d9194243bdc68b87d8989376ab52aee7da6c8e0b",
            "d91f12c910816002fb58c5e20ed1feb8084fcfd8c97e62fbaccd759d2765314f"),
}
TARGETS = {
    ("macosx", "arm64"): "mac-arm",
    ("macosx", "x86_64"): "mac-intel",
    ("iphoneos", "arm64"): "iphone",
    ("iphonesimulator", "arm64"): "sim-arm",
    ("iphonesimulator", "x86_64"): "sim-intel",
}


def apply_apple_patches(mpv):
    subprocess.run([
        "git", "apply", PATCHES / "shared-session.patch", PATCHES / "screenshot-hardware-frame.patch",
        SHARED / "samplebuffer.patch",
    ], cwd=mpv, env=dict(os.environ, GIT_CEILING_DIRECTORIES=str(mpv.parent)), check=True)
    for file in ("ios_audio_session.c", "ios_audio_session.h"):
        shutil.copyfile(PATCHES / file, mpv / "audio/out" / file)
    shutil.copyfile(SHARED / "vo_apple_samplebuffer.m", mpv / "video/out/vo_apple_samplebuffer.m")


def prepare_sources(work, cache):
    for name, (repo, revision, digest) in SOURCES.items():
        archive = cache / f"{revision}.tar.gz"
        if not archive.exists() or hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
            url = f"https://codeload.github.com/{repo}/tar.gz/{revision}"
            download = work / f"{name}.tar.gz"
            subprocess.run(["curl", "-fsSL", "--retry", "3", "--max-time", "180",
                            url, "-o", download], check=True)
            if hashlib.sha256(download.read_bytes()).hexdigest() != digest:
                raise RuntimeError(f"Invalid source archive for {repo} at {revision}")
            download.replace(archive)
        (work / name).mkdir()
        subprocess.run(["tar", "-xzf", archive, "--strip-components=1", "-C", work / name],
                       check=True)
    recipe = work / "recipe/bilisail"
    mpv = work / "mpv"
    patches = [work / "kit/Sources/BuildScripts/patch/libmpv/0001-player-add-moltenvk-context.patch"]
    patches.extend(recipe / f"{name}.patch" for name in (
        "joc-packet-probe", "embedded-cocoa", "apple-joc-output", "macos-coreaudio",
        "ios-audiounit", "videotoolbox-dovi"))
    env = dict(os.environ, GIT_CEILING_DIRECTORIES=str(work))
    # Xcode's temporary build path can exceed the load-command headroom
    # of the recipe's two host tools when install_name_tool runs.
    subprocess.run(["git", "apply", SHARED / "recipe-headerpad.patch"],
                   cwd=work / "recipe", env=env, check=True)
    for patch in patches:
        subprocess.run(["git", "apply", patch], cwd=mpv, env=env, check=True)
    for file in ("ao_apple_joc.m", "joc_dependent.h"):
        shutil.copyfile(recipe / file, mpv / "audio/out" / file)
    apply_apple_patches(mpv)


def build_slice(cache, target, sdk):
    key = hashlib.sha256(sdk.encode())
    for source in (Path(__file__), *sorted(PATCHES.glob("*")), *sorted(SHARED.glob("*"))):
        key.update(source.read_bytes())
    output = cache / key.hexdigest() / target / "Mpv"
    checksum = output.with_suffix(".sha256")
    if (output.is_file() and checksum.is_file() and
            hashlib.sha256(output.read_bytes()).hexdigest() == checksum.read_text()):
        return output
    missing = [name for name in ("meson", "ninja", "pkg-config") if not shutil.which(name)]
    if missing:
        raise RuntimeError(f"Missing Apple libmpv build tools. Run: brew install {' '.join(missing)}")
    print(f"Building Apple Mpv with VideoToolbox presentation for {target}", flush=True)
    with tempfile.TemporaryDirectory(dir=cache) as temp:
        work = Path(temp)
        prepare_sources(work, cache)
        # The pinned recipe checks every static dependency against dependencies.json.
        archives = cache / "archives"
        archives.mkdir(exist_ok=True)
        # A previously interrupted curl must not poison the next build.
        deps = json.loads((work / "recipe/bilisail/dependencies.json").read_text())
        for dep in deps:
            path = archives / (dep["name"] + ".zip")
            if path.exists() and hashlib.sha256(path.read_bytes()).hexdigest() != dep["sha256"]:
                path.unlink()
        (work / "archives").symlink_to(archives, target_is_directory=True)
        subprocess.run([sys.executable, "recipe/bilisail/build.py", "build", target],
                       cwd=work, check=True, env=dict(os.environ, GIT_CEILING_DIRECTORIES=temp))
        built = work / "slices" / target / "Mpv"
        output.parent.mkdir(parents=True, exist_ok=True)
        built.replace(output)
        checksum.write_text(hashlib.sha256(output.read_bytes()).hexdigest())
    return output


def stage(framework, platform, cache):
    import fcntl

    # macOS frameworks can use a versioned executable behind a symlink.
    binary = (framework / "Mpv").resolve(strict=True)
    binary.relative_to(framework.resolve())
    archs = subprocess.check_output(["xcrun", "lipo", "-archs", binary], text=True).split()
    targets = [TARGETS[platform, arch] for arch in archs]
    sdk = subprocess.check_output(["xcrun", "--sdk", platform, "--show-sdk-build-version"], text=True)
    cache.mkdir(parents=True, exist_ok=True)
    with (cache / "build.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        slices = [build_slice(cache, target, sdk) for target in targets]
        # Only replace Flutter's build-local copy. Keep its framework name and plist.
        with tempfile.TemporaryDirectory(dir=framework.parent) as temp:
            replacement = Path(temp) / "Mpv"
            subprocess.run(["xcrun", "lipo", "-create", *slices, "-output", replacement], check=True)
            dsym = framework.with_suffix(".framework.dSYM")
            if dsym.exists():
                subprocess.run(["xcrun", "dsymutil", replacement, "-o", dsym], check=True)
                subprocess.run(["xcrun", "strip", "-x", "-S", replacement], check=True)
            replacement.replace(binary)
        identity = os.environ.get("EXPANDED_CODE_SIGN_IDENTITY") or "-"
        subprocess.run(["xcrun", "codesign", "--force", "--sign", identity, framework], check=True)


if __name__ == "__main__":
    if sys.argv[1:] == ["--patch-only"]:
        apply_apple_patches(Path.cwd() / "mpv")
    elif (os.environ["PLATFORM_NAME"] in ("iphonesimulator", "macosx") and
          os.environ.get("BILISAIL_MPV_CANDIDATE") == "YES"):
        # apple-playback.yml supplies a specific XCFramework to test via media_kit.
        print("Using the selected Darwin Mpv candidate")
    else:
        # Xcode launched from Finder does not inherit Homebrew's shell profile.
        os.environ["PATH"] += ":/opt/homebrew/bin:/usr/local/bin"
        stage(Path(os.environ["BUILT_PRODUCTS_DIR"]) / "native_assets/Mpv.framework",
              os.environ["PLATFORM_NAME"], ROOT / "build/ios-mpv")
