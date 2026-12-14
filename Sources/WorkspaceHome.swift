import SwiftUI
import UIKit
import VisionKit
import ImageIO
struct WorkspaceDevice: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    var online: Bool
    let expires: Int64
    let platform: String?
    let authorizedVia: String?
    var authorizedAt: Int64? = nil
    var managed: Bool? = nil
    var managedOwner: Bool? = nil

    static let providers = ["codex", "claude", "antigravity"]

    static func provider(_ key: String) -> String {
        providers.dropFirst().first { key.hasSuffix("~" + $0) } ?? "codex"
    }

    static func agentName(_ id: String) -> String {
        switch id {
        case "antigravity": "Antigravity"
        case "claude": "Claude"
        default: "Codex"
        }
    }

    static func computer(_ key: String) -> String {
        let agent = provider(key)
        return agent == "codex" ? key : String(key.dropLast(agent.count + 1))
    }

    static func rpc(_ name: String, on key: String) -> String {
        let agent = provider(key)
        return agent == "codex" ? name : agent + "." + name
    }

    func key(_ agent: String) -> String { agent == "codex" ? id : id + "~" + agent }
}

struct WorkspaceSession: Codable, Identifiable, Hashable, Sendable {
    struct Project: Codable, Hashable, Sendable {
        let id: String
        let name: String
        let assigned: Bool?
    }

    let id: String
    let title: String
    let draft: Bool?
    let archived: Bool?
    let project: Project?
    var updatedAt: Int64? = nil
    var activity: String? = nil

    var activityTime: Int64 {
        let t = updatedAt ?? 0
        return (1_000_000_000..<100_000_000_000).contains(t) ? t * 1000 : t
    }
}

struct WorkspacePairing: Decodable, Sendable {
    let code: String
    let expiresIn: Int
}

private struct HomeChatPreference: Codable, Sendable {
    var pinned = false
    var hidden = false
    var unread = false
}

enum WorkspaceDestination: Hashable {
    case account, devices, search, appearance, historyCache, notifications
    case session(device: String, entry: WorkspaceSession)
}

private struct WorkspaceMemberPlan: Decodable, Sendable { let label: String }

private struct WorkspaceMobileGrant: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
    let authorizedAt: Double
    let online: Bool
    let paused: Bool
    let model: String?
    let lastActive: Double?

    static let hardware: [String: String] = [
        "iPad1,1": "iPad (第 1 代)",
        "iPad11,1": "iPad mini (第 5 代) Wi-Fi",
        "iPad11,2": "iPad mini (第 5 代) Wi-Fi + 蜂窝网络",
        "iPad11,3": "iPad Air (第 3 代) Wi-Fi",
        "iPad11,4": "iPad Air (第 3 代) Wi-Fi + 蜂窝网络",
        "iPad11,6": "iPad (第 8 代) Wi-Fi",
        "iPad11,7": "iPad (第 8 代) Wi-Fi + 蜂窝网络",
        "iPad12,1": "iPad (第 9 代) Wi-Fi",
        "iPad12,2": "iPad (第 9 代) Wi-Fi + 蜂窝网络",
        "iPad13,1": "iPad Air (第 4 代) Wi-Fi",
        "iPad13,10": "iPad Pro 12.9 英寸 (M1) Wi-Fi + 蜂窝网络",
        "iPad13,11": "iPad Pro 12.9 英寸 (M1) Wi-Fi + 蜂窝网络",
        "iPad13,16": "iPad Air (第 5 代) Wi-Fi",
        "iPad13,17": "iPad Air (第 5 代) Wi-Fi + 蜂窝网络",
        "iPad13,18": "iPad (第 10 代) Wi-Fi",
        "iPad13,19": "iPad (第 10 代) Wi-Fi + 蜂窝网络",
        "iPad13,2": "iPad Air (第 4 代) Wi-Fi + 蜂窝网络",
        "iPad13,4": "iPad Pro 11 英寸 (M1) Wi-Fi",
        "iPad13,5": "iPad Pro 11 英寸 (M1) Wi-Fi + 蜂窝网络",
        "iPad13,6": "iPad Pro 11 英寸 (M1) Wi-Fi",
        "iPad13,7": "iPad Pro 11 英寸 (M1) Wi-Fi + 蜂窝网络",
        "iPad13,8": "iPad Pro 12.9 英寸 (M1) Wi-Fi",
        "iPad13,9": "iPad Pro 12.9 英寸 (M1) Wi-Fi",
        "iPad14,1": "iPad mini (第 6 代) Wi-Fi",
        "iPad14,10": "iPad Air 13 英寸 (M2) Wi-Fi",
        "iPad14,11": "iPad Air 13 英寸 (M2) Wi-Fi + 蜂窝网络",
        "iPad14,2": "iPad mini (第 6 代) Wi-Fi + 蜂窝网络",
        "iPad14,3": "iPad Pro 11 英寸 (M2) Wi-Fi",
        "iPad14,4": "iPad Pro 11 英寸 (M2) Wi-Fi + 蜂窝网络",
        "iPad14,5": "iPad Pro 12.9 英寸 (M2) Wi-Fi",
        "iPad14,6": "iPad Pro 12.9 英寸 (M2) Wi-Fi + 蜂窝网络",
        "iPad14,8": "iPad Air 11 英寸 (M2) Wi-Fi",
        "iPad14,9": "iPad Air 11 英寸 (M2) Wi-Fi + 蜂窝网络",
        "iPad15,3": "iPad Air 11 英寸 (M3) Wi-Fi",
        "iPad15,4": "iPad Air 11 英寸 (M3) Wi-Fi + 蜂窝网络",
        "iPad15,5": "iPad Air 13 英寸 (M3) Wi-Fi",
        "iPad15,6": "iPad Air 13 英寸 (M3) Wi-Fi + 蜂窝网络",
        "iPad15,7": "iPad (A16) Wi-Fi",
        "iPad15,8": "iPad (A16) Wi-Fi + 蜂窝网络",
        "iPad16,1": "iPad mini (A17 Pro) Wi-Fi",
        "iPad16,10": "iPad Air 13 英寸 (M4) Wi-Fi",
        "iPad16,11": "iPad Air 13 英寸 (M4) Wi-Fi + 蜂窝网络",
        "iPad16,2": "iPad mini (A17 Pro) Wi-Fi + 蜂窝网络",
        "iPad16,3": "iPad Pro 11 英寸 (M4) Wi-Fi",
        "iPad16,4": "iPad Pro 11 英寸 (M4) Wi-Fi + 蜂窝网络",
        "iPad16,5": "iPad Pro 13 英寸 (M4) Wi-Fi",
        "iPad16,6": "iPad Pro 13 英寸 (M4) Wi-Fi + 蜂窝网络",
        "iPad16,8": "iPad Air 11 英寸 (M4) Wi-Fi",
        "iPad16,9": "iPad Air 11 英寸 (M4) Wi-Fi + 蜂窝网络",
        "iPad17,1": "iPad Pro 11 英寸 (M5) Wi-Fi",
        "iPad17,2": "iPad Pro 11 英寸 (M5) Wi-Fi + 蜂窝网络",
        "iPad17,3": "iPad Pro 13 英寸 (M5) Wi-Fi",
        "iPad17,4": "iPad Pro 13 英寸 (M5) Wi-Fi + 蜂窝网络",
        "iPad19,1": "iPad mini (A20 Pro) Wi-Fi",
        "iPad19,2": "iPad mini (A20 Pro) Wi-Fi + 蜂窝网络",
        "iPad2,1": "iPad (第 2 代) Wi-Fi",
        "iPad2,2": "iPad (第 2 代) Wi-Fi + 蜂窝网络",
        "iPad2,3": "iPad (第 2 代) Wi-Fi + 蜂窝网络",
        "iPad2,4": "iPad (第 2 代) Wi-Fi",
        "iPad2,5": "iPad mini Wi-Fi",
        "iPad2,6": "iPad mini Wi-Fi + 蜂窝网络",
        "iPad2,7": "iPad mini Wi-Fi + 蜂窝网络",
        "iPad3,1": "iPad (第 3 代) Wi-Fi",
        "iPad3,2": "iPad (第 3 代) Wi-Fi + 蜂窝网络",
        "iPad3,3": "iPad (第 3 代) Wi-Fi + 蜂窝网络",
        "iPad3,4": "iPad (第 4 代) Wi-Fi",
        "iPad3,5": "iPad (第 4 代) Wi-Fi + 蜂窝网络",
        "iPad3,6": "iPad (第 4 代) Wi-Fi + 蜂窝网络",
        "iPad4,1": "iPad Air Wi-Fi",
        "iPad4,2": "iPad Air Wi-Fi + 蜂窝网络",
        "iPad4,3": "iPad Air Wi-Fi + 蜂窝网络",
        "iPad4,4": "iPad mini (第 2 代) Wi-Fi",
        "iPad4,5": "iPad mini (第 2 代) Wi-Fi + 蜂窝网络",
        "iPad4,6": "iPad mini (第 2 代) Wi-Fi + 蜂窝网络",
        "iPad4,7": "iPad mini (第 3 代) Wi-Fi",
        "iPad4,8": "iPad mini (第 3 代) Wi-Fi + 蜂窝网络",
        "iPad4,9": "iPad mini (第 3 代) Wi-Fi + 蜂窝网络",
        "iPad5,1": "iPad mini (第 4 代) Wi-Fi",
        "iPad5,2": "iPad mini (第 4 代) Wi-Fi + 蜂窝网络",
        "iPad5,3": "iPad Air (第 2 代) Wi-Fi",
        "iPad5,4": "iPad Air (第 2 代) Wi-Fi + 蜂窝网络",
        "iPad6,11": "iPad (第 5 代) Wi-Fi",
        "iPad6,12": "iPad (第 5 代) Wi-Fi + 蜂窝网络",
        "iPad6,3": "iPad Pro 9.7 英寸 (2016) Wi-Fi",
        "iPad6,4": "iPad Pro 9.7 英寸 (2016) Wi-Fi + 蜂窝网络",
        "iPad6,7": "iPad Pro 12.9 英寸 (2015) Wi-Fi",
        "iPad6,8": "iPad Pro 12.9 英寸 (2015) Wi-Fi + 蜂窝网络",
        "iPad7,1": "iPad Pro 12.9 英寸 (2017) Wi-Fi",
        "iPad7,11": "iPad (第 7 代) Wi-Fi",
        "iPad7,12": "iPad (第 7 代) Wi-Fi + 蜂窝网络",
        "iPad7,2": "iPad Pro 12.9 英寸 (2017) Wi-Fi + 蜂窝网络",
        "iPad7,3": "iPad Pro 10.5 英寸 (2017) Wi-Fi",
        "iPad7,4": "iPad Pro 10.5 英寸 (2017) Wi-Fi + 蜂窝网络",
        "iPad7,5": "iPad (第 6 代) Wi-Fi",
        "iPad7,6": "iPad (第 6 代) Wi-Fi + 蜂窝网络",
        "iPad8,1": "iPad Pro 11 英寸 (2018) Wi-Fi",
        "iPad8,10": "iPad Pro 11 英寸 (2020) Wi-Fi + 蜂窝网络",
        "iPad8,11": "iPad Pro 12.9 英寸 (2020) Wi-Fi",
        "iPad8,12": "iPad Pro 12.9 英寸 (2020) Wi-Fi + 蜂窝网络",
        "iPad8,2": "iPad Pro 11 英寸 (2018) Wi-Fi",
        "iPad8,3": "iPad Pro 11 英寸 (2018) Wi-Fi + 蜂窝网络",
        "iPad8,4": "iPad Pro 11 英寸 (2018) Wi-Fi + 蜂窝网络",
        "iPad8,5": "iPad Pro 12.9 英寸 (2018) Wi-Fi",
        "iPad8,6": "iPad Pro 12.9 英寸 (2018) Wi-Fi",
        "iPad8,7": "iPad Pro 12.9 英寸 (2018) Wi-Fi + 蜂窝网络",
        "iPad8,8": "iPad Pro 12.9 英寸 (2018) Wi-Fi + 蜂窝网络",
        "iPad8,9": "iPad Pro 11 英寸 (2020) Wi-Fi",
        "iPhone1,1": "iPhone 2G",
        "iPhone1,2": "iPhone 3G",
        "iPhone10,1": "iPhone 8",
        "iPhone10,2": "iPhone 8 Plus",
        "iPhone10,3": "iPhone X",
        "iPhone10,4": "iPhone 8",
        "iPhone10,5": "iPhone 8 Plus",
        "iPhone10,6": "iPhone X",
        "iPhone11,2": "iPhone XS",
        "iPhone11,4": "iPhone XS Max",
        "iPhone11,6": "iPhone XS Max",
        "iPhone11,8": "iPhone XR",
        "iPhone12,1": "iPhone 11",
        "iPhone12,3": "iPhone 11 Pro",
        "iPhone12,5": "iPhone 11 Pro Max",
        "iPhone12,8": "iPhone SE (2nd generation)",
        "iPhone13,1": "iPhone 12 mini",
        "iPhone13,2": "iPhone 12",
        "iPhone13,3": "iPhone 12 Pro",
        "iPhone13,4": "iPhone 12 Pro Max",
        "iPhone14,2": "iPhone 13 Pro",
        "iPhone14,3": "iPhone 13 Pro Max",
        "iPhone14,4": "iPhone 13 mini",
        "iPhone14,5": "iPhone 13",
        "iPhone14,6": "iPhone SE (3rd generation)",
        "iPhone14,7": "iPhone 14",
        "iPhone14,8": "iPhone 14 Plus",
        "iPhone15,2": "iPhone 14 Pro",
        "iPhone15,3": "iPhone 14 Pro Max",
        "iPhone15,4": "iPhone 15",
        "iPhone15,5": "iPhone 15 Plus",
        "iPhone16,1": "iPhone 15 Pro",
        "iPhone16,2": "iPhone 15 Pro Max",
        "iPhone17,1": "iPhone 16 Pro",
        "iPhone17,2": "iPhone 16 Pro Max",
        "iPhone17,3": "iPhone 16",
        "iPhone17,4": "iPhone 16 Plus",
        "iPhone17,5": "iPhone 16e",
        "iPhone18,1": "iPhone 17 Pro",
        "iPhone18,2": "iPhone 17 Pro Max",
        "iPhone18,3": "iPhone 17",
        "iPhone18,4": "iPhone Air",
        "iPhone18,5": "iPhone 17e",
        "iPhone19,2": "iPhone 18 Pro",
        "iPhone19,3": "iPhone 18 Pro Max",
        "iPhone19,4": "iPhone Duo",
        "iPhone19,7": "iPhone 18 Pro Max",
        "iPhone2,1": "iPhone 3GS",
        "iPhone3,1": "iPhone 4",
        "iPhone3,2": "iPhone 4",
        "iPhone3,3": "iPhone 4",
        "iPhone4,1": "iPhone 4s",
        "iPhone5,1": "iPhone 5",
        "iPhone5,2": "iPhone 5",
        "iPhone5,3": "iPhone 5c",
        "iPhone5,4": "iPhone 5c",
        "iPhone6,1": "iPhone 5s",
        "iPhone6,2": "iPhone 5s",
        "iPhone7,1": "iPhone 6+",
        "iPhone7,2": "iPhone 6",
        "iPhone8,1": "iPhone 6s",
        "iPhone8,2": "iPhone 6s+",
        "iPhone8,4": "iPhone SE",
        "iPhone9,1": "iPhone 7",
        "iPhone9,2": "iPhone 7 Plus",
        "iPhone9,3": "iPhone 7",
        "iPhone9,4": "iPhone 7 Plus",
    ]

    static func hardwareName(_ value: String?) -> String? {
        guard let value else { return nil }
        for family in ["iPad", "iPhone"] {
            if value.hasPrefix(family + " (" + family), value.hasSuffix(")") {
                return hardware[String(value.dropFirst(family.count + 2).dropLast())]
            }
            if value.hasPrefix(family + " ") {
                return hardware[family + String(value.dropFirst(family.count + 1))]
            }
        }
        return hardware[value]
    }

    var displayModel: String? { Self.hardwareName(model) ?? model }
    var displayName: String {
        if let tablet = Self.hardwareName(name) { return tablet }
        return name == "iPhone" || name == "iPad" ? displayModel ?? name : name
    }
}

