import SwiftUI
@main struct FarlinkPreview: App {
    @State private var flow = AuthFlow()
    var body: some Scene {
        WindowGroup {
            if ProcessInfo.processInfo.environment["FARLINK_CHAT_CAPTURE"] != nil {
                captureRoot
            } else if let account = flow.session?.account {
                WorkspaceHome(account: account, flow: flow).tint(FarlinkTheme.action)
            } else {
                NavigationStack(path: $flow.path) {
                    WelcomeScreen(flow: flow)
                        .navigationDestination(for: AuthRoute.self) { AuthScreen(route: $0, flow: flow) }
                }
                .tint(FarlinkTheme.action)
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
        return NavigationStack {
            if ["offline-home", "offline-search", "search-closed", "live-home", "projects-home",
                "new-menu", "new-chat", "new-projects", "new-folder"].contains(fixture) {
                WorkspaceOfflineCapture(flow: flow, showSearch: fixture == "offline-search" || fixture == "search-closed",
                                        isOnline: fixture == "live-home" || fixture == "projects-home" || fixture?.hasPrefix("new-") == true)
            } else if fixture == "app-icons" {
                WorkspaceAppearance()
            } else if fixture == "history-cache" {
                WorkspaceHistoryCache(accountID: "fixture", scopes: [])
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
        .tint(FarlinkTheme.action)
    }
}
