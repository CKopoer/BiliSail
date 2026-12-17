"""Regenerate: uv run --with pillow==12.3.0 --with resvg-py==0.5.0 python tool/generate_app_icons.py."""
import io
import json
import struct
from pathlib import Path

from PIL import Image
import resvg_py

root = Path(__file__).resolve().parent.parent
android_res = root / "android/app/src/main/res"
ios_assets = root / "ios/Runner/Assets.xcassets"
ios_contents = json.loads((ios_assets / "AppIcon.appiconset/Contents.json").read_text(encoding="utf-8"))


def inset_artwork(image, canvas_size, artwork_size):
    canvas = Image.new("RGBA", (canvas_size, canvas_size))
    offset = (canvas_size - artwork_size) // 2
    canvas.alpha_composite(
        image.resize((artwork_size, artwork_size), Image.Resampling.LANCZOS),
        (offset, offset),
    )
    return canvas


def save_android_icons(image, name):
    for density, size in {"mdpi": 48, "hdpi": 72, "xhdpi": 96,
                          "xxhdpi": 144, "xxxhdpi": 192}.items():
        image.resize((size, size), Image.Resampling.LANCZOS).save(
            android_res / f"mipmap-{density}/{name}.png")
    # 56 dp of artwork on the 108 dp layer gives the mark the phone's
    # proportions in the 72 dp viewport while keeping it inside the safe zone.
    foreground_dir = android_res / "drawable-xxxhdpi"
    foreground_dir.mkdir(exist_ok=True)
    inset_artwork(image, 432, 224).save(foreground_dir / f"{name}_foreground.png")


def save_ios_icons(image, icon_dir):
    opaque = Image.new("RGBA", (1024, 1024), "white")
    opaque.alpha_composite(inset_artwork(image, 1024, 800))
    opaque = opaque.convert("RGB")
    for entry in ios_contents["images"]:
        size = round(float(entry["size"].split("x")[0]) * float(entry["scale"][:-1]))
        opaque.resize((size, size), Image.Resampling.LANCZOS).save(
            icon_dir / entry["filename"])


def save_dock_icon(image, path):
    # Include small 1x representations as well as Retina variants; Pillow's
    # built-in ICNS writer omits the 16/32/64px 1x entries.
    chunks = []
    for kind, size in {
        b"icp4": 16, b"icp5": 32, b"icp6": 64,
        b"ic07": 128, b"ic08": 256, b"ic09": 512, b"ic10": 1024,
        b"ic11": 32, b"ic12": 64, b"ic13": 256, b"ic14": 512,
    }.items():
        stream = io.BytesIO()
        image.resize((size, size), Image.Resampling.LANCZOS).save(stream, format="PNG")
        data = stream.getvalue()
        chunks.append(kind + struct.pack(">I", 8 + len(data)) + data)
    payload = b"".join(chunks)
    path.write_bytes(b"icns" + struct.pack(">I", 8 + len(payload)) + payload)


with Image.open(root / "assets/branding/app_icon.png") as image:
    image = image.convert("RGBA")
    save_android_icons(image, "ic_launcher")
    # AppKit presents the installed AppIcon. Keep the source margins here
    # and reserve the extra inset for the runtime Dock override below.
    for size in (16, 32, 64, 128, 256, 512, 1024):
        image.resize((size, size), Image.Resampling.LANCZOS).save(
            root / f"macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{size}.png")
    image.save(root / "windows/runner/resources/app_icon.ico", format="ICO",
               sizes=[(size, size) for size in (16, 24, 32, 48, 64, 128, 256)])
    save_ios_icons(image, ios_assets / "AppIcon.appiconset")
    image.resize((256, 256), Image.Resampling.LANCZOS).save(
        root / "linux/packaging/dev.bilisail.bilisail.png")

# Render the alternate from its vector source, with brand pink and safe margins.
svg = (root / "assets/branding/bilibili_source.svg").read_text(encoding="utf-8")
svg = svg.replace('viewBox="0 0 24 24"',
                  'width="1254" height="1254" fill="#FB7299" viewBox="-1 -1 26 26"')
(root / "assets/branding/bilibili_pink.svg").write_text(svg, encoding="utf-8")
(root / "assets/branding/bilibili_pink.png").write_bytes(
    resvg_py.svg_to_bytes(svg_string=svg))
with Image.open(root / "assets/branding/bilibili_pink.png") as original:
    image = original.convert("RGBA")
    # Dock overrides bypass the installed app-icon presentation. Give the
    # alternate its own padded, multi-resolution canvas; keep other OS assets.
    dock = inset_artwork(image, 1024, 820)
    save_dock_icon(dock, root / "assets/branding/bilibili_pink_macos.icns")
    save_android_icons(image, "ic_launcher_bilibili")
    image.save(root / "windows/runner/resources/bilibili_icon.ico", format="ICO",
               sizes=[(size, size) for size in (16, 24, 32, 48, 64, 128, 256)])
    icon_dir = ios_assets / "BilibiliIcon.appiconset"
    icon_dir.mkdir(exist_ok=True)
    (icon_dir / "Contents.json").write_text(
        json.dumps(ios_contents, indent=2) + "\n", encoding="utf-8")
    save_ios_icons(image, icon_dir)