private struct WorkspaceMobileRoster: Decodable, Sendable {
    let active: Int
    let limit: Int?
    let devices: [WorkspaceMobileGrant]
}

private struct WorkspaceSharedReviewPresenter: ViewModifier {
    let flow: AuthFlow
    let enabled: Bool
    func body(content: Content) -> some View { content }
}
@MainActor @Observable final class WorkspaceState {
    func historyScopes(_ account: String) -> [ChatDiskCache.Scope] { [] }
    var devices: [WorkspaceDevice] = []
    var selected: String?
    var sessions: [WorkspaceSession] = []
    var loading = false
    var error: String?
    var pairing: WorkspacePairing?
    var deviceBusy = false
    var connectionUnconfirmed = true
    var chatConnectionError: String?
    private var catalogs: [String: [WorkspaceSession]] = [:]
    private var observedDevices: Set<String> = []
    private var chatPreferences: [String: HomeChatPreference] = [:]
    var agents: [String: [String]] = [:]
    var device: WorkspaceDevice? { devices.first { $0.id == selected.map(WorkspaceDevice.computer) } }

    func refresh(_ flow: AuthFlow, selecting id: String? = nil, syncChat: String? = nil, foreground: Bool = false, paired: Bool = false, rediscoverAgents: Bool = false) async {
        if let id {
            selected = id
            applyCatalog([.init(id: "sample", title: id.hasSuffix("~antigravity") ? "模型接入测试" : id.hasSuffix("~claude") ? "设计说明" : "演示工作", draft: false,
                archived: false, project: .init(id: "sample-project", name: "样例项目", assigned: true))], device: id)
        }
        guard devices.isEmpty, selected == nil else { return }
        selected = "demo-studio"
        devices = [.init(id: "demo-studio", name: "DEMO-STUDIO", online: true, expires: 1_900_000_000_000,
                         platform: "Windows", authorizedVia: "iPhone")]
        if ProcessInfo.processInfo.environment["FARLINK_CHAT_CAPTURE"]?.hasPrefix("pad-") == true {
            devices.append(.init(id: "demo-notebook", name: "Notebook", online: true, expires: 1_900_000_000_000,
                                 platform: "Windows", authorizedVia: "iPad"))
            agents = ["demo-studio": ["codex","claude"], "demo-notebook": ["codex","claude","antigravity"]]
        }
        connectionUnconfirmed = false
        applyCatalog([.init(id: "demo-chat", title: "演示工作", draft: false, archived: false,
                            project: .init(id: "demo-project", name: "Farlink", assigned: true))], device: "demo-studio")
    }
    func makePairing(_ flow: AuthFlow) async { pairing = .init(code: "DEMO-CODE", expiresIn: 600) }
    func revoke(_ id: String, using flow: AuthFlow) async { devices.removeAll { $0.id == id } }
    private func saveLibrary(_ account: String) async {}
    func remember(_ entry: WorkspaceSession, device: String, account: String) async {
        if !sessions.contains(where: { $0.id == entry.id }) { sessions.insert(entry, at: 0) }
    }
    func changeChat(_ entry: WorkspaceSession, device: String, title: String?, flow: AuthFlow) async throws {
        guard let index = sessions.firstIndex(where: { $0.id == entry.id }) else { return }
        if let title {
            sessions[index] = .init(id: entry.id, title: title, draft: entry.draft, archived: entry.archived,
                                    project: entry.project, updatedAt: entry.updatedAt, activity: entry.activity)
        } else { sessions.remove(at: index) }
    }

    fileprivate func preference(for entry: WorkspaceSession, device: String) -> HomeChatPreference {
        chatPreferences[device + "/" + entry.id] ?? HomeChatPreference()
    }

    fileprivate func setPreference(_ entry: WorkspaceSession, device: String, account: String,
                                   update: (inout HomeChatPreference) -> Void) async {
        let key = device + "/" + entry.id
        var value = preference(for: entry, device: device)
        update(&value)
        chatPreferences[key] = value
        await saveLibrary(account)
    }

    fileprivate func markRead(_ entry: WorkspaceSession, device: String, account: String) async {
        guard preference(for: entry, device: device).unread else { return }
        await setPreference(entry, device: device, account: account) { $0.unread = false }
    }

