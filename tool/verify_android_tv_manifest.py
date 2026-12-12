"""Verify the app's merged Android manifest or the packaged TV entry from aapt."""

import argparse
from pathlib import Path
import re
import xml.etree.ElementTree as ET

ANDROID = "{http://schemas.android.com/apk/res/android}"
APP = "dev.bilisail.bilisail"
MAIN = APP + ".MainActivity"
PHONE = "android.intent.category.LAUNCHER"
TV = "android.intent.category.LEANBACK_LAUNCHER"
OPTIONAL = {
    "android.software.leanback", "android.hardware.touchscreen",
    "android.hardware.faketouch", "android.hardware.wifi",
}
ALIASES = {APP + ".LauncherDefault": "true", APP + ".LauncherBilibili": "false"}


def verify_features(optional, required):
    missing = OPTIONAL - optional
    if missing or required:
        raise ValueError(f"Missing optional features {sorted(missing)}, required features {sorted(required)}")


def verify_manifest(root):
    """Use the merged XML because aapt badging omits launcher aliases."""
    optional, required = set(), set()
    for feature in root.iter("uses-feature"):
        name = feature.get(ANDROID + "name")
        if name:
            (optional if feature.get(ANDROID + "required") == "false" else required).add(name)
    verify_features(optional, required)
    app = root.find("application")
    if app is None or app.get(ANDROID + "banner") != "@drawable/tv_banner":
        raise ValueError("Missing application TV banner")
    label = app.get(ANDROID + "label")
    if root.get("package") and (root.get("package"), label) not in {
        (APP, "BiliSail"), (APP + ".test", "BiliSail 测试版"),
    }:
        raise ValueError("Wrong application identity")
    launchers = {TV: [], PHONE: []}
    for component in app:
        if component.tag not in ("activity", "activity-alias"):
            continue
        for intent in component.findall("intent-filter"):
            actions = {item.get(ANDROID + "name") for item in intent.findall("action")}
            for category in intent.findall("category"):
                kind = category.get(ANDROID + "name")
                if kind not in launchers:
                    continue
                if ("android.intent.action.MAIN" not in actions or
                        component.get(ANDROID + "exported") != "true" or
                        component.get(ANDROID + "label") != label):
                    raise ValueError("Missing MAIN, export or matching label on launcher")
                launchers[kind].append(component)
    if len(launchers[TV]) != 1:
        raise ValueError("Expected one independent TV launcher")
    activity = launchers[TV][0]
    if (activity.tag != "activity" or activity.get(ANDROID + "name") not in {MAIN, ".MainActivity"} or
            activity.get(ANDROID + "enabled", "true") != "true" or
            activity.get(ANDROID + "launchMode") != "singleTop" or
            activity.get(ANDROID + "screenOrientation") is not None or
            activity.get(ANDROID + "icon") != "@mipmap/ic_tv_launcher" or
            activity.get(ANDROID + "banner") != "@drawable/tv_banner"):
        raise ValueError("Invalid TV launcher activity, orientation or artwork")
    aliases = {}
    for alias in launchers[PHONE]:
        if alias.tag != "activity-alias" or alias.get(ANDROID + "targetActivity") not in {MAIN, ".MainActivity"}:
            raise ValueError("Phone launcher must be a MainActivity alias")
        aliases[alias.get(ANDROID + "name")] = alias.get(ANDROID + "enabled", "true")
    if aliases != ALIASES or len(launchers[PHONE]) != len(ALIASES):
        raise ValueError("Expected two phone icon aliases, only the default initially enabled")


def verify_badging(text):
    """Check required and implied features after packaging and resource shrinking."""
    optional, required, launchers = set(), set(), []
    for line in text.splitlines():
        key, _, payload = line.strip().partition(":")
        fields = dict(re.findall(r"([\w-]+)='([^']*)'", payload))
        if key in ("uses-feature-not-required", "uses-feature", "uses-implied-feature"):
            # Older aapt builds print the feature directly without a name= field.
            name = fields.get("name") or payload.strip().split(" ")[0].strip("'")
            if name.startswith("android."):
                (optional if key == "uses-feature-not-required" else required).add(name)
        if key == "leanback-launchable-activity":
            launchers.append(fields)
    verify_features(optional, required)
    if (len(launchers) != 1 or launchers[0].get("name") != MAIN or
            not launchers[0].get("icon") or not launchers[0].get("banner")):
        raise ValueError("Missing or ambiguous packaged Leanback activity, icon or banner")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path, help="AGP merged AndroidManifest.xml")
    args = parser.parse_args()
    verify_manifest(ET.parse(args.manifest).getroot())
    print("Android TV manifest checks passed.")
