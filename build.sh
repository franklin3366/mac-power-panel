#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")" && pwd)"
build_dir="$(mktemp -d /private/tmp/mac-power-panel-build.XXXXXX)"
trap 'rm -rf "$build_dir"' EXIT

app_name='Mac 电源面板.app'
bundle="$build_dir/$app_name"
app_path="$project_dir/$app_name"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"

sdk="$(xcrun --sdk macosx --show-sdk-path)"
target="$(uname -m)-apple-macos14.0"
xcrun swiftc -sdk "$sdk" -target "$target" -swift-version 6 -O \
    -module-cache-path "$build_dir/module-cache" \
    "$project_dir/main.swift" "$project_dir/PanelModel.swift" "$project_dir/PanelView.swift" \
    "$project_dir/PowerSystem.swift" "$project_dir/LidSession.swift" "$project_dir/SleepPlan.swift" \
    -o "$bundle/Contents/MacOS/MacPowerPanel"

xcrun swiftc -sdk "$sdk" -module-cache-path "$build_dir/module-cache" \
    "$project_dir/DrawIcon.swift" -o "$build_dir/draw-icon"
"$build_dir/draw-icon" "$bundle/Contents/Resources/AppIcon.icns"

/bin/cp "$project_dir/Info.plist" "$bundle/Contents/Info.plist"
/bin/cp "$project_dir/LICENSE" "$bundle/Contents/Resources/LICENSE"
/usr/bin/plutil -lint "$bundle/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$bundle"
/usr/bin/codesign --verify --strict "$bundle"

if [[ -d "$app_path" ]]; then
    mv "$app_path" "$build_dir/previous.app"
fi
if ! mv "$bundle" "$app_path"; then
    if [[ -d "$build_dir/previous.app" ]]; then mv "$build_dir/previous.app" "$app_path"; fi
    exit 1
fi
printf '%s\n' "$app_path"