    fileprivate func applyCatalog(_ entries: [WorkspaceSession], device: String) {
        let previous = Dictionary((catalogs[device] ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if !observedDevices.insert(device).inserted {
            for entry in entries where entry.activity == "completed" {
                guard let earlier = previous[entry.id] else {
                    // A newly indexed older chat should not look like fresh activity.
                    guard let updatedAt = entry.updatedAt, updatedAt > Int64(Date().timeIntervalSince1970 * 1000) - 120_000 else { continue }
                    let key = device + "/" + entry.id
                    chatPreferences[key, default: HomeChatPreference()].unread = true
                    continue
                }
                let newer = (entry.updatedAt ?? 0) > (earlier.updatedAt ?? 0)
                guard newer || earlier.activity == "running" else { continue }
                let key = device + "/" + entry.id
                chatPreferences[key, default: HomeChatPreference()].unread = true
            }
        }
        let ordered = entries.sorted { $0.activityTime > $1.activityTime }
        catalogs[device] = ordered
        if selected == device { sessions = ordered }
    }

    func visibleSessions(device: String) -> [WorkspaceSession] {
        sessions.enumerated().filter { !preference(for: $0.element, device: device).hidden }
            .sorted { a, b in
                let first = preference(for: a.element, device: device).pinned
                let second = preference(for: b.element, device: device).pinned
                if first != second { return first }
                let left = a.element.activityTime, right = b.element.activityTime
                return left == right ? a.offset < b.offset : left > right
            }.map(\.element)
    }
}
struct WorkspaceHome: View {
    let account: FarlinkAccount
    let flow: AuthFlow
    var checkForUpdate: (@MainActor () async -> Void)? = nil
    @Environment(\.scenePhase) private var scenePhase
    @State private var state = WorkspaceState()
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var chatDetail: WorkspaceDestination?
    @State private var settingDetail: WorkspaceDestination?
    @State private var chatColumns: NavigationSplitViewVisibility = .all
    @State private var settingColumns: NavigationSplitViewVisibility = .all
    @State private var chatColumn: NavigationSplitViewColumn = .sidebar
    @State private var settingColumn: NavigationSplitViewColumn = .sidebar
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    @State private var tab = WorkspaceTab.codex
    @State private var codexPath: [WorkspaceDestination] = []
    @State private var settingsPath: [WorkspaceDestination] = []
    @State private var foregroundSync = false
    @State private var hasActivated = false
    @State private var resumeSync = false

    private var isSearching: Bool { tab == .codex && codexPath.last == .search }

    private var bannerText: String? {
        if foregroundSync, state.loading {
            return state.connectionUnconfirmed ? "正在连接 Farlink…" : "正在同步信息…"
        }
        return state.chatConnectionError ?? state.error
    }

    var body: some View {
        tabs
        .onChange(of: sizeClass) { _, size in
            guard isPad else { return }
            if size == .compact {
                chatColumn = chatDetail == nil ? .sidebar : .detail
                settingColumn = settingDetail == nil ? .sidebar : .detail
            }
        }
        .onChange(of: state.selected) { _, key in
            if case let .session(device, _) = chatDetail, device != key {
                chatDetail = nil
                chatColumn = .sidebar
                chatColumns = .all
            }
        }
        .overlay(alignment: .top) {
            FarlinkStatusBanner(text: bannerText, busy: foregroundSync && state.loading, hidden: isSearching)
                .padding(.top, 54)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .background { resumeSync = true }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await flow.refreshProfile() }
        }
        .modifier(WorkspaceSharedReviewPresenter(flow: flow, enabled: scenePhase == .active &&
            state.devices.contains(where: { $0.managedOwner == true })))
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            if !hasActivated || resumeSync {
                foregroundSync = true
                state.chatConnectionError = nil
                let target = isPad ? chatDetail : codexPath.last
                var focus: String?
                if case let .session(device, entry)? = target, device == state.selected { focus = entry.id }
                await state.refresh(flow, syncChat: focus, foreground: true)
                guard !Task.isCancelled else { return }
                foregroundSync = false
                hasActivated = true
                resumeSync = false
            }
            #if CHAT_CAPTURE
            let fixture = ProcessInfo.processInfo.environment["FARLINK_CHAT_CAPTURE"]
            if let fixture, fixture.hasPrefix("pad-") {
                guard fixture != "pad-interactive" else { return }
                if fixture.hasPrefix("pad-settings") {
                    tab = .settings
                    settingColumns = .all
                    settingColumn = .sidebar
                    if fixture == "pad-settings-detail" { settingDetail = .appearance }
                } else if fixture != "pad-empty", let first = state.sessions.first, let key = state.selected {
                    openSession(key, first)
                    if fixture == "pad-sidebar" { chatColumns = .detailOnly }
                    if fixture == "pad-switch" || fixture == "pad-antigravity" {
                        try? await Task.sleep(for: .milliseconds(350))
                        chatColumns = .detailOnly
                        try? await Task.sleep(for: .milliseconds(350))
                        await state.refresh(flow, selecting: fixture == "pad-antigravity" ? "demo-notebook~antigravity" : "demo-notebook~claude")
                        if let next = state.sessions.first, let selected = state.selected { openSession(selected, next) }
                    }
                }
                if fixture == "pad-landscape" {
                    try? await Task.sleep(for: .milliseconds(600))
                    UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?
                        .requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { error in
                            print("Geometry request failed", error.localizedDescription)
                        }
                }
                return
            }
            if fixture == "workspace-files" || fixture == "workspace-transfer" {
                tab = fixture == "workspace-files" ? .files : .transfer
                return
            }
            if fixture?.hasPrefix("banner-") == true {
                if fixture == "banner-settings" { tab = .settings }
                if fixture == "banner-search" { codexPath = [.search] }
                state.error = "Farlink 服务暂时不可用。"
                return
            }
            #endif
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(16)) } catch { return }
                if !state.loading { await state.refresh(flow) }
            }
        }
    }

    private var selectedTab: Binding<WorkspaceTab> {
        Binding(get: { tab }, set: { selected in
            if selected == .settings {
                settingsPath.removeAll()
                settingDetail = nil
                settingColumn = .sidebar
                settingColumns = .all
            }
            tab = selected
        })
    }

    @ViewBuilder
    private var tabs: some View {
        if isPad {
            switch tab {
            case .codex: codexTab
            case .settings: settingsTab
            case .transfer: WorkspaceTransfer(state: state, flow: flow).safeAreaInset(edge: .bottom) { returnToChats }
            case .files:
                NavigationStack {
                    WorkspaceEmptyPage(title: "文件", message: "文件尚未开放", icon: "OpenAIFile")
                }.safeAreaInset(edge: .bottom) { returnToChats }
            }
        } else if #available(iOS 18, *) {
            TabView(selection: selectedTab) {
                Tab("Codex", image: "OpenAICode", value: WorkspaceTab.codex) {
                    codexTab
                }
                Tab("互传", image: "OpenAICompareArrows", value: WorkspaceTab.transfer) {
                    WorkspaceTransfer(state: state, flow: flow)
                }
                Tab("文件", image: "OpenAIFile", value: WorkspaceTab.files) {
                    NavigationStack {
                        WorkspaceEmptyPage(title: "文件", message: "文件尚未开放", icon: "OpenAIFile")
                    }
                }
                Tab(value: WorkspaceTab.settings, role: isPad ? nil : .search) {
                    settingsTab
                } label: {
                    Label {
                        Text("设置")
                    } icon: {
                        if let avatar = FarlinkAvatar.tabImage(flow.profile?.avatar) {
                            Image(uiImage: avatar).renderingMode(.original)
                        } else {
                            Image("OpenAIUser")
                        }
                    }
                }
            }
        } else {
            TabView(selection: selectedTab) {
                codexTab
                .tabItem { Label("Codex", image: "OpenAICode") }
                .tag(WorkspaceTab.codex)
                WorkspaceTransfer(state: state, flow: flow)
                    .tabItem { Label("互传", image: "OpenAICompareArrows") }
                    .tag(WorkspaceTab.transfer)
                NavigationStack {
                    WorkspaceEmptyPage(title: "文件", message: "文件尚未开放", icon: "OpenAIFile")
                }
                .tabItem { Label("文件", image: "OpenAIFile") }
                .tag(WorkspaceTab.files)
                settingsTab
                .tabItem { Label("设置", image: "OpenAISettingsCog") }
                .tag(WorkspaceTab.settings)
            }
        }
    }

    private var returnToChats: some View {
        Button {
            chatColumn = .sidebar
            chatColumns = .all
            selectedTab.wrappedValue = .codex
        } label: {
            Label("聊天", image: "OpenAIChat").font(.headline)
                .padding(.horizontal, 12).frame(minHeight: 40)
        }
        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.vertical, 8)
    }

    private var selectedChatKey: [String] {
        guard case let .session(device, entry) = chatDetail else { return [] }
        return [device, entry.id]
    }

    @ViewBuilder private var codexTab: some View {
        if isPad {
            NavigationSplitView(columnVisibility: $chatColumns, preferredCompactColumn: $chatColumn) {
                NavigationStack(path: Binding(get: { codexPath }, set: { path in
                    if case let .session(device, entry) = path.last {
                        openSession(device, entry)
                    } else { codexPath = path }
                })) {
                    destinations(WorkspaceDashboard(state: state, flow: flow, selectedChatKey: selectedChatKey, padTab: selectedTab, openSession: openSession))
                }
                .navigationSplitViewColumnWidth(min: 255, ideal: 300, max: 365)
            } detail: {
                NavigationStack {
                    if let chatDetail {
                        destination(chatDetail).id(selectedChatKey)
                    } else {
                        placeholder("OpenAIChat", "选择一个会话以开始")
                    }
                }
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            NavigationStack(path: $codexPath) {
                destinations(WorkspaceDashboard(state: state, flow: flow, openSession: openSession))
            }
        }
    }

    @ViewBuilder private var settingsTab: some View {
        if isPad {
            NavigationSplitView(columnVisibility: $settingColumns, preferredCompactColumn: $settingColumn) {
                WorkspaceSettings(state: state, checkForUpdate: checkForUpdate,
                    selection: Binding(get: { settingDetail }, set: { choice in
                        settingDetail = choice
                        settingColumn = .detail
                        settingColumns = .all
                    }))
                    .listStyle(.insetGrouped)
                    .safeAreaInset(edge: .bottom) { returnToChats }
                    .navigationSplitViewColumnWidth(min: 270, ideal: 320, max: 390)
            } detail: {
                NavigationStack {
                    if let settingDetail {
                        destination(settingDetail)
                    } else {
                        placeholder("OpenAISettingsCog", "选择一项设置以查看详情")
                    }
                }.id(settingDetail)
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            NavigationStack(path: $settingsPath) {
                destinations(WorkspaceSettings(state: state, checkForUpdate: checkForUpdate))
            }
        }
    }

    private func placeholder(_ image: String, _ text: String) -> some View {
        VStack(spacing: 14) {
            Image(image).resizable().scaledToFit().frame(width: 52, height: 52)
            Text(text).font(.headline)
        }.foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func destinations<Content: View>(_ content: Content) -> some View {
        content.navigationDestination(for: WorkspaceDestination.self) { target in destination(target) }
    }

    @ViewBuilder private func destination(_ target: WorkspaceDestination) -> some View {
            switch target {
            case .account: AccountHome(account: account, flow: flow)
            case .devices: WorkspaceDevicesPage(state: state, flow: flow)
            case .appearance: WorkspaceAppearance()
            case .historyCache: WorkspaceHistoryCache(accountID: account.id, scopes: state.historyScopes(account.id))
            case .notifications: FarlinkNotificationSettings()
            case .search:
                WorkspaceSearch(sessions: state.sessions, device: state.selected, accountID: account.id) { device, session in
                    if state.preference(for: session, device: device).hidden {
                        Button("恢复到主页", systemImage: "eye") {
                            Task { await state.setPreference(session, device: device, account: account.id) { $0.hidden = false } }
                        }
                    }
                }
            case let .session(device, entry):
                WorkspaceChat(device: device, session: entry, flow: flow, openSession: openSession)
                    .onPreferenceChange(ChatConnectionNotice.self) { notice in
                        if tab == .codex, codexPath.last == target || chatDetail == target { state.chatConnectionError = notice }
                    }
                    .task { await state.markRead(entry, device: device, account: account.id) }
                    .onDisappear {
                        state.chatConnectionError = nil
                        Task { await state.markRead(entry, device: device, account: account.id) }
                    }
            }
    }

    private func openSession(_ device: String, _ entry: WorkspaceSession) {
        if isPad {
            chatDetail = .session(device: device, entry: entry)
            chatColumn = .detail
            chatColumns = .all
        } else {
            codexPath.append(.session(device: device, entry: entry))
        }
        Task { await state.remember(entry, device: device, account: account.id) }
    }
}

private enum WorkspaceTab: Hashable {
    case codex, transfer, files, settings
}

struct WorkspaceEmptyPage: View {
    let title: String
    let message: String
    let icon: String

    var body: some View {
        VStack(spacing: 18) {
            Image(icon).resizable().scaledToFit()
                .frame(width: 68, height: 68)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(message).font(.title2.bold()).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(title)
    }
}

private struct WorkspaceDashboard: View {
    let state: WorkspaceState
    let flow: AuthFlow
    let openSession: (String, WorkspaceSession) -> Void
    @State private var projectsExpanded = false
    @State private var recentExpanded = true
    @State private var expandedProjects: Set<String> = []
    @State private var creation: WorkspaceCreation?
    @State private var nextCreation: WorkspaceCreation?
    @State private var creatingSession = false
    @Environment(\.farlinkAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var renaming: WorkspaceSession?
    @State private var archive: WorkspaceSession?
    @State private var newTitle = ""
    @State private var actionError: String?
    @State private var actionInProgress = false

    private let selectedChatKey: [String]
    private let padTab: Binding<WorkspaceTab>?

    init(state: WorkspaceState, flow: AuthFlow, selectedChatKey: [String] = [], padTab: Binding<WorkspaceTab>? = nil, openSession: @escaping (String, WorkspaceSession) -> Void) {
        self.selectedChatKey = selectedChatKey
        self.padTab = padTab
        self.state = state
        self.flow = flow
        self.openSession = openSession
        #if CHAT_CAPTURE
        switch ProcessInfo.processInfo.environment["FARLINK_CHAT_CAPTURE"] {
        case "projects-home":
            _projectsExpanded = State(initialValue: true)
            _expandedProjects = State(initialValue: ["fixture-project"])
        default: break
        }
        #endif
    }
    private var projectChoices: [WorkspaceSession.Project] {
        var seen = Set<String>()
        return state.sessions.compactMap(\.project).filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let padTab {
                    Button { padTab.wrappedValue = .transfer } label: {
                        Label("互传", image: "OpenAICompareArrows").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                    Button { padTab.wrappedValue = .files } label: {
                        Label("文件", image: "OpenAIFile").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                    Divider()
                }
                if let device = state.device, state.devices.count > 1 || (device.online && !state.connectionUnconfirmed) || !state.sessions.isEmpty {
                    catalog(device)
                } else if state.loading && state.sessions.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 56)
                } else {
                    ContentUnavailableView {
                        Label(state.devices.isEmpty ? "尚未连接电脑" : state.connectionUnconfirmed ? "连接状态无法确认" : "电脑离线", image: "OpenAIDesktop")
                    } description: {
                        Text(state.devices.isEmpty ? "配对后可查看电脑上的 Codex 会话。" : "启动电脑上的 Farlink 连接程序。")
                    } actions: {
                        NavigationLink("管理设备", value: WorkspaceDestination.devices).farlinkGlassButton()
                    }
                    .frame(minHeight: 340)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 9)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Image("FarlinkWordmark").resizable().scaledToFit().frame(width: UIDevice.current.userInterfaceIdiom == .pad ? 94 : 128)
                    .accessibilityLabel("Farlink")
            }
            .farlinkHideSharedBackground()
            ToolbarItemGroup(placement: .topBarTrailing) {
                if padTab == nil {
                    Button { creation = .menu } label: {
                        Image("OpenAIHomePlus").resizable().scaledToFit().frame(width: 24, height: 24)
                            .accessibilityLabel("新建")
                    }
                    .disabled(state.connectionUnconfirmed || state.device?.online != true || creatingSession)
                }
                NavigationLink(value: WorkspaceDestination.search) {
                    Label("搜索", image: "OpenAISearch")
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let padTab {
                HStack(spacing: 10) {
                    Button { creation = .menu } label: {
                        HStack(spacing: 6) {
                            Image("OpenAIHomePlus").resizable().scaledToFit().frame(width: 21, height: 21)
                            Text("聊天").font(.headline)
                        }.padding(.horizontal, 15).frame(height: 46)
                            .foregroundStyle(.white).background(accent, in: Capsule())
                    }
                    .accessibilityLabel("新建聊天")
                    .disabled(state.connectionUnconfirmed || state.device?.online != true || creatingSession)
                    Spacer(minLength: 0)
                    Button { padTab.wrappedValue = .settings } label: {
                        FarlinkAvatar(imageData: flow.profile?.avatar).frame(width: 40, height: 40)
                            .padding(4).background(.regularMaterial, in: Circle())
                    }.accessibilityLabel("设置")
                }
                .buttonStyle(.plain).padding(.horizontal, 20).padding(.vertical, 10)
                .background(.bar)
            }
        }
        .refreshable { await state.refresh(flow, rediscoverAgents: true) }
        #if CHAT_CAPTURE
        .task {
            switch ProcessInfo.processInfo.environment["FARLINK_CHAT_CAPTURE"] {
            case "new-menu": creation = .menu
            case "new-chat": creation = .chat
            case "new-projects": creation = .chat
            case "new-folder": creation = .folders
            default: break
            }
        }
        #endif
        .alert("重命名聊天", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
               presenting: renaming) { entry in
            TextField("聊天标题", text: $newTitle)
            Button("保存") { Task { await change(entry, title: newTitle.trimmingCharacters(in: .whitespacesAndNewlines)) } }
                .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || newTitle.count > 120)
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("归档聊天？", isPresented: Binding(get: { archive != nil }, set: { if !$0 { archive = nil } }),
                            titleVisibility: .visible, presenting: archive) { entry in
            Button("归档", role: .destructive) { Task { await change(entry, title: nil) } }
            Button("取消", role: .cancel) {}
        }
        .overlay(alignment: .top) { FarlinkStatusBanner(text: actionError, onDismiss: { actionError = nil }) }
        .sheet(item: $creation, onDismiss: {
            if let next = nextCreation { nextCreation = nil; creation = next }
        }) { step in
            switch step {
            case .menu:
                creationSheet("新建") {
                    creationRow("新建对话", icon: "OpenAIChat") { advance(to: .chat) }
                    if WorkspaceDevice.provider(state.selected ?? "") == "codex" {
                        creationRow("新建项目", icon: "OpenAIFolder") { advance(to: .folders) }
                    }
                }
            case .chat:
                creationSheet("新建对话") {
                    creationRow("在默认工作区新建", icon: "OpenAIDesktop") { submitCreation(["projectId": "default"]) }
                    Picker(selection: Binding(get: { "" }, set: { projectID in
                        if !projectID.isEmpty { submitCreation(["projectId": projectID]) }
                    })) {
                        Text(projectChoices.isEmpty ? "暂无项目" : "选择项目").tag("")
                        ForEach(projectChoices, id: \.id) { project in
                            Text(project.name).lineLimit(1).tag(project.id)
                        }
                    } label: {
                        Label("在现有项目新建", image: "OpenAIFolder")
                    }
                    .pickerStyle(.menu)
                    .disabled(projectChoices.isEmpty)
                }
            case .folders:
                NavigationStack {
                    WorkspaceFolderPicker(folder: nil, load: loadProjectFolders, create: submitCreation)
                        .navigationDestination(for: WorkspaceProjectFolder.self) { folder in
                            WorkspaceFolderPicker(folder: folder, load: loadProjectFolders, create: submitCreation)
                        }
                }
                .presentationDetents([.large])
            }
        }
    }

    private func advance(to next: WorkspaceCreation) {
        nextCreation = next
        creation = nil
    }

    private func creationSheet<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            List(content: content).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.height(220), .medium])
        .presentationDragIndicator(.visible)
    }

    private func creationRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, image: icon).frame(maxWidth: .infinity, alignment: .leading) }
    }

    private func submitCreation(_ params: [String: String]) {
        creation = nil
        Task { await createSession(params) }
    }

    private func loadProjectFolders(_ params: [String: String]) async throws -> WorkspaceFolderReply {
        let entries = params["folderId"] == nil ? ["默认工作区", "设计资料", "示例项目"] : ["子项目", "交互原型"]
        return .init(folders: entries.enumerated().map { .init(id: "fixture-folder-" + String($0.offset), name: $0.element) })
    }

    private func createSession(_ params: [String: String]) async {
        guard let device = state.device else { return }
        openSession(device.id, .init(id: "fixture-new", title: "新会话", draft: true, archived: false, project: nil))
    }

    private func catalog(_ device: WorkspaceDevice) -> some View {
        let key = state.selected ?? device.id
        let multi = state.devices.count > 1
        let label = environmentTitle(device) + ((state.agents[device.id]?.count ?? 1) > 1 || WorkspaceDevice.provider(key) != "codex"
            ? (" · " + WorkspaceDevice.agentName(WorkspaceDevice.provider(key))) : "")
        return VStack(alignment: .leading, spacing: 12) {
            if multi || (state.agents[device.id]?.count ?? 1) > 1 {
                Menu {
                    ForEach(state.devices) { pc in
                        let options = state.agents[pc.id] ?? ["codex"]
                        if multi && options.count > 1 {
                            Section(environmentTitle(pc)) {
                                ForEach(options, id: \.self) { agent in
                                    environmentButton(pc, agent, key, false)
                                }
                            }
                        } else {
                            ForEach(options, id: \.self) { agent in
                                environmentButton(pc, agent, key, multi)
                            }
                        }
                    }
                    NavigationLink("管理设备", value: WorkspaceDestination.devices)
                } label: { Label(label, image: "OpenAIDesktop") }
                .font(.subheadline)
            } else {
                Label(label, image: "OpenAIDesktop").font(.subheadline).foregroundStyle(.tint)
            }
            if !device.online || state.connectionUnconfirmed {
                Text((state.connectionUnconfirmed ? "连接状态无法确认" : "电脑离线") + (state.sessions.isEmpty ? "" : " · 已显示本机记录"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            dashboardGroup("项目", expanded: projectsExpanded, toggle: { projectsExpanded.toggle() }) {
                let grouped = Dictionary(grouping: state.visibleSessions(device: key).compactMap { session in
                    session.project.map { (session: session, project: $0) }
                }, by: { $0.project.id })
                let latest = grouped.mapValues { items in items.map { $0.session.activityTime }.max() ?? 0 }
                let projectOrder = grouped.keys.sorted { a, b in
                    let lhs = latest[a] ?? 0, rhs = latest[b] ?? 0
                    return lhs == rhs ? a < b : lhs > rhs
                }
                ForEach(projectOrder, id: \.self) { projectID in
                    if let entries = grouped[projectID], let project = entries.first?.project {
                        dashboardGroup(project.name, expanded: expandedProjects.contains(projectID), isProject: true,
                                       projectRunning: device.online && entries.contains { $0.session.activity == "running" },
                                       toggle: {
                            if !expandedProjects.insert(projectID).inserted { expandedProjects.remove(projectID) }
                        }) {
                            ForEach(entries, id: \.session.id) { row($0.session, device: key) }
                        }
                    }
                }
            }
            dashboardGroup("最近", expanded: recentExpanded, toggle: { recentExpanded.toggle() }) {
                ForEach(state.visibleSessions(device: key)) { row($0, device: key) }
                if state.visibleSessions(device: key).isEmpty && state.error == nil {
                    Text("这台电脑的 Farlink 工作区暂无会话").foregroundStyle(.secondary).padding(.vertical, 12)
                }
            }
        }
        .padding(.top, 5)
    }

    private func dashboardGroup<Content: View>(_ title: String, expanded: Bool, isProject: Bool = false,
                                                projectRunning: Bool = false,
                                                toggle: @escaping () -> Void, @ViewBuilder content: @escaping () -> Content) -> some View {
        let folderWidth: CGFloat = 22
        let labelSpacing: CGFloat = 10
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                toggle()
            } label: {
                HStack(spacing: labelSpacing) {
                    if isProject {
                        Image(expanded ? "OpenAIFolderOpen" : "OpenAIFolder")
                            .resizable().scaledToFit().frame(width: folderWidth, height: folderWidth)
                            .foregroundStyle(.primary)
                            .shadow(color: .primary.opacity(0.38), radius: 0.4)
                            .accessibilityHidden(true)
                    }
                    Text(title).foregroundStyle(isProject ? .primary : .secondary)
                        .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 8)
                    dashboardTrailing {
                        if isProject {
                            if projectRunning { WorkspaceRunningIndicator() }
                        } else {
                            Image("OpenAIChevronRight").resizable().scaledToFit().frame(width: 17, height: 17)
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                                .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: expanded)
                                .shadow(color: .primary.opacity(0.44), radius: 0.4)
                        }
                    }
                }
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "已展开" : "已折叠")
            ChatReveal(expanded: expanded) { _ in
                VStack(alignment: .leading, spacing: 4, content: content)
                    .padding(.leading, isProject ? folderWidth + labelSpacing : 0)
                    .padding(.top, 8)
            }
        }
    }

    private func dashboardTrailing<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content().frame(width: 18, height: 18, alignment: .center)
    }

    private func environmentTitle(_ pc: WorkspaceDevice) -> String {
        let duplicates = state.devices.filter { $0.name.caseInsensitiveCompare(pc.name) == .orderedSame }
        guard duplicates.count > 1 else { return pc.name }
        return pc.name + (pc.online ? " · 在线" : " · 离线") + " · " + String(pc.id.suffix(4))
    }

    private func environmentButton(_ pc: WorkspaceDevice, _ agent: String, _ key: String, _ computerOnly: Bool) -> some View {
        let title = computerOnly ? environmentTitle(pc) : WorkspaceDevice.agentName(agent)
        return Button {
            Task { await state.refresh(flow, selecting: pc.key(agent)) }
        } label: {
            if key == pc.key(agent) { Label(title, image: "OpenAICheck") }
            else { Text(title) }
        }
    }

    @ViewBuilder private func chatLink<Content: View>(_ session: WorkspaceSession, device: String,
                                                      @ViewBuilder label: () -> Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            let selected = selectedChatKey == [device, session.id]
            Button { openSession(device, session) } label: {
                label().background {
                    if selected {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(accent.opacity(0.12)).padding(.horizontal, -8)
                    }
                }
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
        } else {
            NavigationLink(value: WorkspaceDestination.session(device: device, entry: session), label: label)
        }
    }

    private func row(_ session: WorkspaceSession, device: String) -> some View {
        let preference = state.preference(for: session, device: device)
        return chatLink(session, device: device) {
            HStack(spacing: 9) {
                Text(session.title).foregroundStyle(.primary)
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                if preference.pinned {
                    Image("OpenAIPinFilled").resizable().scaledToFit().frame(width: 14, height: 14).foregroundStyle(.secondary)
                }
                dashboardTrailing {
                    if session.activity == "running", state.device?.online == true {
                        WorkspaceRunningIndicator()
                    } else if session.activity == "quota" || session.activity == "interrupted" {
                        Image("OpenAIInfoCircle").resizable().scaledToFit()
                            .frame(width: 16, height: 16).foregroundStyle(.red)
                            .accessibilityLabel(session.activity == "quota" ? "Codex 使用额度已用完" : "已中断")
                    } else if preference.unread {
                        Circle().fill(accent).frame(width: 8, height: 8)
                            .accessibilityLabel("未读")
                    } else {
                        Color.clear.accessibilityHidden(true)
                    }
                }
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                newTitle = session.title
                renaming = session
            } label: { Label("重命名", image: "OpenAIEditPencil") }
            .disabled(state.device?.online != true || state.connectionUnconfirmed || WorkspaceDevice.provider(device) != "codex" || session.activity == "running")
            Button {
                update(session, device: device) { $0.pinned.toggle() }
            } label: { Label(preference.pinned ? "取消置顶" : "置顶", image: preference.pinned ? "OpenAIPinFilled" : "OpenAIPin") }
            Button { update(session, device: device) { $0.unread.toggle() } } label: {
                Label(preference.unread ? "标记为已读" : "标记为未读", image: "OpenAICheck")
            }
            Menu {
                Button("复制聊天标题") { UIPasteboard.general.string = session.title }
                Button("复制 Desktop 链接") { UIPasteboard.general.string = "preview://chats/" + session.id }
            } label: { Label("复制", image: "OpenAICopy") }
            Button { archive = session } label: { Label("归档", image: "OpenAIArchive") }
                .disabled(state.device?.online != true || state.connectionUnconfirmed || WorkspaceDevice.provider(device) != "codex" || session.activity == "running")
            Button {
                update(session, device: device) { $0.hidden = true }
            } label: { Label("从主页移除", image: "OpenAIEyeOff") }
        }
    }

    private func update(_ session: WorkspaceSession, device: String, _ change: @escaping (inout HomeChatPreference) -> Void) {
        if let account = flow.session?.account.id {
            Task { await state.setPreference(session, device: device, account: account, update: change) }
        }
    }

    private func change(_ entry: WorkspaceSession, title: String?) async {
        guard let device = state.selected, !actionInProgress else { return }
        actionInProgress = true
        defer { actionInProgress = false }
        do { try await state.changeChat(entry, device: device, title: title, flow: flow) }
        catch { actionError = error.localizedDescription }
    }
}

