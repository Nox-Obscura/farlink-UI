#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

work="$(mktemp -d)"
sim=''
simctl() {
    local limit=50
    case "$1" in
        bootstatus) limit=240 ;;
        install|launch|io) limit=150 ;;
    esac
    printf 'Simulator command: %s\n' "$1" >&2
    python3 -c 'import os,signal,subprocess,sys
limit=int(sys.argv[1])
p=subprocess.Popen(["xcrun","simctl",*sys.argv[2:]],start_new_session=True)
try:
    sys.exit(p.wait(timeout=limit))
except subprocess.TimeoutExpired:
    os.killpg(p.pid,signal.SIGKILL)
    p.wait()
    sys.exit("simctl "+sys.argv[2]+" exceeded "+str(limit)+" seconds")' "$limit" "$@"
}
cleanup() {
    if [[ -n "$sim" ]]; then simctl shutdown "$sim" || true; fi
    rm -rf -- "$work"
}
trap cleanup EXIT
app="$work/Farlink.app"
out="$PWD/build/chat-captures"
mkdir -p "$app" "$out"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
minimum="$(plutil -extract MinimumOSVersion raw Info.plist)"
runtime_major="${FARLINK_SIMULATOR_MAJOR:-26}"
xcrun --sdk iphonesimulator swiftc -D CHAT_CAPTURE -swift-version 6 -module-name Farlink -sdk "$sdk" \
    -target "$(uname -m)-apple-ios$minimum-simulator" -parse-as-library Sources/*.swift -o "$app/Farlink"
xcrun --sdk iphonesimulator actool Assets.xcassets --compile "$app" --app-icon AppIcon --alternate-app-icon AppIconWhite --alternate-app-icon AppIconBlack \
    --platform iphonesimulator --minimum-deployment-target "$minimum" --target-device iphone --target-device ipad \
    --output-partial-info-plist "$work/asset-info.plist"
cp Info.plist "$app/Info.plist"
/usr/libexec/PlistBuddy -c "Merge $work/asset-info.plist" "$app/Info.plist"
plutil -replace CFBundleSupportedPlatforms -json '["iPhoneSimulator"]' "$app/Info.plist"
codesign --force --sign - "$app"

sim="$(simctl list devices available -j | python3 -c '
import json,sys
devices=json.load(sys.stdin)["devices"]
major=sys.argv[1]
names = ["iPhone 16 Pro", "iPhone 17 Pro", "iPhone 17", "iPhone 16", "iPhone 15 Pro", "iPhone 15"]
if sys.argv[2] == "ipad":
    names = sorted({d["name"] for group in devices.values() for d in group if d["name"].startswith("iPad")},
                   key=lambda n: ("11-inch" not in n,n))
for name in names:
    for runtime, group in devices.items():
        if runtime.rsplit(".", 1)[-1].startswith("iOS-" + major + "-"):
            for device in group:
                if device["name"] == name:
                    print(device["udid"]); sys.exit(0)
sys.exit("No supported iOS " + major + " iPhone simulator is installed")
' "$runtime_major" "${FARLINK_FORM_FACTOR:-iphone}")"
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool NO
simctl boot "$sim" || simctl list devices booted | grep -q "$sim"
simctl bootstatus "$sim" -b
states="${FARLINK_CAPTURE_STATES:-compact focused effort configuration attachments plugins closed active activity-expanded image long offline empty dark}"
prepare_keyboard=false
for state in $states; do
    case "$state" in
        workspace-tabs|workspace-files|workspace-transfer|profile-settings|cached-images|app-icons|quota-chat|devices|scroll-replay|scroll-reopen|rotation-repeat) ;;
        *) prepare_keyboard=true ;;
    esac
done
if $prepare_keyboard && [[ "$runtime_major" == 26 ]]; then
    for key in DidShowContinuousPathIntroduction DidShowGestureKeyboardIntroduction KeyboardDidShowProductivityTutorial UIKeyboardDidShowInternationalInfoIntroduction; do
        simctl spawn "$sim" defaults write com.apple.keyboard.preferences "$key" -bool true
    done
    simctl spawn "$sim" defaults write com.apple.keyboard.ContinuousPath DidShowContinuousPathIntroduction -bool true
fi
simctl status_bar "$sim" override --time '15:26' --dataNetwork wifi \
    --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 80
simctl install "$sim" "$app"
simctl ui "$sim" appearance light
simctl list devices booted > "$out/environment.txt"
bundle='app.farlink.ui-preview'
xcrun swiftc scripts/check-screenshot.swift -o "$work/check-screenshot"
for state in $states; do
    fixture="$state"
    if [[ "$state" == dark ]]; then
        xcrun simctl ui "$sim" appearance dark
        fixture=compact
    fi
if [[ "$state" == dark-home ]]; then
        fixture=live-home
        if [[ "${capture_appearance:-light}" != dark ]]; then simctl ui "$sim" appearance dark; fi
        capture_appearance=dark
    elif [[ "$state" == dark ]]; then
        capture_appearance=dark
    elif [[ "${capture_appearance:-light}" != light ]]; then
        simctl ui "$sim" appearance light
        capture_appearance=light
    fi
    if [[ "$state" == scroll-replay || "$state" == scroll-reopen ]]; then
        data="$(simctl get_app_container "$sim" "$bundle" data)/tmp"
        rm -f "$data/farlink-replay-ready" "$data/farlink-replay-start" "$data/farlink-replay-done" "$data/farlink-reopen-done"
        SIMCTL_CHILD_FARLINK_EXTERNAL_REPLAY_RECORDING=1 SIMCTL_CHILD_FARLINK_CHAT_CAPTURE="$fixture" simctl launch --terminate-running-process "$sim" "$bundle"
        if [[ "$state" == scroll-replay ]]; then
            for second in {1..25}; do
                if [[ -f "$data/farlink-replay-ready" ]]; then break; fi
                sleep 1
            done
            test -f "$data/farlink-replay-ready"
            xcrun simctl io "$sim" recordVideo --codec=h264 --force "$out/scroll-replay.mp4" >"$out/scroll-replay-recorder.txt" 2>&1 &
            recorder=$!
            sleep 1
            touch "$data/farlink-replay-start"
            for second in {1..70}; do
                if [[ -f "$data/farlink-replay-done" ]]; then break; fi
                sleep 1
            done
            kill -INT "$recorder" 2>/dev/null || true
            wait "$recorder" || true
            cp "$data/scroll-replay.csv" "$data/scroll-replay.txt" "$out/"
            cat "$out/scroll-replay.txt"
            xcrun swiftc -parse-as-library scripts/check-recording.swift -o "$work/check-recording"
            if ! "$work/check-recording" "$out/scroll-replay.mp4" | tee "$out/scroll-replay-frames.txt"; then
                echo "::error::Dynamic simulator footage did not meet the frame or visibility requirement"
                exit 1
            fi
            if [[ "$(cat "$data/farlink-replay-done")" != passed ]]; then
                echo "::error::Transcript geometry assertions failed"
                exit 1
            fi
        else
            for second in {1..70}; do
                if [[ -f "$data/farlink-reopen-done" ]]; then break; fi
                sleep 1
            done
            cp "$data/farlink-reopen-done" "$out/scroll-reopen.txt"
        fi
        simctl io "$sim" screenshot "$out/$state.png"
        continue
    fi
    file="$out/$state.png"
    captured=false
    for launch in 1 2; do
        if [[ "$state" == rotation-repeat ]]; then
            data="$(simctl get_app_container "$sim" "$bundle" data)"
            marker="$data/tmp/farlink-rotation-replay"
            launch_log="$out/rotation-repeat-console.txt"
            unlink "$marker" 2>/dev/null || true
            SIMCTL_CHILD_FARLINK_CHAT_CAPTURE="$fixture" simctl launch --terminate-running-process "$sim" "$bundle" >"$launch_log" 2>&1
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
            SIMCTL_CHILD_FARLINK_CHAT_CAPTURE="$fixture" simctl launch --terminate-running-process "$sim" "$bundle"
            if [[ "$state" == pad-resize ]]; then
                dir="$(simctl get_app_container "$sim" "$bundle" data)/tmp"
                for i in {1..30}; do
                    if [[ -f "$dir/narrow-window" ]]; then break; fi
                    sleep 1
                done
                test -f "$dir/narrow-window"
                simctl io "$sim" screenshot "$out/pad-narrow.png"
                touch "$dir/expand-window"
                sleep 2
            elif [[ "$state" == pad-* ]]; then sleep 6; else sleep 2.8; fi
        fi
        for attempt in 1 2 3 4 5; do
            simctl io "$sim" screenshot "$file"
            if [[ "$state" == pad-resize ]] && cmp -s "$file" "$out/pad-narrow.png"; then
                echo "::error::Compact and restored screenshots are identical"
                exit 1
            fi
            if "$work/check-screenshot" "$file"; then
                captured=true
                break
            fi
            sleep 1
        done
        if $captured; then break; fi
    done
    if ! $captured; then
        simctl spawn "$sim" log show --last 45s --style compact --predicate 'processImagePath CONTAINS[c] "Farlink"' \
            > "$out/$state-log.txt" 2>&1 || true
        echo "::error::Simulator screenshot never had visible content for $state"
        exit 1
    fi
done
