"""Advance the checked-out release's source version on its dispatch branch."""

import os
from pathlib import Path
import re
import subprocess
import sys


def bump_manifest(path):
    manifest = path.read_bytes()
    versions = list(re.finditer(
        rb"(?m)^version:[ \t]+(\S+?)(?:[ \t]+#[^\r\n]*)?[ \t]*\r?$", manifest
    ))
    if len(versions) != 1:
        raise ValueError("Expected one top-level version in pubspec.yaml.")
    field = versions[0]
    current = field[1].decode("utf-8")
    digits = re.fullmatch(r"([0-9])\.([0-9])\.([0-9])\+([0-9])", current)
    if not digits:
        raise ValueError(f"Expected four single digits in x.y.z+N format, got {current!r}.")
    if current == "9.9.9+9":
        raise ValueError("9.9.9+9 is the highest four-digit project version.")
    major, minor, patch, build = f"{int(''.join(digits.groups())) + 1:04d}"
    following = f"{major}.{minor}.{patch}+{build}"
    start, end = field.span(1)
    path.write_bytes(manifest[:start] + following.encode() + manifest[end:])
    return following


def revision(ref):
    return subprocess.check_output(["git", "rev-parse", ref], text=True).strip()


def bump_branch(ref, source):
    if not ref.startswith("refs/heads/") or revision("HEAD") != source:
        raise ValueError("Expected a branch ref and a checkout of the release commit.")
    subprocess.run(["git", "check-ref-format", ref], check=True)
    version = bump_manifest(Path("pubspec.yaml"))
    subprocess.run(
        ["git", "commit", "--only", "-m", f"Bump version to {version}", "--", "pubspec.yaml"],
        check=True,
    )
    bump = revision("HEAD")

    previous_tip = None
    for _ in range(3):
        subprocess.run(["git", "fetch", "--no-tags", "origin", ref], check=True)
        tip = revision("FETCH_HEAD")
        if tip == previous_tip:
            raise RuntimeError(f"Push to {ref} was rejected at {tip}.")
        subprocess.run(["git", "merge-base", "--is-ancestor", source, tip], check=True)
        # Replay just our original commit, even if the branch advanced during a push.
        try:
            subprocess.run(["git", "rebase", "--onto", tip, source, bump], check=True)
        except subprocess.CalledProcessError:
            subprocess.run(["git", "rebase", "--abort"], check=True)
            raise
        rebased = revision("HEAD")
        if rebased == tip:
            print(f"{ref} already contains the bump to {version}.")
            return
        if revision(f"{rebased}^") != tip:
            raise RuntimeError("Expected the rebased version commit directly on the fetched tip.")
        # The parent check allows only a fast-forward. The lease also rules out
        # recreating a branch deleted between fetching its tip and pushing.
        push = ["git", "push", f"--force-with-lease={ref}:{tip}", "origin", f"{rebased}:{ref}"]
        if subprocess.run(push).returncode == 0:
            return
        previous_tip = tip
    raise RuntimeError(f"Could not push the version bump to {ref} after three attempts.")


if __name__ == "__main__":
    try:
        bump_branch(os.environ["GITHUB_REF"], os.environ["GITHUB_SHA"])
    except (ValueError, RuntimeError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