struct WorkspaceRunningIndicator: View {
    @Environment(\.farlinkAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { time in
            let angle = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.95) / 0.95
            Image("LucideLoaderCircle").renderingMode(.template).resizable().scaledToFit()
                .frame(width: 16, height: 16)
                .rotationEffect(.degrees(reduceMotion ? 0 : 360 * angle))
        }
        .foregroundStyle(accent)
        .accessibilityLabel("运行中")
    }
}

struct WorkspaceSettings: View {
    let state: WorkspaceState
    var checkForUpdate: (@MainActor () async -> Void)? = nil
    var selection: Binding<WorkspaceDestination?>? = nil

    @ViewBuilder private func setting<Content: View>(_ target: WorkspaceDestination, @ViewBuilder label: () -> Content) -> some View {
        if let selection {
            Button { selection.wrappedValue = target } label: {
                label().frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(selection.wrappedValue == target ? Color.accentColor.opacity(0.12) : nil)
            .accessibilityAddTraits(selection.wrappedValue == target ? .isSelected : [])
        } else {
            NavigationLink(value: target, label: label)
        }
    }

    @State private var checkingUpdates = false

    var body: some View {
        List {
            Section("账户") {
                setting(WorkspaceDestination.account) {
                    Label("账户", image: "OpenAIUser")
                }
            }
            Section("连接与通知") {
                setting(WorkspaceDestination.devices) {
                    LabeledContent {
                        Text(state.devices.isEmpty ? "未配对" : state.devices.contains(where: \.online) ? "在线" : "离线")
                    } label: {
                        Label("设备", image: "OpenAIDesktop")
                    }
                }
                setting(WorkspaceDestination.notifications) {
                    Label("通知", image: "OpenAIBell")
                }
            }
            Section("外观与存储") {
                setting(WorkspaceDestination.appearance) {
                    Label("外观", image: "OpenAIMoon")
                }
                setting(WorkspaceDestination.historyCache) {
                    Label("聊天历史缓存", image: "OpenAIStorage")
                }
            }
            Section("关于") {
                LabeledContent("Farlink 版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                if let checkForUpdate {
                    Button {
                        checkingUpdates = true
                        Task {
                            await checkForUpdate()
                            checkingUpdates = false
                        }
                    } label: {
                        HStack {
                            Text("检查更新")
                            Spacer()
                            if checkingUpdates { ProgressView() }
                        }
                    }
                    .disabled(checkingUpdates)
                }
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

struct FarlinkStatusBanner: View {
    let text: String?
    var busy = false
    var hidden = false
    var onDismiss: (() -> Void)? = nil
    @AppStorage("farlink.inAppBanners") private var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var visibleText: String?
    @State private var visibleBusy = false

    var body: some View {
        Group {
            if enabled, !hidden, let visibleText {
                HStack(spacing: 10) {
                    if visibleBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image("OpenAIInfoCircle").resizable().scaledToFit().frame(width: 18, height: 18)
                    }
                    Text(visibleText).font(.subheadline.weight(.medium)).lineLimit(2)
                    Spacer(minLength: 4)
                    Button { self.visibleText = nil; onDismiss?() } label: {
                        FarlinkCircledClose().frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭提示")
                }
                .padding(.leading, 14)
                .padding(.trailing, 7)
                .padding(.vertical, 7)
                .frame(minHeight: 58)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 20)
                    if reduceTransparency {
                        shape.fill(Color(uiColor: .secondarySystemGroupedBackground))
                    } else {
                        shape.fill(Color(uiColor: .systemBackground).opacity(0.7))
                            .farlinkGlass(in: shape)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .transition(reduceMotion ? .opacity : .offset(y: -24).combined(with: .opacity))
                .accessibilityElement(children: .contain)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: visibleText)
        .task(id: text) {
            guard let text else { visibleText = nil; return }
            if busy {
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            visibleBusy = busy
            visibleText = text
            guard !busy else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            visibleText = nil
            onDismiss?()
        }
    }
}

struct FarlinkCircledClose: View {
    var body: some View {
        Image("OpenAIX").resizable().scaledToFit().frame(width: 15, height: 15)
            .foregroundStyle(.white).frame(width: 25, height: 25)
            .background(Color(white: 0.36), in: Circle())
    }
}

struct FarlinkNotificationSettings: View {
    @AppStorage("farlink.inAppBanners") private var bannersEnabled = true

    var body: some View {
        Form {
            Section("应用内") {
                Toggle("状态横幅", isOn: $bannersEnabled)
            }
            Section {
                LabeledContent("后台推送", value: "当前签名不可用")
            } footer: {
                Text("后台通知需要启用 Apple 推送通知能力的签名。")
            }
        }
        .navigationTitle("通知")
        .navigationBarTitleDisplayMode(.inline)
    }
}

enum WorkspaceColorScheme: String, CaseIterable {
    case system, light, dark

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct WorkspaceAppearance: View {
    @AppStorage("farlink.colorScheme") private var selection: WorkspaceColorScheme = .system
    @AppStorage("farlink.accent") private var accent: FarlinkAccent = .teal
    @State private var alternateName: String?
    @State private var switching = false
    @State private var iconError = false

    private enum Icon: String, CaseIterable, Identifiable {
        case cyan, white, black
        var id: Self { self }
        var title: String { self == .cyan ? "青色" : self == .white ? "白色" : "黑色" }
        var asset: String { "FarlinkIcon" + rawValue.capitalized }
        var alternate: String? { self == .cyan ? nil : "AppIcon" + rawValue.capitalized }
    }

    var body: some View {
        Form {
            Section("外观") {
                Picker("外观", selection: $selection) {
                    ForEach(WorkspaceColorScheme.allCases, id: \.self) { choice in
                        Text(choice.title).tag(choice)
                    }
                }.pickerStyle(.inline).labelsHidden()
            }
            Section("主题色") {
                Picker("主题色", selection: $accent) {
                    ForEach(FarlinkAccent.allCases) { choice in
                        Label {
                            Text(choice.title)
                        } icon: {
                            Circle().fill(choice.color).frame(width: 14, height: 14)
                        }
                        .tag(choice)
                    }
                }
            }
            Section("App 图标") {
                ForEach(Icon.allCases) { icon in
                    Button { changeIcon(icon) } label: {
                        HStack(spacing: 12) {
                            Image(icon.asset).resizable().scaledToFit().frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.1)) }
                            Text(icon.title)
                            Spacer()
                            if icon.alternate == alternateName { Image("OpenAICheck").foregroundStyle(accent.color) }
                        }
                        .foregroundStyle(.primary)
                    }
                    .disabled(switching)
                    .accessibilityAddTraits(icon.alternate == alternateName ? .isSelected : [])
                }
            }
        }
        .navigationTitle("外观")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { alternateName = UIApplication.shared.alternateIconName }
        .overlay(alignment: .top) { FarlinkStatusBanner(text: iconError ? "无法切换 App 图标" : nil, onDismiss: { iconError = false }) }
    }

    private func changeIcon(_ icon: Icon) {
        guard icon.alternate != alternateName else { return }
        guard UIApplication.shared.supportsAlternateIcons else { iconError = true; return }
        switching = true
        Task {
            do { try await UIApplication.shared.setAlternateIconName(icon.alternate) }
            catch { iconError = true }
            alternateName = UIApplication.shared.alternateIconName
            switching = false
        }
    }
}

struct WorkspaceHistoryCache: View {
    let accountID: String
    let scopes: [ChatDiskCache.Scope]
    @State private var usage: [WorkspaceCacheKind: Int] = [:]
    @State private var selected: WorkspaceCacheKind?
    @State private var deleting = false
    @State private var failed = false

    var body: some View {
        Form {
            Section {
                ForEach(WorkspaceCacheKind.allCases) { kind in
                    if kind == .images {
                        NavigationLink {
                            WorkspaceImageCache(accountID: accountID, scopes: scopes) { await refresh() }
                        } label: {
                            usageRow(kind)
                        }
                    } else {
                        Button { selected = kind } label: {
                            usageRow(kind)
                        }
                        .disabled(deleting || (usage[kind] ?? 0) == 0)
                    }
                }
            } footer: {
                Text("这里只管理手机上的缓存。电脑上的聊天、草稿及待发送附件会保留。")
            }
        }
        .navigationTitle("聊天历史缓存")
        .overlay(alignment: .top) { FarlinkStatusBanner(text: failed ? "部分缓存未清理，请重试。" : nil, onDismiss: { failed = false }) }
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .confirmationDialog("清理缓存？", isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }),
                            titleVisibility: .visible, presenting: selected) { kind in
            Button("清理" + kind.title, role: .destructive) {
                deleting = true
                Task {
                    failed = !(await ChatDiskCache.shared.clear(kind, account: accountID, scopes: scopes))
                    await refresh()
                    deleting = false
                }
            }
        }
    }

    private func refresh() async {
        usage = await ChatDiskCache.shared.cacheUsage(account: accountID, scopes: scopes)
    }

    private func usageRow(_ kind: WorkspaceCacheKind) -> some View {
        LabeledContent(kind.title) {
            if let bytes = usage[kind] { Text(Int64(bytes).formatted(.byteCount(style: .file))) }
            else { ProgressView() }
        }
    }
}

struct WorkspaceImageCache: View {
    let accountID: String
    let scopes: [ChatDiskCache.Scope]
    let didDelete: @MainActor () async -> Void
    @Environment(\.farlinkAccent) private var accent
    @State private var entries: [WorkspaceCacheEntry] = []
    @State private var selected: Set<URL> = []
    @State private var selecting = false
    @State private var sortBySize = false
    @State private var preview: WorkspaceCacheEntry?
    @State private var loaded = false
    @State private var deleting = false
    @State private var confirming = false
    @State private var failed = false

    private var sortedEntries: [WorkspaceCacheEntry] {
        entries.sorted {
            if sortBySize && $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
            if $0.saved != $1.saved { return $0.saved > $1.saved }
            return $0.url.path < $1.url.path
        }
    }

    var body: some View {
        Group {
            if !loaded { ProgressView() }
            else if entries.isEmpty {
                ContentUnavailableView { Label("暂无缓存图片", image: "OpenAIImageSquare") }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 14) {
                        ForEach(sortedEntries) { entry in
                            Button {
                                if selecting {
                                    if !selected.insert(entry.id).inserted { selected.remove(entry.id) }
                                } else { preview = entry }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    WorkspaceCacheImage(url: entry.url, maxPixels: 256)
                                        .frame(height: 100)
                                        .frame(maxWidth: .infinity)
                                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                        .overlay(alignment: .topTrailing) {
                                            if selecting {
                                                Circle().fill(selected.contains(entry.id) ? accent : .black.opacity(0.45))
                                                    .overlay {
                                                        if selected.contains(entry.id) { Image("OpenAICheck").foregroundStyle(.white) }
                                                    }
                                                    .frame(width: 22, height: 22).padding(5)
                                            }
                                        }
                                    Text(entry.saved, format: .dateTime.month().day())
                                    Text(Int64(entry.bytes).formatted(.byteCount(style: .file)))
                                }
                                .font(.caption).foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected.contains(entry.id) ? .isSelected : [])
                        }
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle("图片缓存")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("排序", selection: $sortBySize) {
                        Text("日期从新到旧").tag(false)
                        Text("大小从大到小").tag(true)
                    }
                    Button(selecting ? "结束选择" : "选择图片") {
                        selecting.toggle()
                        selected.removeAll()
                    }
                    if selecting { Button("全选") { selected = Set(entries.map(\.id)) } }
                } label: {
                    Image("OpenAIDotsHorizontal").accessibilityLabel("排序与选择")
                }
                .disabled(entries.isEmpty || deleting)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                HStack {
                    Text("已选择 \(selected.count) 张")
                    Spacer()
                    Button("删除", role: .destructive) { confirming = true }
                        .disabled(selected.isEmpty || deleting)
                }
                .padding(16).background(.regularMaterial)
            }
        }
        .confirmationDialog("删除所选图片缓存？", isPresented: $confirming, titleVisibility: .visible) {
            Button("删除缓存", role: .destructive) { Task { await deleteSelection() } }
        }
        .overlay(alignment: .top) { FarlinkStatusBanner(text: failed ? "部分图片缓存未能删除" : nil, onDismiss: { failed = false }) }
        .sheet(item: $preview) { entry in
            NavigationStack {
                WorkspaceCacheImage(url: entry.url, maxPixels: 2_048)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .navigationTitle("图片预览")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) { Button("完成") { preview = nil } }
                    }
            }
        }
        .task { await reload() }
    }

    private func reload() async {
        entries = await ChatDiskCache.shared.entries(.images, account: accountID, scopes: scopes)
        loaded = true
    }

    private func deleteSelection() async {
        deleting = true
        defer { deleting = false }
        failed = !(await ChatDiskCache.shared.removeEntries(selected, kind: .images, account: accountID, scopes: scopes))
        await reload()
        selected.formIntersection(entries.map(\.id))
        if selected.isEmpty { selecting = false }
        await didDelete()
    }
}

