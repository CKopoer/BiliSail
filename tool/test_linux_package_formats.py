"""Exercise the production package fan-out without installing system packages."""

from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("linux-package-formats.sh").resolve()

# The first stage of each format must reach the barrier before any can finish.
WORKERS = r"""
source "$1"
run_stage() {
  echo "$1"
  case "$1" in
    'Build AppImage') echo image > "$LDAI_OUTPUT"; touch "$work/image" ;;
    'Build and validate DEB') touch "$work/deb" ;;
    'Build Flatpak repository') touch "$work/flatpak" ;;
  esac
  until [[ -f "$work/image" && -f "$work/deb" && -f "$work/flatpak" ]]; do
    sleep 0.01
  done
  if [[ "$1" == "$fail" ]]; then return 23; fi
}
fail="$4"
build_linux_formats "$2" "$3" "$3" 1.0.0+1
echo complete
"""


@unittest.skipUnless(sys.platform.startswith("linux"), "Linux package workers")
class ParallelPackageTests(unittest.TestCase):
    def test_all_workers_finish_and_each_failure_blocks_publication(self):
        for fail in ("", "Build AppImage", "Build and validate DEB", "Export Flatpak bundle"):
            with self.subTest(fail=fail), tempfile.TemporaryDirectory(prefix="linux packages ") as temp:
                work = Path(temp)
                (work / "tools").mkdir()
                image = work / "tools/linuxdeploy-x86_64.AppImage"
                image.write_text("#!/bin/sh\necho 4\n")
                image.chmod(0o755)
                result = subprocess.run(
                    ["bash", "-euc", WORKERS, "test", SCRIPT, SCRIPT.parents[1], work, fail],
                    capture_output=True, text=True, timeout=10,
                )
                self.assertEqual(result.returncode, 23 if fail else 0, result)
                for name in ("Build AppImage", "Build and validate DEB", "Export Flatpak bundle"):
                    self.assertEqual(result.stdout.count(name), 1, result)
                self.assertEqual("complete" in result.stdout, not fail)
                self.assertEqual("Validate installed Flatpak Runtime" in result.stdout,
                                 fail != "Export Flatpak bundle")
