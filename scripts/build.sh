#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
build_dir="$project_dir/build"
app_dir="$build_dir/RemoteModelHealthCheck.app"
executable_dir="$app_dir/Contents/MacOS"
swiftc_path="${SWIFTC_PATH:-$(xcrun --find swiftc)}"
sdk_path="${MACOSX_SDK_PATH:-$(xcrun --sdk macosx --show-sdk-path)}"
bundle_identifier="${BUNDLE_ID:-io.github.remote-model-health-check}"

mkdir -p "$executable_dir"
cp "$project_dir/app/Info.plist" "$app_dir/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_identifier" "$app_dir/Contents/Info.plist"

CLANG_MODULE_CACHE_PATH="$build_dir/module-cache" "$swiftc_path" \
    -sdk "$sdk_path" \
    -target arm64-apple-macosx13.0 \
    -O \
    -framework AppKit \
    -framework UserNotifications \
    "$project_dir/src/main.swift" \
    -o "$executable_dir/RemoteModelHealthCheck"

codesign --force --deep --sign - "$app_dir"
echo "Built $app_dir"