private struct WorkspaceCacheImage: View {
    let url: URL
    let maxPixels: Int
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
            else { Image("OpenAIImageSquare").foregroundStyle(.secondary) }
        }
        .task(id: url) {
            let loaded = await Task.detached(priority: .utility) { [url, maxPixels] in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil as CGImage? }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixels
                ] as CFDictionary)
            }.value
            if !Task.isCancelled { image = loaded }
        }
    }
}

private struct WorkspaceDeviceGroup: Identifiable {
    let primary: WorkspaceDevice
    let otherAuthorizations: [WorkspaceDevice]
    var id: String { primary.id }

    static func resolve(_ devices: [WorkspaceDevice], selected: String?, restoring: Bool,
                        pairedAfter previous: Set<String>?) -> WorkspaceDevice? {
        let current = devices.first { $0.id == selected.map(WorkspaceDevice.computer) }
        if let previous {
            let added = devices.filter { !previous.contains($0.id) && $0.online }
            if added.count == 1 { return added[0] }
        }
        guard let current else { return devices.first(where: \.online) ?? devices.first }
        // Resolve a stale saved selection only. Never migrate chat IDs, drafts or grants.
        if !current.online && (restoring || previous != nil),
           let group = displayGroups(devices).first(where: { group in
               group.primary.online && group.otherAuthorizations.contains { $0.id == current.id }
           }) {
            return group.primary
        }
        return current
    }

