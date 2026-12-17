"""Check icon sizes and generated pixels: uv run --with pillow==12.3.0 python tool/check_app_icons.py."""
import hashlib
import json
from pathlib import Path
from xml.etree import ElementTree

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
ANDROID_RES = ROOT / "android/app/src/main/res"
ANDROID_DRAWABLE = "{http://schemas.android.com/apk/res/android}drawable"
DENSITIES = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
ICO_SIZES = {(size, size) for size in (16, 24, 32, 48, 64, 128, 256)}
checked = 0


def inset_artwork(image, canvas_size, artwork_size):
    canvas = Image.new("RGBA", (canvas_size, canvas_size))
    offset = (canvas_size - artwork_size) // 2
    canvas.alpha_composite(image.resize((artwork_size, artwork_size), Image.Resampling.LANCZOS),
                           (offset, offset))
    return canvas


def check_safe_circle(image, radius, name):
    center = (image.width - 1) / 2
    for index, alpha in enumerate(image.getchannel("A").get_flattened_data()):
        if alpha >= 16:
            y, x = divmod(index, image.width)
            assert (x - center)**2 + (y - center)**2 <= radius**2, (name, x, y)


def visible_width(image):
    # Ignore faint resampling fringes when measuring the artwork.
    x0, _, x1, _ = image.getchannel("A").point(lambda a: 255 if a >= 16 else 0).getbbox()
    return x1 - x0


def check_png(path, original, size):
    global checked
    expected = original.resize((size, size), Image.Resampling.LANCZOS)
    with Image.open(ROOT / path) as actual:
        assert actual.size == (size, size), path
        assert actual.mode == expected.mode, (path, actual.mode)
        assert actual.tobytes() == expected.tobytes(), path
    checked += 1


for name, source, android, windows, ios in (
    ("bilisail", "app_icon.png", "ic_launcher", "app_icon.ico", "AppIcon"),
    ("bilibili", "bilibili_pink.png", "ic_launcher_bilibili", "bilibili_icon.ico", "BilibiliIcon"),
):
    with Image.open(ROOT / "assets/branding" / source) as original:
        original = original.convert("RGBA")
        assert original.size == (1254, 1254), source
        assert original.getpixel((0, 0))[3] == 0, source
        for density, size in DENSITIES.items():
            check_png(f"android/app/src/main/res/mipmap-{density}/{android}.png", original, size)
        adaptive = ElementTree.parse(ANDROID_RES / f"mipmap-anydpi-v26/{android}.xml").getroot()
        assert adaptive.tag == "adaptive-icon", android
        assert adaptive.find("background").get(ANDROID_DRAWABLE) == "@android:color/white", android
        assert adaptive.find("foreground").get(ANDROID_DRAWABLE) == f"@drawable/{android}_foreground", android
        foreground = inset_artwork(original, 432, 224)
        check_png(ANDROID_RES / f"drawable-xxxhdpi/{android}_foreground.png", foreground, 432)
        # The 66 dp safe circle is centered in the 108 dp layer at 4x density.
        check_safe_circle(foreground, 132, android)
        assert 0.70 <= visible_width(foreground) / 288 <= 0.75, android
        with Image.open(ROOT / "windows/runner/resources" / windows) as icon:
            assert icon.ico.sizes() == ICO_SIZES, windows
            for size in ICO_SIZES:
                assert icon.ico.getimage(size).size == size, (windows, size)
                checked += 1
        icon_dir = Path(f"ios/Runner/Assets.xcassets/{ios}.appiconset")
        contents = json.loads((ROOT / icon_dir / "Contents.json").read_text(encoding="utf-8"))
        artwork = inset_artwork(original, 1024, 800)
        check_safe_circle(artwork, 512, ios)
        opaque = Image.new("RGBA", artwork.size, "white")
        opaque.alpha_composite(artwork)
        opaque = opaque.convert("RGB")
        for entry in contents["images"]:
            size = round(float(entry["size"].split("x")[0]) * float(entry["scale"][:-1]))
            check_png(icon_dir / entry["filename"], opaque, size)
        if name == "bilisail":
            app_icons = ROOT / "macos/Runner/Assets.xcassets/AppIcon.appiconset"
            # Only the runtime Dock override needs extra padding.
            with Image.open(app_icons / "app_icon_1024.png") as installed:
                ratio = visible_width(installed) / installed.width
                assert 0.93 <= ratio <= 0.95, ("macOS AppIcon width", ratio)
            for size in (16, 32, 64, 128, 256, 512, 1024):
                check_png(app_icons / f"app_icon_{size}.png", original, size)
            check_png("linux/packaging/dev.bilisail.bilisail.png", original, 256)

with Image.open(ROOT / "assets/branding/bilibili_pink.png") as original:
    dock = inset_artwork(original.convert("RGBA"), 1024, 820)
with Image.open(ROOT / "assets/branding/bilibili_pink_macos.icns") as icon:
    representations = icon.info["sizes"]
    assert set(representations) == {
        (16, 16, 1), (16, 16, 2), (32, 32, 1), (32, 32, 2), (64, 64, 1),
        (128, 128, 1), (128, 128, 2), (256, 256, 1), (256, 256, 2),
        (512, 512, 1), (512, 512, 2),
    }, representations
    for pixels in (16, 32, 64, 128, 256, 512, 1024):
        size = next(size for size in representations if size[0] * size[2] == pixels)
        actual = icon.icns.getimage(size).convert("RGBA")
        expected = dock.resize((pixels, pixels), Image.Resampling.LANCZOS)
        assert actual.size == (pixels, pixels)
        assert actual.tobytes() == expected.tobytes(), ("macOS Dock", pixels)
        assert actual.getpixel((0, 0))[3] == 0
        checked += 1

source = ROOT / "assets/branding/bilibili_source.svg"
print(f"Icon resources checked: {checked}; both runtime sources: 1254x1254 RGBA")
print(f"Bilibili vector SHA-256: {hashlib.sha256(source.read_bytes()).hexdigest()}")
