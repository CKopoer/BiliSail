import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from bump_release_version import bump_manifest


class ManifestTests(unittest.TestCase):
    def test_decimal_carry_only_changes_the_top_level_version(self):
        for current, expected in [
            ("0.0.0+0", "0.0.0+1"),
            ("1.3.2+3", "1.3.2+4"),
            ("1.3.2+9", "1.3.3+0"),
            ("1.3.9+9", "1.4.0+0"),
            ("1.9.9+9", "2.0.0+0"),
            ("9.9.9+8", "9.9.9+9"),
        ]:
            with self.subTest(current=current), tempfile.TemporaryDirectory() as temp:
                path = Path(temp, "pubspec.yaml")
                template = "version: {}  # project\r\ndependencies:\r\n  package:\r\n    version: 1.3.2+3\r\n"
                path.write_bytes(template.format(current).encode())
                self.assertEqual(bump_manifest(path), expected)
                self.assertEqual(path.read_bytes(), template.format(expected).encode())

    def test_invalid_or_exhausted_version_preserves_manifest(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp, "pubspec.yaml")
            for field in ["9.9.9+9", "1.2.3+10", "10.0.0+0", "1.2.3", "1.2.3+1\nversion: 1.2.3+2"]:
                with self.subTest(field=field):
                    content = f"version: {field}\n".encode()
                    path.write_bytes(content)
                    with self.assertRaises(ValueError):
                        bump_manifest(path)
                    self.assertEqual(path.read_bytes(), content)


class BranchTests(unittest.TestCase):
    ref = "refs/heads/release/candidate"

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.repo = Path(temp.name, "checkout")
        self.repo.mkdir()
        self.remote = Path(temp.name, "origin.git")
        self.env = {**os.environ, "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1", "LC_ALL": "C"}
        self.git("init", "--bare", str(self.remote))
        self.git("init", "-b", "release/candidate")
        self.git("config", "user.name", "Release Test")
        self.git("config", "user.email", "release@example.invalid")
        self.git("remote", "add", "origin", str(self.remote))
        self.manifest = self.repo / "pubspec.yaml"
        self.manifest.write_text("version: 1.3.2+9\n")
        self.git("add", "pubspec.yaml")
        self.git("commit", "-m", "Release source")
        self.source = self.git("rev-parse", "HEAD")
        self.git("push", "origin", self.ref)

    def git(self, *args):
        return subprocess.run(
            ["git", *args], cwd=self.repo, env=self.env, capture_output=True, text=True, check=True
        ).stdout.strip()

    def bump(self):
        self.git("checkout", "--detach", self.source)
        script = Path(__file__).with_name("bump_release_version.py").resolve()
        return subprocess.run(
            [sys.executable, script], cwd=self.repo, capture_output=True, text=True,
            env={**self.env, "GITHUB_REF": self.ref, "GITHUB_SHA": self.source},
        )

    def test_rebase_preserves_branch_work_and_rerun_is_idempotent(self):
        (self.repo / "feature.txt").write_text("Concurrent work")
        self.git("add", "feature.txt")
        self.git("commit", "-m", "Concurrent feature")
        feature = self.git("rev-parse", "HEAD")
        self.git("push", "origin", self.ref)
        result = self.bump()
        self.assertEqual(result.returncode, 0, result.stderr)
        tip = self.git("--git-dir", str(self.remote), "rev-parse", self.ref)
        self.assertEqual(self.git("show", "-s", "--format=%P", tip), feature)
        self.assertEqual(self.git("diff", "--name-only", feature, tip), "pubspec.yaml")
        self.assertEqual(self.git("show", f"{tip}:pubspec.yaml"), "version: 1.3.3+0")
        result = self.bump()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.git("--git-dir", str(self.remote), "rev-parse", self.ref), tip)

    def test_conflicting_version_aborts_rebase_and_preserves_remote(self):
        self.manifest.write_text("version: 4.0.0+0\n")
        self.git("commit", "-am", "Maintainer version")
        tip = self.git("rev-parse", "HEAD")
        self.git("push", "origin", self.ref)
        result = self.bump()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("CONFLICT", result.stdout)
        self.assertEqual(self.git("--git-dir", str(self.remote), "rev-parse", self.ref), tip)
        self.assertEqual(self.git("status", "--porcelain"), "")
        self.assertFalse((self.repo / ".git/rebase-merge").exists())

    def test_branch_advancing_during_push_rebases_only_the_bump(self):
        self.git("commit", "--allow-empty", "-m", "Concurrent change")
        feature = self.git("rev-parse", "HEAD")
        self.git("push", "origin", "HEAD:refs/heads/incoming")
        # Move the real bare remote ref after it advertised its tip for the first push.
        hook = self.repo / ".git/hooks/pre-push"
        with hook.open("w", newline="\n") as output:
            output.write(f'#!/bin/sh\nif test "$(git --git-dir="$2" rev-parse {self.ref})" = {self.source}; then\n'
                         f'  git --git-dir="$2" update-ref {self.ref} {feature} {self.source}\nfi\n')
        hook.chmod(0o755)
        result = self.bump()
        self.assertEqual(result.returncode, 0, result.stderr)
        tip = self.git("--git-dir", str(self.remote), "rev-parse", self.ref)
        self.assertEqual(self.git("show", "-s", "--format=%P", tip), feature)
        self.assertEqual(self.git("show", f"{tip}:pubspec.yaml"), "version: 1.3.3+0")

    def test_branch_deleted_after_rebase_is_not_recreated(self):
        self.git("commit", "--allow-empty", "-m", "Concurrent change")
        self.git("push", "origin", self.ref)
        hook = self.repo / ".git/hooks/post-rewrite"
        with hook.open("w", newline="\n") as output:
            output.write(f"#!/bin/sh\ngit --git-dir=../origin.git update-ref -d {self.ref}\n")
        hook.chmod(0o755)
        self.assertNotEqual(self.bump().returncode, 0)
        self.assertEqual(self.git("--git-dir", str(self.remote), "for-each-ref", self.ref), "")
