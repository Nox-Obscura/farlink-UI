#!/bin/bash
set -euo pipefail
export HOMEBREW_NO_AUTO_UPDATE=1
command -v xcodegen || brew install xcodegen
out="$PWD/build/chat-captures"
id="$(awk '/iPad.*Booted/ { print $(NF-1);exit }' "$out/environment.txt" | tr -d '()')"
test -n "$id"
cd "$(mktemp -d)"
mkdir Host Tests
cat >project.yml <<'YAML'
name: PadCheck
options:
  bundleIdPrefix: app.farlink.preview
settings:
  GENERATE_INFOPLIST_FILE: YES
  TARGETED_DEVICE_FAMILY: "1,2"
  IPHONEOS_DEPLOYMENT_TARGET: "17.0"
targets:
  Host:
    type: application
    platform: iOS
    sources: [Host]
    scheme:
      testTargets: [Tests]
  Tests:
    type: bundle.ui-testing
    platform: iOS
    sources: [Tests]
    dependencies:
      - target: Host
    settings:
      TEST_TARGET_NAME: Host
YAML
echo 'import SwiftUI
@main struct Host: App { var body: some Scene { WindowGroup { Text("UI") } } }' > Host/Host.swift
cat >Tests/Split.swift <<'SWIFT'
import XCTest
final class Split: XCTestCase {
    @MainActor func testRotation() {
        let app = XCUIApplication(bundleIdentifier: "app.farlink.ui-preview")
        func capture(_ name: String) {
            Thread.sleep(forTimeInterval: 1.2)
            let item = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            item.lifetime = .keepAlways
            item.name = name
            add(item)
        }
        app.launchEnvironment["FARLINK_CHAT_CAPTURE"] = "pad-keyboard"
        app.launch()
        capture("portrait")
        XCUIDevice.shared.orientation = .landscapeLeft
        capture("rotated")
        let field = app.keyboards.firstMatch
        if field.waitForExistence(timeout: 4) {
            app.typeText("Farlink")
            capture("input")
        } else {
            XCTFail("No input field")
        }
        XCUIDevice.shared.orientation = .portrait
        capture("portrait-again")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        app.terminate()
        app.launchEnvironment["FARLINK_CHAT_CAPTURE"] = "pad-interactive"
        app.launch()
        let row = app.descendants(matching: .any).matching(identifier: "演示工作").firstMatch
        if row.waitForExistence(timeout: 4) {
            row.tap()
            capture("selected")
        } else { XCTFail("Missing sidebar chat") }
        let settings = app.descendants(matching: .any).matching(identifier: "设置").firstMatch
        if settings.waitForExistence(timeout: 4) {
            settings.tap()
            capture("settings-start")
            XCTAssertTrue(app.staticTexts["选择一项设置以查看详情"].exists)
        } else { XCTFail("Missing settings tab") }
    }
}
SWIFT
xcodegen generate
trap 'if [[ -d Test.xcresult ]]; then xcrun xcresulttool get test-results summary --path Test.xcresult | head -100 > "$out/summary.txt"; xcrun xcresulttool export attachments --path Test.xcresult --output-path "$out/interaction"; fi' EXIT
xcodebuild test -scheme Host -destination "platform=iOS Simulator,id=$id" -parallel-testing-enabled NO -resultBundlePath Test.xcresult -test-timeouts-enabled YES -default-test-execution-time-allowance 60
