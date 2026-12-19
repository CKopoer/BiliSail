"""Check the iOS root controller and replay delayed status bar updates."""

import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[1]
RUNNER = ROOT / "ios/Runner"


class IOSFullscreenTest(unittest.TestCase):
    def test_status_bar_uses_flutter_controller(self):
        info = plistlib.loads((RUNNER / "Info.plist").read_bytes())
        self.assertIs(info.get("UIViewControllerBasedStatusBarAppearance", True), True)
        self.assertIs(info.get("UIStatusBarHidden", False), False)
        storyboard = ET.parse(RUNNER / "Base.lproj/Main.storyboard").getroot()
        initial = storyboard.attrib["initialViewController"]
        controller = storyboard.find(f".//viewController[@id='{initial}']")
        self.assertEqual(controller.attrib["customClass"], "BiliSailViewController")
        self.assertEqual(controller.attrib["customModule"], "Runner")

    def test_rotation_and_activation_use_current_visibility(self):
        compiler = os.environ.get("BILISAIL_SWIFTC") or shutil.which("swiftc")
        if not compiler:
            self.skipTest("swiftc unavailable")
        source = (RUNNER / "SceneDelegate.swift").read_text(encoding="utf-8")
        production = "\n".join(line for line in source.splitlines() if not line.startswith("import "))
        fixture = (ROOT / "tool/native_tests/ios_fullscreen_test.swift").read_text(encoding="utf-8")
        with tempfile.TemporaryDirectory() as directory:
            main = Path(directory) / "main.swift"
            main.write_text(fixture.replace("// PRODUCTION_CLASSES", production), encoding="utf-8")
            binary = main.with_suffix(".exe" if os.name == "nt" else "")
            subprocess.run([compiler, "-swift-version", "5", str(main), "-o", str(binary)],
                           check=True, timeout=120)
            subprocess.run([str(binary)], check=True, timeout=10)