    static func displayGroups(_ devices: [WorkspaceDevice]) -> [Self] {
        func key(_ device: WorkspaceDevice) -> String {
            let label = device.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let platform = device.platform?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            return platform.isEmpty ? device.id : platform + "\u{0}" + label
        }
        let groups = Dictionary(grouping: devices, by: key)
        var inserted = Set<String>()
        return devices.compactMap { device in
            let groupKey = key(device)
            guard let members = groups[groupKey], members.count > 1, members.filter(\.online).count <= 1 else {
                return Self(primary: device, otherAuthorizations: [])
            }
            guard inserted.insert(groupKey).inserted else { return nil }
            let primary = members.first(where: \.online) ?? members[0]
            return Self(primary: primary, otherAuthorizations: members.filter { $0.id != primary.id })
        }
    }
}

struct WorkspaceDevicesPage: View {
    let state: WorkspaceState
    let flow: AuthFlow
    @State private var remove: WorkspaceDevice?
    @State private var scanning = false
    @State private var ticket: String?
    @State private var approval: DesktopAuthorization?
    @State private var approving = false
    @State private var deviceDetail: WorkspaceDevice?
    @State private var rename = ""
    @State private var deviceMessage: String?
    @State private var plan: WorkspaceMemberPlan?
    @State private var awaitingMobileTicket: String?
    @State private var roster: WorkspaceMobileRoster?
    @State private var removeMobile: WorkspaceMobileGrant?
    @State private var enterSharedCode = false
    @State private var sharedCode = ""
    @State private var sharedCodeError: String?

