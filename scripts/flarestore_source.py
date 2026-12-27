"""Prints the source file FlareStore (or AltStore) reads to offer Kerb updates.

Run from budget/ in the release job, after Kerb-unsigned.ipa is built.
"""

import datetime
import json
import os
import pathlib

root = pathlib.Path(__file__).resolve().parent.parent
repo = os.environ["GITHUB_REPOSITORY"]
run = os.environ["RUN_NUMBER"]
version = os.environ["KERB_VERSION"]
date = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
notes = (root / "docs" / "whats-new.txt").read_text(encoding="utf-8").strip()
url = f"https://github.com/{repo}/releases/download/kerb-build-{run}/Kerb-unsigned.ipa"
size = (root / "budget" / "Kerb-unsigned.ipa").stat().st_size
icon = f"https://raw.githubusercontent.com/{repo}/main/budget/assets/icon/kerb-logo.png"
tint = "#1F6F5E"

app = {
    "name": "Kerb",
    "bundleIdentifier": "dev.omarm.kerb",
    "developerName": "Kerb",
    "subtitle": "See what goes on wants",
    "localizedDescription": "A personal finance app, built on Cashew.",
    "iconURL": icon,
    "tintColor": tint,
    "category": "utilities",
    "versions": [
        {
            "version": version,
            "buildVersion": run,
            "date": date,
            "localizedDescription": notes,
            "downloadURL": url,
            "size": size,
            "minOSVersion": "13.0",
        }
    ],
    # The older, flat form of the same facts, for apps that read only that.
    "version": version,
    "versionDate": date,
    "versionDescription": notes,
    "downloadURL": url,
    "size": size,
    "appPermissions": {"entitlements": [], "privacy": {}},
}
print(
    json.dumps(
        {
            "name": "Kerb",
            "identifier": "dev.omarm.kerb.source",
            "subtitle": "Kerb updates",
            "iconURL": icon,
            "tintColor": tint,
            "apps": [app],
            "news": [],
        },
        indent=2,
        ensure_ascii=False,
    )
)
