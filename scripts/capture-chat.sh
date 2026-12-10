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
xcrun --sdk iphonesimulator actool Assets.xcassets --compile "$app" --app-icon AppIcon --alternate-app-icon AppIconWhite --alternate-app-icon AppIconBlack \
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
for key in DidShowContinuousPathIntroduction DidShowGestureKeyboardIntroduction KeyboardDidShowProductivityTutorial UIKeyboardDidShowInternationalInfoIntroduction; do
    xcrun simctl spawn "$sim" defaults write com.apple.keyboard.preferences "$key" -bool true
done
xcrun simctl spawn "$sim" defaults write com.apple.keyboard.ContinuousPath DidShowContinuousPathIntroduction -bool true
xcrun simctl status_bar "$sim" override --time '15:26' --dataNetwork wifi \
    --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 80
xcrun simctl install "$sim" "$app"
xcrun simctl ui "$sim" appearance light
xcrun simctl list devices booted > "$out/environment.txt"
bundle='app.farlink.ui-preview'
xcrun swiftc scripts/check-screenshot.swift -o "$work/check-screenshot"
for state in ${FARLINK_CAPTURE_STATES:-compact focused effort configuration attachments plugins closed active activity-expanded image long offline empty dark}; do
    fixture="$state"
    if [[ "$state" == dark ]]; then
        xcrun simctl ui "$sim" appearance dark
        fixture=compact
    fi
if [[ "$state" == dark-home ]]; then
        fixture=live-home
        xcrun simctl ui "$sim" appearance dark
    elif [[ "$state" != dark ]]; then
        xcrun simctl ui "$sim" appearance light
    fi
    if [[ "$state" == scroll-replay || "$state" == scroll-reopen ]]; then
        data="$(xcrun simctl get_app_container "$sim" "$bundle" data)/tmp"
        rm -f "$data/farlink-replay-ready" "$data/farlink-replay-start" "$data/farlink-replay-done" "$data/farlink-reopen-done"
        SIMCTL_CHILD_FARLINK_CHAT_CAPTURE="$fixture" xcrun simctl launch --console-pty --terminate-running-process "$sim" "$bundle" >"$out/$state-console.txt" 2>&1 &
        if [[ "$state" == scroll-replay ]]; then
            for second in {1..25}; do
                if [[ -f "$data/farlink-replay-ready" ]]; then break; fi
                sleep 1
            done
            test -f "$data/farlink-replay-ready"
            python3 scripts/record-replay.py "$sim" "$data" "$out"
            cp "$data/scroll-replay.csv" "$data/scroll-replay.txt" "$out/"
            cat "$out/scroll-replay.txt"
            xcrun swiftc -parse-as-library scripts/check-recording.swift -o "$work/check-recording"
            frame_ok=true
            "$work/check-recording" "$out/scroll-replay.mp4" | tee "$out/scroll-replay-frames.txt" || frame_ok=false
            [[ "$(cat "$data/farlink-replay-done")" == passed && "$frame_ok" == true ]]
        else
            for second in {1..30}; do
                if [[ -f "$data/farlink-reopen-done" ]]; then break; fi
                sleep 1
            done
            cp "$data/farlink-reopen-done" "$out/scroll-reopen.txt"
        fi
        xcrun simctl io "$sim" screenshot "$out/$state.png"
        continue
    fi
    file="$out/$state.png"
    captured=false
    for launch in 1 2; do
        if [[ "$state" == rotation-repeat ]]; then
            data="$(xcrun simctl get_app_container "$sim" "$bundle" data)"
            marker="$data/tmp/farlink-rotation-replay"
            launch_log="$out/rotation-repeat-console.txt"
            unlink "$marker" 2>/dev/null || true
            SIMCTL_CHILD_FARLINK_CHAT_CAPTURE="$fixture" xcrun simctl launch --console-pty --terminate-running-process "$sim" "$bundle" >"$launch_log" 2>&1 &
            for wait_step in {1..25}; do
                if [[ -f "$marker" ]]; then break; fi
                sleep 1
            done
            if [[ ! -f "$marker" ]]; then
                tail -60 "$launch_log"
                echo "::error::Rotation replay did not finish all orientation checks"
                exit 1
            fi
        else
            SIMCTL_CHILD_FARLINK_CHAT_CAPTURE="$fixture" xcrun simctl launch --terminate-running-process "$sim" "$bundle"
            sleep 2.8
        fi
        for attempt in 1 2 3 4 5; do
            xcrun simctl io "$sim" screenshot "$file"
            if "$work/check-screenshot" "$file"; then
                captured=true
                break
            fi
            sleep 1
        done
        if $captured; then break; fi
    done
    if ! $captured; then
        xcrun simctl spawn "$sim" log show --last 45s --style compact --predicate 'processImagePath CONTAINS[c] "Farlink"' \
            > "$out/$state-log.txt" 2>&1 || true
        echo "::error::Simulator screenshot never had visible content for $state"
        exit 1
    fi
done