    private func authorizationDate(_ device: WorkspaceDevice) -> String {
        guard let authorizedAt = device.authorizedAt else { return "授权日期不可用" }
        return Date(timeIntervalSince1970: Double(authorizedAt) / 1000).formatted(date: .abbreviated, time: .shortened)
    }

    var body: some View {
        List {
            if let plan { LabeledContent("当前套餐", value: plan.label) }
            Section("电脑") {
                ForEach(WorkspaceDeviceGroup.displayGroups(state.devices)) { group in
                    let device = group.primary
                    Button {
                        rename = device.name
                        deviceDetail = device
                    } label: {
                        HStack(spacing: 10) {
                            Text(device.name).foregroundStyle(.primary)
                            Spacer(minLength: 8)
                            Circle().fill(device.online ? Color.green : Color.secondary)
                                .frame(width: 8, height: 8).accessibilityHidden(true)
                            Text(device.online ? "在线" : "离线").foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))
                    .swipeActions { Button("解除绑定", role: .destructive) { remove = device } }
                }
                if state.devices.isEmpty {
                    Text("尚未连接电脑").foregroundStyle(.secondary)
                }
            }
            Section("配对") {
                Button("扫描电脑上的二维码") {
                    if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                        deviceMessage = nil
                        scanning = true
                    } else {
                        deviceMessage = "相机不可用。请检查相机权限，或使用下方的手动配对码。"
                    }
                }
                .disabled(approving)
                Button("生成手动配对码") {
                    Task { await state.makePairing(flow) }
                }
                .disabled(state.deviceBusy)
                if let pairing = state.pairing {
                    Text(pairing.code).font(.footnote.monospaced()).textSelection(.enabled)
                    Button("复制配对码") {
                        UIPasteboard.general.setItems(
                            [["public.utf8-plain-text": pairing.code]],
                            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(Double(pairing.expiresIn))]
                        )
                        deviceMessage = "配对码已复制"
                    }
                    Text("在 Windows 的 Farlink 连接程序中输入。配对码只能使用一次。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .listSectionSpacing(.compact)
        .navigationTitle("设备")
        .overlay(alignment: .top) { FarlinkStatusBanner(text: deviceMessage, onDismiss: { deviceMessage = nil }) }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .refreshable { await state.refresh(flow, rediscoverAgents: true) }
        .sheet(isPresented: $scanning, onDismiss: inspectTicket) {
            NavigationStack {
                DesktopScanner { value in
                    ticket = value
                    scanning = false
                } onError: {
                    scanning = false
                    deviceMessage = "无法启动相机。你可以检查权限或使用手动配对。"
                }
                .navigationTitle("扫描 Farlink 二维码")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { scanning = false }
                    }
                }
            }
        }
        .sheet(isPresented: Binding(get: { approval != nil }, set: { if !$0 { approval = nil; ticket = nil } })) {
            if let approval {
                NavigationStack {
                    Form {
                        Section {
                            LabeledContent("电脑名称", value: approval.name)
                            LabeledContent("操作系统", value: approval.platform)
                            LabeledContent("核对数字", value: approval.comparisonCode)
                        } footer: {
                            Text("请核对 Windows 窗口上的数字，再在电脑端确认授权。")
                        }
                        Button(ticket?.hasPrefix("mobile:") == true ? "确认授权这台设备" : "确认登录并连接") {
                            if let ticket { approve(ticket, code: approval.comparisonCode) }
                        }
                        .disabled(approving)
                    }
                    .navigationTitle("登录并连接电脑")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { self.approval = nil; ticket = nil }
                        }
                    }
                }
            }
        }
        .sheet(item: $deviceDetail) { device in
            NavigationStack {
                Form {
                    if device.managedOwner != false { TextField("电脑名称", text: $rename) }
                    else { LabeledContent("电脑名称", value: device.name) }
                    LabeledContent("状态", value: device.online ? "在线" : "离线")
                    if let platform = device.platform { LabeledContent("操作系统", value: platform) }
                    if let via = device.authorizedVia { LabeledContent("授权方式", value: via) }
                    LabeledContent("有效期", value: Date(timeIntervalSince1970: Double(device.expires) / 1000).formatted(date: .abbreviated, time: .omitted))
                    if device.managedOwner != false {
                        Button("保存名称") { saveName(device.id) }
                            .disabled(rename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || rename.count > 80)
                    }
                    Button("解除绑定", role: .destructive) { remove = device }
                    if let roster, device.managedOwner == true {
                        Section("授权手机和平板") {
                            LabeledContent("已使用席位", value: roster.limit.map { "\(roster.active)/\($0)" } ?? "\(roster.active)")
                            ForEach(roster.devices) { mobile in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(mobile.displayName)
                                        if let model = mobile.displayModel, model != mobile.displayName {
                                            Text(model).font(.footnote).foregroundStyle(.secondary)
                                        }
                                        Text(Date(timeIntervalSince1970: mobile.authorizedAt / 1000), style: .date)
                                            .font(.footnote).foregroundStyle(.secondary)
                                        if let lastActive = mobile.lastActive {
                                            Text("最近活动 \(Date(timeIntervalSince1970: lastActive / 1000).formatted(date: .abbreviated, time: .shortened))")
                                                .font(.footnote).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Text(mobile.paused ? "已暂停" : mobile.online ? "在线" : "离线").foregroundStyle(.secondary)
                                }
                                .swipeActions { Button("撤销", role: .destructive) { removeMobile = mobile } }
                            }
                        }
                    }
                    if let group = WorkspaceDeviceGroup.displayGroups(state.devices).first(where: { $0.primary.id == device.id }),
                       !group.otherAuthorizations.isEmpty {
                        Section("其他同名授权") {
                            ForEach(group.otherAuthorizations) { entry in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(entry.name)
                                        Text(authorizationDate(entry)).font(.footnote).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("解除绑定", role: .destructive) { remove = entry }
                                        .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }
                .navigationTitle("设备详情")
                .task(id: device.id) {
                    roster = nil
                    if device.managedOwner == true && device.managed == true { await loadRoster(device.id) }
                }
                .confirmationDialog("撤销设备授权？", isPresented: Binding(get: { removeMobile != nil },
                    set: { if !$0 { removeMobile = nil } }), titleVisibility: .visible, presenting: removeMobile) { mobile in
                        Button("撤销 \(mobile.name)", role: .destructive) { Task { await revokeMobile(mobile.id, on: device.id) } }
                    }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { deviceDetail = nil } } }
                .alert("解除绑定", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }),
                       presenting: remove) { selected in
                    Button("解除绑定", role: .destructive) {
                        if selected.id == device.id { deviceDetail = nil }
                        remove = nil
                        Task { await state.revoke(selected.id, using: flow) }
                    }
                    Button("取消", role: .cancel) { remove = nil }
                } message: { selected in
                    Text("解除此授权后，该连接器将无法连接 Farlink。\n授权时间：\(authorizationDate(selected))")
                }
            }
        }
        .alert("解除绑定", isPresented: Binding(get: { deviceDetail == nil && remove != nil }, set: { if !$0 && deviceDetail == nil { remove = nil } }),
               presenting: deviceDetail == nil ? remove : nil) { device in
            Button("解除绑定", role: .destructive) {
                remove = nil
                Task { await state.revoke(device.id, using: flow) }
            }
            Button("取消", role: .cancel) {}
        } message: { device in
            Text(device.managed == true ? "解除后，这台手机将无法连接该电脑。" : "解除后，\(device.name) 将无法连接 Farlink。")
        }
        .task { await loadPlan() }
        .task(id: awaitingMobileTicket) { if let awaitingMobileTicket { await waitForPairing(awaitingMobileTicket) } }
        .sheet(isPresented: $enterSharedCode) {
            NavigationStack {
                Form {
                    Section {
                        TextField("六位验证码", text: $sharedCode).keyboardType(.numberPad).textContentType(.oneTimeCode)
                    } footer: { Text("请输入所有者在 Farlink 上看到的验证码。五分钟内有效，最多可输错五次。") }
                    Button("验证设备") { Task { await verifySharedCode() } }
                        .disabled(approving || sharedCode.utf8.count != 6 || !sharedCode.utf8.allSatisfy { (48...57).contains($0) })
                }
                .navigationTitle("输入授权验证码")
                .overlay(alignment: .top) { FarlinkStatusBanner(text: sharedCodeError, onDismiss: { sharedCodeError = nil }) }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { awaitingMobileTicket = nil; enterSharedCode = false }
                } }
            }
            .interactiveDismissDisabled()
        }
    }

    private func loadPlan() async { plan = WorkspaceMemberPlan(label: "Free") }

    private func loadRoster(_ id: String) async { roster = nil }

    private func revokeMobile(_ id: String, on computer: String) async { removeMobile = nil }

    private func waitForPairing(_ ticket: String) async { awaitingMobileTicket = nil }

    private func verifySharedCode() async { enterSharedCode = false }

    private func inspectTicket() { if ticket != nil { approval = DesktopAuthorization() } }

    private func approve(_ ticket: String, code: String) { approval = nil; self.ticket = nil; deviceMessage = "演示授权已完成。" }

    private func saveName(_ id: String) { deviceDetail = nil }
}

