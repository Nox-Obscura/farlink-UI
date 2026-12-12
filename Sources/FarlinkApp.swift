import SwiftUI
@main struct FarlinkPreview: App {
    @State private var narrow = false
    @State private var flow = AuthFlow()
    @AppStorage("farlink.accent") private var accent: FarlinkAccent = .teal
    var body: some Scene {
        WindowGroup {
            if ProcessInfo.processInfo.environment["FARLINK_CHAT_CAPTURE"] != nil {
                if ProcessInfo.processInfo.environment["FARLINK_CHAT_CAPTURE"] == "pad-resize" {
                    captureRoot
                        .frame(width: narrow ? 460 : nil)
                        .environment(\.horizontalSizeClass, narrow ? .compact : .regular)
                        .task {
                            try? await Task.sleep(for: .seconds(2))
                            narrow = true
                            let dir = URL.temporaryDirectory
                            let signal = dir.appendingPathComponent("expand-window")
                            try? await Task.sleep(for: .seconds(1))
                            try? Data().write(to: dir.appendingPathComponent("narrow-window"))
                            while !FileManager.default.fileExists(atPath: signal.path) && !Task.isCancelled {
                                try? await Task.sleep(for: .milliseconds(100))
                            }
                            narrow = false
                        }
                } else {
                    captureRoot
                }
            } else if let account = flow.session?.account {
                WorkspaceHome(account: account, flow: flow).environment(\.farlinkAccent, accent.color).tint(accent.color)
            } else {
                NavigationStack(path: $flow.path) {
                    WelcomeScreen(flow: flow)
                        .navigationDestination(for: AuthRoute.self) { AuthScreen(route: $0, flow: flow) }
                }
                .tint(accent.color)
            }
        }
    }
    private var captureRoot: some View {
        let fixture = ProcessInfo.processInfo.environment["FARLINK_CHAT_CAPTURE"]
        let state = WorkspaceState()
        if fixture == "devices" {
            state.devices = [
                .init(id: "current", name: "DEMO-STUDIO", online: true, expires: 1_900_000_000_000, platform: "Windows", authorizedVia: "iPhone"),
                .init(id: "previous", name: "DEMO-STUDIO", online: false, expires: 1_899_000_000_000, platform: "Windows", authorizedVia: "iPhone"),
            ]
        }
        return Group {
            if fixture == "scroll-reopen" {
                ChatReopenCapture(flow: flow)
            } else if ["workspace-tabs", "workspace-files", "workspace-transfer"].contains(fixture) ||
                        fixture?.hasPrefix("banner-") == true || fixture?.hasPrefix("pad-") == true, let account = flow.session?.account {
                WorkspaceHome(account: account, flow: flow)
            } else {
                NavigationStack {
                    if ["offline-home", "offline-search", "search-closed", "live-home", "projects-home",
                        "new-menu", "new-chat", "new-projects", "new-folder"].contains(fixture) {
                        WorkspaceOfflineCapture(flow: flow, showSearch: fixture == "offline-search" || fixture == "search-closed",
                                                isOnline: fixture == "live-home" || fixture == "projects-home" || fixture?.hasPrefix("new-") == true)
                    } else if fixture == "app-icons" {
                        WorkspaceAppearance()
                    } else if fixture == "history-cache" {
                        WorkspaceHistoryCache(accountID: "fixture", scopes: [])
                    } else if fixture == "cached-images" {
                        WorkspaceImageCache(accountID: "fixture", scopes: []) {}
                    } else if fixture == "profile-settings", let account = flow.session?.account {
                        AccountHome(account: account, flow: flow)
                    } else if fixture == "devices" {
                        WorkspaceDevicesPage(state: state, flow: flow)
                    } else if fixture == "settings" {
                        WorkspaceSettings(state: state, checkForUpdate: {})
                    } else if fixture == "notification-settings" {
                        FarlinkNotificationSettings()
                    } else {
                        WorkspaceChat(device: "fixture-device", session: WorkspaceSession(id: "fixture-chat", title: "工作",
                            draft: false, archived: false, project: nil), flow: flow)
                    }
                }
            }
        }
        .environment(\.farlinkAccent, accent.color)
        .tint(accent.color)
    }

}
struct ChatReopenCapture: View {
    let flow: AuthFlow
    @State private var path: [Int] = []

    var body: some View {
        NavigationStack(path: $path) {
            Text("重复打开同一聊天")
                .navigationDestination(for: Int.self) { _ in
                    WorkspaceChat(device: "fixture-device", session: .init(id: "fixture-chat", title: "滚动回归",
                        draft: false, archived: false, project: nil), flow: flow)
                }
        }
        .task {
            let tmp = URL.temporaryDirectory
            let entry = tmp.appendingPathComponent("farlink-reopen-entry")
            for index in 1...3 {
                try? FileManager.default.removeItem(at: entry)
                path = [index]
                for _ in 0..<100 {
                    if FileManager.default.fileExists(atPath: entry.path) { break }
                    try? await Task.sleep(for: .milliseconds(80))
                    if Task.isCancelled { return }
                }
                guard FileManager.default.fileExists(atPath: entry.path) else { return }
                if index != 3 {
                    path = []
                    try? await Task.sleep(for: .milliseconds(450))
                }
            }
            try? Data("passed: 3 entries".utf8).write(to: tmp.appendingPathComponent("farlink-reopen-done"))
        }
    }
}
