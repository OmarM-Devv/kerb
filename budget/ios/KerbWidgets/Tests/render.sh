#!/bin/bash
# Draws every widget to PNG in an iPhone simulator, without Flutter or an Xcode
# project. Usage: render.sh <output folder>
set -euo pipefail
cd "$(dirname "$0")/.."
out="$1"
mkdir -p "$out"
app="$(mktemp -d)/KerbRender.app"
mkdir "$app"

xcrun --sdk iphonesimulator swiftc -swift-version 5 -parse-as-library \
  -target "$(uname -m)-apple-ios17.0-simulator" \
  Logic/*.swift Shared/*.swift Views/*.swift Tests/RenderApp.swift -o "$app/KerbRender"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.omarm.kerb.render</string>
<key>CFBundleExecutable</key><string>KerbRender</string>
<key>CFBundleName</key><string>KerbRender</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1</string>
<key>CFBundleVersion</key><string>1</string>
<key>MinimumOSVersion</key><string>17.0</string>
<key>UILaunchScreen</key><dict/>
</dict></plist>
PLIST
codesign --force --sign - "$app"

# The newest iPhone there is; started here unless it already runs.
phone=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
phones = [(tuple(map(int, re.findall(r"\d+", runtime))), d["state"] == "Booted", d["udid"])
          for runtime, ds in json.load(sys.stdin)["devices"].items() if "iOS" in runtime
          for d in ds if d["name"].startswith("iPhone")]
print(max(phones)[2])')
xcrun simctl bootstatus "$phone" -b
xcrun simctl install "$phone" "$app"
xcrun simctl launch --console-pty "$phone" dev.omarm.kerb.render | tee "$out/log.txt"
cp "$(xcrun simctl get_app_container "$phone" dev.omarm.kerb.render data)"/Documents/*.png "$out/"
grep -q "DREW ALL" "$out/log.txt"
