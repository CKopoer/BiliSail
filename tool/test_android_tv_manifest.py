"""Offline launch, hardware and artwork regressions for the shared Android app."""

from pathlib import Path
import struct
import unittest
import xml.etree.ElementTree as ET

from verify_android_tv_manifest import ANDROID, MAIN, OPTIONAL, TV, verify_badging, verify_manifest


SRC = Path(__file__).resolve().parents[1] / "android/app/src"
MANIFEST = SRC / "main/AndroidManifest.xml"


class TvLauncherTest(unittest.TestCase):
    def test_existing_phone_aliases_remain_independent(self):
        root = ET.parse(MANIFEST).getroot()
        verify_manifest(root)
        category = root.find("./application/activity/intent-filter/category")
        category.set(ANDROID + "name", "android.intent.category.LAUNCHER")
        with self.assertRaises(ValueError):
            verify_manifest(root)
        category.set(ANDROID + "name", TV)
        aliases = root.findall("./application/activity-alias")
        for alias in aliases:
            alias.set(ANDROID + "enabled", "true")
        with self.assertRaises(ValueError):
            verify_manifest(root)

    def test_merged_filter_and_hardware_failures(self):
        for name in OPTIONAL:
            root = ET.parse(MANIFEST).getroot()
            feature = next(item for item in root.findall("uses-feature") if item.get(ANDROID + "name") == name)
            root.remove(feature)
            with self.assertRaises(ValueError):
                verify_manifest(root)
        for attribute, value in [("exported", "false"), ("enabled", "false"),
                                 ("icon", "@mipmap/ic_launcher"), ("screenOrientation", "landscape")]:
            root = ET.parse(MANIFEST).getroot()
            root.find("./application/activity").set(ANDROID + attribute, value)
            with self.assertRaises(ValueError):
                verify_manifest(root)
        root = ET.parse(MANIFEST).getroot()
        ET.SubElement(root, "uses-feature", {ANDROID + "name": "android.hardware.camera"})
        with self.assertRaises(ValueError):
            verify_manifest(root)

    def test_xhdpi_artwork_has_correct_size_and_distinct_development_identity(self):
        for file, size in [("drawable-xhdpi/tv_banner.png", (320, 180)),
                           ("mipmap-xhdpi/ic_tv_launcher.png", (160, 160))]:
            assets = [(SRC / variant / "res" / file).read_bytes()
                      for variant in ("tvProduction", "tvDevelopment")]
            self.assertNotEqual(*assets)
            for png in assets:
                self.assertEqual(png[:8], b"\x89PNG\r\n\x1a\n")
                self.assertEqual(struct.unpack(">II", png[16:24]), size)

    def test_badging_handles_legacy_names_and_rejects_implied_requirements(self):
        entry = f"leanback-launchable-activity: name='{MAIN}' label='' icon='res/a.png' banner='res/b.png'"
        fields = "\n".join(f"  uses-feature-not-required: name='{name}'" for name in sorted(OPTIONAL))
        verify_badging(entry + "\n" + fields)
        verify_badging(entry + "\n" + fields.replace(": name=", ":"))
        for bad in [fields, entry, fields + "\n" + entry + "\n" + entry,
                    fields + "\n" + entry.replace("res/b.png", ""),
                    fields + "\n" + entry.replace(MAIN, "other.Activity"),
                    fields + "\n" + entry + "\nuses-implied-feature: name='android.hardware.wifi'",
                    fields + "\n" + entry + "\nuses-feature: name='android.hardware.touchscreen'"]:
            with self.assertRaises(ValueError):
                verify_badging(bad)