private struct WorkspaceSearch<MenuActions: View>: View {
    private enum Category: String, CaseIterable, Identifiable {
        case all = "全部", chat = "聊天", page = "页面", image = "图像", document = "文档", project = "项目"
        var id: Self { self }
    }

    let sessions: [WorkspaceSession]
    let device: String?
    let accountID: String
    @ViewBuilder let menuActions: (String, WorkspaceSession) -> MenuActions
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var category = Category.all
    @State private var hits: [WorkspaceCachedHit] = []
    @State private var matchedQuery: String?
    @State private var selectedProject: WorkspaceSession.Project?

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var shownHits: [WorkspaceCachedHit] { matchedQuery == term ? hits : [] }

    var body: some View {
        VStack(spacing: 12) {
            categories
            ScrollView {
                LazyVStack(spacing: 16) {
                    if let device {
                        let ordered = sessions.sorted { $0.activityTime > $1.activityTime }
                        let byChat = Dictionary(ordered.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                        let chatHits = Dictionary(shownHits.filter { $0.kind == "chat" }.map { ($0.chat, $0.snippet) },
                                                  uniquingKeysWith: { first, _ in first })
                        if let project = selectedProject {
                            Button { selectedProject = nil } label: { row(project.name, detail: "返回搜索结果", icon: "OpenAIFolderOpen") }.buttonStyle(.plain)
                            ForEach(ordered.filter { $0.project?.id == project.id }) { chat in
                                chatRow(chat, device: device, snippet: chatHits[chat.id] ?? "")
                            }
                        } else if category == .all || category == .chat {
                            ForEach(ordered.filter { matches($0.title) || chatHits[$0.id] != nil }) { session in
                                chatRow(session, device: device, snippet: chatHits[session.id] ?? session.project?.name ?? "")
                            }
                        }
                        if selectedProject == nil && (category == .all || category == .project) {
                            let projects = Dictionary(ordered.compactMap(\.project).map { ($0.id, $0) },
                                                      uniquingKeysWith: { first, _ in first })
                            ForEach(projects.values.filter { matches($0.name) }.sorted { $0.name < $1.name }, id: \.id) { project in
                                Button { focused = false; selectedProject = project } label: {
                                    row(project.name, detail: "项目", icon: "OpenAIFolder")
                                }.buttonStyle(.plain)
                            }
                        }
                        ForEach(shownHits.filter { item in
                            selectedProject == nil && item.kind != "chat" && (category == .all ||
                                (category == .page && item.kind == "page") ||
                                (category == .image && item.kind == "image") ||
                                (category == .document && item.kind == "document"))
                        }) { hit in
                            if let url = hit.url {
                                Link(destination: url) { row(hit.title, detail: hit.snippet, icon: "OpenAIFile") }
                            } else if let chat = byChat[hit.chat] {
                                NavigationLink(value: WorkspaceDestination.session(device: device, entry: chat)) {
                                    row(hit.title, detail: hit.snippet,
                                        icon: hit.kind == "image" ? "OpenAIImageSquare" : "OpenAIFile", preview: hit.preview)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 5)
                .padding(.bottom, 8)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color(uiColor: .systemBackground))
        .safeAreaInset(edge: .bottom, spacing: 0) { searchDock }
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .task(id: device) {
            #if CHAT_CAPTURE
            if ProcessInfo.processInfo.environment["FARLINK_CHAT_CAPTURE"] == "search-closed" {
                category = .chat
                query = "验收"
                return
            }
            #endif
            guard device != nil else { return }
            await Task.yield()
            focused = true
        }
        .task(id: SearchInput(device: device, query: term, chats: sessions.map(\.id))) {
            guard let device else { return }
            let value = term
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            let chats = sessions.sorted { $0.activityTime > $1.activityTime }.map(\.id)
            let results = await ChatDiskCache.shared.searchContent(value, account: accountID, device: device, chats: chats)
            guard !Task.isCancelled else { return }
            hits = results
            matchedQuery = value
        }
    }

    private struct SearchInput: Equatable { let device: String?; let query: String; let chats: [String] }

    private var categories: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Category.allCases) { item in
                        Button {
                            category = item
                            selectedProject = nil
                            withAnimation(.easeInOut(duration: 0.2)) { scroll.scrollTo(item, anchor: .center) }
                        } label: {
                            Text(item.rawValue)
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(category == item ? .primary : .secondary)
                                .padding(.horizontal, 16)
                                .frame(height: 45)
                                .background(category == item ? Color.primary.opacity(0.055) : .clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(category == item ? .isSelected : [])
                        .id(item)
                    }
                }.padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .onAppear { if category != .all { scroll.scrollTo(category, anchor: .leading) } }
        }.padding(.top, 10)
    }

    private var searchDock: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                Image("OpenAISearch").resizable().scaledToFit().frame(width: 23, height: 23)
                TextField("搜索", text: $query).font(.system(size: 20))
                    .focused($focused).submitLabel(.search).onSubmit { focused = false }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        FarlinkCircledClose().frame(width: 38, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel("清除搜索文字")
                }
            }
            .padding(.leading, 13).padding(.trailing, 5).frame(height: 50)
            .farlinkGlass(in: Capsule())
            .simultaneousGesture(DragGesture(minimumDistance: 18).onEnded {
                if $0.translation.height > 23 && abs($0.translation.width) < $0.translation.height { focused = false }
            })
            Button { focused = false; dismiss() } label: {
                Image("OpenAIX").resizable().scaledToFit().frame(width: 26, height: 26)
                    .frame(width: 50, height: 50)
            }
            .buttonStyle(.plain)
            .farlinkGlass(in: Circle(), interactive: true)
            .accessibilityLabel("退出搜索")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: 760)
    }

    private func matches(_ text: String) -> Bool { term.isEmpty || text.localizedCaseInsensitiveContains(term) }

    private func chatRow(_ chat: WorkspaceSession, device: String, snippet: String) -> some View {
        NavigationLink(value: WorkspaceDestination.session(device: device, entry: chat)) {
            row(chat.title, detail: snippet, icon: "OpenAIChat")
        }.buttonStyle(.plain).contextMenu { menuActions(device, chat) }
    }

    private func row(_ title: String, detail: String, icon: String, preview: Data? = nil) -> some View {
        HStack(spacing: 16) {
            Group {
                if let preview, let bitmap = UIImage(data: preview) {
                    Image(uiImage: bitmap).resizable().scaledToFill()
                } else {
                    Image(icon).resizable().scaledToFit().padding(10)
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.11)) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 20))
                if !detail.isEmpty { Text(detail).font(.system(size: 16)).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(.primary)
        .contentShape(Rectangle())
    }
}

struct WorkspaceOfflineCapture: View {
    let flow: AuthFlow
    let showSearch: Bool
    var isOnline = false
    @State private var state = WorkspaceState()

    var body: some View {
        Group {
            if showSearch {
                WorkspaceSearch(sessions: state.sessions, device: state.selected, accountID: "fixture") { _, _ in EmptyView() }
            } else {
                WorkspaceDashboard(state: state, flow: flow, openSession: { _, _ in })
            }
        }
        .task {
            state.connectionUnconfirmed = false
            state.selected = "fixture-device"
            state.devices = [.init(id: "fixture-device", name: "DEMO-STUDIO", online: isOnline,
                                   expires: 1_900_000_000_000, platform: "Windows", authorizedVia: "iPhone")]
            let entries: [WorkspaceSession] = [
                .init(id: "fixture-chat", title: "演示应用开发", draft: false, archived: false,
                      project: .init(id: "fixture-project", name: "Farlink", assigned: true),
                      updatedAt: 800, activity: "running"),
                .init(id: "fixture-other", title: "设置页设计", draft: false, archived: false, project: nil,
                      updatedAt: 900, activity: "completed"),
                .init(id: "fixture-old", title: "过去的聊天", draft: false, archived: false,
                      project: .init(id: "fixture-project-closed", name: "界面草稿", assigned: true),
                      updatedAt: 700, activity: "completed")
            ]
            state.applyCatalog(entries, device: "fixture-device")
            var updated = entries
            updated[1].updatedAt = 901
            state.applyCatalog(updated, device: "fixture-device")
        }
    }
}

private enum WorkspaceCreation: String, Identifiable {
    case menu, chat, folders
    var id: Self { self }
}

private struct WorkspaceProjectFolder: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
}

private struct WorkspaceFolderReply: Codable, Sendable {
    let folders: [WorkspaceProjectFolder]
    var next: String? = nil
}

private struct WorkspaceFolderPicker: View {
    let folder: WorkspaceProjectFolder?
    let load: ([String: String]) async throws -> WorkspaceFolderReply
    let create: ([String: String]) -> Void
    @State private var folders: [WorkspaceProjectFolder] = []
    @State private var next: String?
    @State private var loading = true
    @State private var failed = false
    @State private var name = ""

    var body: some View {
        List {
            if let folder {
                Section {
                    TextField("项目名称", text: $name, prompt: Text(folder.name)).submitLabel(.done)
                    Button("在此新建项目和对话") {
                        var params = ["folderId": folder.id]
                        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !label.isEmpty { params["name"] = label }
                        create(params)
                    }.disabled(name.count > 120 || failed)
                }
            }
            Section {
                ForEach(folders) { child in
                    NavigationLink(value: child) { Label(child.name, image: "OpenAIFolder") }
                }
                if loading { ProgressView() }
                else if failed {
                    Button("重试") { Task { await fetch() } }
                } else if let next {
                    Button("显示更多") { Task { await fetch(next) } }
                } else if folders.isEmpty {
                    Text(folder == nil ? "请在电脑的 Farlink 里授权项目位置。" : "没有子文件夹").foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(folder?.name ?? "此电脑")
        .overlay(alignment: .top) { FarlinkStatusBanner(text: failed ? "无法读取文件夹，请重试。" : nil) }
        .navigationBarTitleDisplayMode(.inline)
        .task { await fetch() }
    }

    private func fetch(_ offset: String? = nil) async {
        loading = true
        defer { loading = false }
        var params: [String: String] = [:]
        if let folder { params["folderId"] = folder.id }
        if let offset { params["offset"] = offset }
        do {
            let result = try await load(params)
            guard !Task.isCancelled else { return }
            folders = offset == nil ? result.folders : folders + result.folders
            next = result.next
            failed = false
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
