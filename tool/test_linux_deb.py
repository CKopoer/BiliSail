"""Build and unpack a small real DEB without installing it or requiring Flutter."""

from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("linux-deb.sh")
PACKAGING = SCRIPT.parents[1] / "linux/packaging"
DESKTOP = "dev.bilisail.bilisail"
ENTRY = Path(f"usr/share/applications/{DESKTOP}.desktop")
ICON = Path(f"usr/share/icons/hicolor/256x256/apps/{DESKTOP}.png")


@unittest.skipUnless(sys.platform == "linux" and platform.machine() == "x86_64"
                     and shutil.which("dpkg-shlibdeps"), "requires amd64 dpkg-dev")
class DebPackageTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="bilisail deb ")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.app = self.root / "AppDir"
        self.deb = self.root / "BiliSail-1.3.3+10-linux-x64.deb"
        hooks = self.app / "apprun-hooks"
        hooks.mkdir(parents=True)
        (hooks / "gtk.sh").write_text('export TEST_GTK="$APPDIR/usr/share"\n')
        shutil.copy(PACKAGING / "AppRun", self.app)
        (self.app / "AppRun").chmod(0o755)
        for dest in (ENTRY, ICON):
            (self.app / dest).parent.mkdir(parents=True)
            shutil.copy(PACKAGING / dest.name, self.app / dest)
        (self.app / "usr/bin/lib").mkdir(parents=True)
        shutil.copy("/usr/bin/env", self.app / "usr/bin/bilisail")
        webkit = self.app / "usr/lib/x86_64-linux-gnu/webkit2gtk-4.1"
        (webkit / "injected-bundle").mkdir(parents=True)
        self.helper = webkit / "WebKitWebProcess"
        shutil.copy("/usr/bin/ls", self.helper)
        shutil.copy("/usr/bin/true", webkit / "WebKitNetworkProcess")
        shutil.copy("/usr/bin/true", webkit / "injected-bundle/libwebkit2gtkinjectedbundle.so")
        # Ubuntu's ls needs libselinux. Its bundled copy still needs host PCRE.
        shutil.copy("/usr/lib/x86_64-linux-gnu/libselinux.so.1", self.app / "usr/lib")
        self.packages = Path("usr/share/doc/bilisail/dependencies/packages.tsv")
        (self.app / self.packages).parent.mkdir(parents=True)
        (self.app / self.packages).write_text(
            "libva2:amd64\t2.20\tlibva\t2.20\nlibselinux1:amd64\t3\tlibselinux\t3\n"
        )

    def build(self):
        return subprocess.run(
            ["bash", SCRIPT, self.app, "1.3.3+10", self.root],
            capture_output=True, text=True, timeout=60,
        )

    def test_package_identity_dependencies_and_desktop_launcher(self):
        result = self.build()
        self.assertEqual(result.returncode, 0, result.stderr)
        fields = subprocess.check_output(["dpkg-deb", "-f", self.deb], text=True)
        for field in ("Package: bilisail", "Version: 1.3.3+10", "Architecture: amd64"):
            self.assertIn(field, fields.splitlines())
        for package in ("libc6", "libpcre2-8-0", "libgles2", "bubblewrap", "xdg-dbus-proxy"):
            self.assertIn(package, fields)
        self.assertNotIn("libselinux1", fields)
        self.assertIn("gnome-keyring | libkf5wallet-bin", fields)
        dest = self.root / "installed"
        subprocess.run(["dpkg-deb", "-x", self.deb, dest], check=True)
        self.assertIn("Exec=bilisail", (dest / ENTRY).read_text().splitlines())
        self.assertEqual((dest / ICON).read_bytes(), (PACKAGING / ICON.name).read_bytes())
        launcher = dest / "usr/bin/bilisail"
        self.assertEqual(launcher.resolve(), dest / "opt/bilisail/AppRun")
        env = subprocess.check_output([launcher], text=True).splitlines()
        self.assertIn(f"TEST_GTK={dest}/opt/bilisail/usr/share", env)
        self.assertTrue(self.helper.is_file())

    def test_deb_strips_private_vaapi_and_depends_on_the_host(self):
        for directory in ("usr/bin/lib", "usr/lib"):
            for name in ("libva", "libva-drm", "libva-wayland", "libva-x11"):
                lib = self.app / directory / f"{name}.so.2.2000.0"
                lib.write_text("bundled")
                lib.with_name(f"{name}.so.2").symlink_to(lib.name)
        result = self.build()
        self.assertEqual(result.returncode, 0, result.stderr)
        depends = subprocess.check_output(["dpkg-deb", "-f", self.deb, "Depends"], text=True)
        for package in ("libva2", "libva-drm2", "libva-wayland2", "libva-x11-2"):
            self.assertIn(package, depends)
        dest = self.root / "installed"
        subprocess.run(["dpkg-deb", "-x", self.deb, dest], check=True)
        self.assertFalse(list(dest.rglob("libva*.so*")))
        self.assertEqual((dest / "opt/bilisail" / self.packages).read_text(),
                         "libselinux1:amd64\t3\tlibselinux\t3\n")
        self.assertTrue((self.app / "usr/lib/libva.so.2").is_file())
        self.assertIn("libva2:amd64", (self.app / self.packages).read_text())

    def test_missing_helper_fails_before_publishing(self):
        self.helper.unlink()
        result = self.build()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Missing WebKitGTK component", result.stderr)
        self.assertFalse(self.deb.exists())
