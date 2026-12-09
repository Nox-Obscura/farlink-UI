#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

work="$(mktemp -d)"
sim=''
cleanup() {
    if [[ -n "$sim" ]]; then xcrun simctl shutdown "$sim" || true; fi
    rm -rf -- "$work"
}
trap cleanup EXIT
app="$work/Farlink.app"
out="$PWD/build/chat-captures"
mkdir -p "$app" "$out"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -D CHAT_CAPTURE -swift-version 6 -module-name Farlink -sdk "$sdk" \
    -target "$(uname -m)-apple-ios26.0-simulator" -parse-as-library Sources/*.swift -o "$app/Farlink"
xcrun --sdk iphonesimulator actool Assets.xcassets --compile "$app" --app-icon AppIcon \
    --platform iphonesimulator --minimum-deployment-target 26.0 --target-device iphone \
    --output-partial-info-plist "$work/asset-info.plist"
cp Info.plist "$app/Info.plist"
/usr/libexec/PlistBuddy -c "Merge $work/asset-info.plist" "$app/Info.plist"
plutil -replace CFBundleSupportedPlatforms -json '["iPhoneSimulator"]' "$app/Info.plist"
codesign --force --sign - "$app"

sim="$(xcrun simctl list devices available -j | python3 -c '
import json,sys
devices=json.load(sys.stdin)["devices"]
for name in ["iPhone 16 Pro", "iPhone 17 Pro", "iPhone 17", "iPhone 16"]:
    for runtime, group in devices.items():
        if "iOS-26" in runtime:
            for device in group:
                if device["name"] == name:
                    print(device["udid"]); sys.exit(0)
sys.exit("No supported iOS 26 iPhone simulator is installed")
')"
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool NO
xcrun simctl boot "$sim" || xcrun simctl list devices booted | grep -q "$sim"
xcrun simctl bootstatus "$sim" -b
xcrun simctl status_bar "$sim" override --time '15:26' --dataNetwork wifi \
    --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 80
xcrun simctl install "$sim" "$app"
xcrun simctl ui "$sim" appearance light
xcrun simctl list devices booted > "$out/environment.txt"
bundle='app.farlink.ui-preview'
for state in ${FARLINK_CAPTURE_STATES:-compact focused effort configuration attachments plugins closed active activity-expanded image long offline empty dark}; do
    fixture="$state"
    if [[ "$state" == dark ]]; then
        xcrun simctl ui "$sim" appearance dark
        fixture=compact
    fi
    SIMCTL_CHILD_FARLINK_CHAT_CAPTURE="$fixture" xcrun simctl launch --terminate-running-process "$sim" "$bundle"
    sleep 2.8
    xcrun simctl io "$sim" screenshot "$out/$state.png"
done
