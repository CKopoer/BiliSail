"""Read only the verified, released IPA's metadata. Never extract or run its code."""
import hashlib
import json
import plistlib
import sys
import zipfile
from pathlib import Path


def inspect_ipa(path, size, digest):
    if path.stat().st_size != size:
        raise ValueError("Release IPA length mismatch")
    with path.open("rb") as stream:
        checksum = hashlib.sha256()
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(block)
    if checksum.hexdigest() != digest:
        raise ValueError("Release IPA SHA-256 mismatch")
    with zipfile.ZipFile(path) as ipa:
        if any(name.endswith(".appex/Info.plist") for name in ipa.namelist()):
            raise ValueError("Review extension permissions before publishing the source")
        entry = ipa.getinfo("Payload/Runner.app/Info.plist")
        if entry.file_size > 1024 * 1024:
            raise ValueError("Unexpected Info.plist size")
        info = plistlib.loads(ipa.read(entry))
    return {
        "bundleIdentifier": info["CFBundleIdentifier"],
        "version": info["CFBundleShortVersionString"],
        "buildVersion": info["CFBundleVersion"],
        "minOSVersion": info["MinimumOSVersion"],
        "privacy": {k: v for k, v in info.items() if k.endswith("UsageDescription")},
    }


if __name__ == "__main__":
    print(json.dumps(inspect_ipa(Path(sys.argv[1]), int(sys.argv[2]), sys.argv[3])))
