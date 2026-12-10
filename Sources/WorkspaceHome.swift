import SwiftUI
import UIKit
import VisionKit
struct WorkspaceDevice: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    var online: Bool
    let expires: Int64
    let platform: String?
    let authorizedVia: String?
    var authorizedAt: Int64? = nil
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

private enum WorkspaceDestination: Hashable {
    case account, devices, search, appearance, historyCache, notifications
    case session(device: String, entry: WorkspaceSession)
}
@MainActor @Observable final class WorkspaceState {
    var devices: [WorkspaceDevice] = []
    var selected: String?
    var sessions: [WorkspaceSession] = []
    var loading = false
    var error: String?
    var pairing: WorkspacePairing?
    var deviceBusy = false
    var connectionUnconfirmed = true
    private var catalogs: [String: [WorkspaceSession]] = [:]
    private var observedDevices: Set<String> = []
    private var chatPreferences: [String: HomeChatPreference] = [:]
    var device: WorkspaceDevice? { devices.first { $0.id == selected } }

    func refresh(_ flow: AuthFlow, selecting id: String? = nil) async {
        if let id { selected = id }
        guard devices.isEmpty, selected == nil else { return }
        selected = "demo-studio"
        devices = [.init(id: "demo-studio", name: "DEMO-STUDIO", online: true, expires: 1_900_000_000_000,
                         platform: "Windows", authorizedVia: "iPhone")]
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
        catalogs[device] = entries
        if selected == device { sessions = entries }
    }

    func visibleSessions(device: String) -> [WorkspaceSession] {
        sessions.enumerated().filter { !preference(for: $0.element, device: device).hidden }
            .sorted { a, b in
                let first = preference(for: a.element, device: device).pinned
                let second = preference(for: b.element, device: device).pinned
                if first != second { return first }
                let left = a.element.updatedAt ?? 0, right = b.element.updatedAt ?? 0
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
    @State private var tab = WorkspaceTab.codex
    @State private var codexPath: [WorkspaceDestination] = []

    var body: some View {
        TabView(selection: $tab) {
            Tab("Codex", image: "OpenAICode", value: WorkspaceTab.codex) {
                NavigationStack(path: $codexPath) {
                    destinations(WorkspaceDashboard(state: state, flow: flow, openSession: openSession))
                }
            }
            Tab("互传", image: "OpenAICompareArrows", value: WorkspaceTab.transfer) {
                ContentUnavailableView {
                    Label("互传尚未开放", image: "OpenAICompareArrows")
                }
            }
            Tab("文件", image: "OpenAIFile", value: WorkspaceTab.files) {
                ContentUnavailableView {
                    Label("文件尚未开放", image: "OpenAIFile")
                }
            }
            Tab("设置", image: "OpenAISettingsCog", value: WorkspaceTab.settings) {
                NavigationStack {
                    destinations(WorkspaceSettings(state: state, checkForUpdate: checkForUpdate))
                }
            }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await state.refresh(flow) }
        }
    }

    private func destinations<Content: View>(_ content: Content) -> some View {
        content.navigationDestination(for: WorkspaceDestination.self) { target in
            switch target {
            case .account: AccountHome(account: account, flow: flow)
            case .devices: WorkspaceDevicesPage(state: state, flow: flow)
            case .appearance: WorkspaceAppearance()
            case .historyCache: WorkspaceHistoryCache(accountID: account.id)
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
                    .task { await state.markRead(entry, device: device, account: account.id) }
                    .onDisappear { Task { await state.markRead(entry, device: device, account: account.id) } }
            }
        }
    }

    private func openSession(_ device: String, _ entry: WorkspaceSession) {
        codexPath.append(.session(device: device, entry: entry))
        Task { await state.remember(entry, device: device, account: account.id) }
    }
}

private enum WorkspaceTab: Hashable {
    case codex, transfer, files, settings
}

private struct WorkspaceDashboard: View {
    let state: WorkspaceState
    let flow: AuthFlow
    let openSession: (String, WorkspaceSession) -> Void
    @State private var projectsExpanded = false
    @State private var recentExpanded = true
    @State private var expandedProjects: Set<String> = []
    @State private var choosingProject = false
    @State private var creatingSession = false
    @State private var createdSession: WorkspaceSession?
    @State private var createdOn: String?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var renaming: WorkspaceSession?
    @State private var archive: WorkspaceSession?
    @State private var newTitle = ""
    @State private var actionError: String?
    @State private var actionInProgress = false

    init(state: WorkspaceState, flow: AuthFlow, openSession: @escaping (String, WorkspaceSession) -> Void) {
        self.state = state
        self.flow = flow
        self.openSession = openSession
        #if CHAT_CAPTURE
        if ProcessInfo.processInfo.environment["FARLINK_CHAT_CAPTURE"] == "projects-home" {
            _projectsExpanded = State(initialValue: true)
            _expandedProjects = State(initialValue: ["fixture-project"])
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
                if let device = state.device, (device.online && !state.connectionUnconfirmed) || !state.sessions.isEmpty {
                    catalog(device)
                } else if state.loading && state.sessions.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 56)
                } else {
                    ContentUnavailableView {
                        Label(state.devices.isEmpty ? "尚未连接电脑" : state.connectionUnconfirmed ? "连接状态无法确认" : "电脑离线", image: "OpenAIDesktop")
                    } description: {
                        Text(state.error ?? (state.devices.isEmpty ? "配对后可查看电脑上的 Codex 会话。" : "启动电脑上的 Farlink 连接程序。"))
                    } actions: {
                        NavigationLink("管理设备", value: WorkspaceDestination.devices).buttonStyle(.glass)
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
                Image("FarlinkWordmark").resizable().scaledToFit().frame(width: 128)
                    .accessibilityLabel("Farlink")
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { choosingProject = true } label: {
                    Label("新会话", systemImage: "plus")
                }
                .disabled(projectChoices.isEmpty || state.connectionUnconfirmed || state.device?.online != true || creatingSession)
                NavigationLink(value: WorkspaceDestination.search) {
                    Label("搜索", image: "OpenAISearch")
                }
                .disabled(state.sessions.isEmpty)
            }
        }
        .refreshable { await state.refresh(flow) }
        .overlay(alignment: .top) {
            FarlinkStatusBanner(text: state.loading
                ? (state.connectionUnconfirmed ? "正在连接 Farlink…" : "正在同步信息…")
                : (state.sessions.isEmpty ? nil : state.error), busy: state.loading)
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(16)) } catch { return }
                if !state.loading && !actionInProgress { await state.refresh(flow) }
            }
        }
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
        .alert("无法更新聊天", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("确定", role: .cancel) {}
        } message: { Text(actionError ?? "") }
        .confirmationDialog("为新会话选择项目", isPresented: $choosingProject, titleVisibility: .visible) {
            ForEach(projectChoices, id: \.id) { project in
                Button(project.name) { Task { await createSession(in: project) } }
            }
        }
        .navigationDestination(item: $createdSession) { entry in
            if let createdOn { WorkspaceChat(device: createdOn, session: entry, flow: flow, openSession: openSession) }
        }
    }

    private func createSession(in project: WorkspaceSession.Project) async {
        guard let device = state.device else { return }
        createdOn = device.id
        createdSession = .init(id: UUID().uuidString, title: "新会话", draft: false, archived: false, project: project)
    }

    private func catalog(_ device: WorkspaceDevice) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Menu {
                ForEach(WorkspaceDeviceGroup.displayGroups(state.devices)) { group in
                    let selected = group.primary
                    Button {
                        Task { await state.refresh(flow, selecting: selected.id) }
                    } label: {
                        if device.id == selected.id { Label(selected.name, image: "OpenAICheck") }
                        else { Text(selected.name) }
                    }
                }
                NavigationLink("管理设备", value: WorkspaceDestination.devices)
            } label: {
                Label(device.name, image: "OpenAIDesktop")
            }
            .font(.subheadline)
            if !device.online || state.connectionUnconfirmed {
                Text(state.connectionUnconfirmed ? "连接状态无法确认 · 已显示本机记录" : "电脑离线 · 已显示本机记录")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if let error = state.error {
                Text(error).font(.footnote).foregroundStyle(.secondary)
            }
            dashboardGroup("项目", expanded: projectsExpanded, toggle: { projectsExpanded.toggle() }) {
                let grouped = Dictionary(grouping: state.visibleSessions(device: device.id).compactMap { session in
                    session.project.map { (session: session, project: $0) }
                }, by: { $0.project.id })
                ForEach(grouped.keys.sorted(), id: \.self) { key in
                    if let entries = grouped[key], let project = entries.first?.project {
                        dashboardGroup(project.name, expanded: expandedProjects.contains(key), isProject: true,
                                       projectRunning: device.online && entries.contains { $0.session.activity == "running" },
                                       toggle: {
                            if !expandedProjects.insert(key).inserted { expandedProjects.remove(key) }
                        }) {
                            ForEach(entries, id: \.session.id) { row($0.session, device: device.id) }
                        }
                    }
                }
            }
            dashboardGroup("最近", expanded: recentExpanded, toggle: { recentExpanded.toggle() }) {
                ForEach(state.visibleSessions(device: device.id)) { row($0, device: device.id) }
                if state.visibleSessions(device: device.id).isEmpty && state.error == nil {
                    Text("这台电脑的 Farlink 工作区暂无会话").foregroundStyle(.secondary).padding(.vertical, 12)
                }
            }
        }
        .padding(.top, 5)
    }

    private func dashboardGroup<Content: View>(_ title: String, expanded: Bool, isProject: Bool = false,
                                                projectRunning: Bool = false,
                                                toggle: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
        let folderWidth: CGFloat = 22
        let labelSpacing: CGFloat = 10
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { toggle() }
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
                    Spacer(minLength: 8)
                    dashboardTrailing {
                        if isProject {
                            if projectRunning { WorkspaceRunningIndicator() }
                        } else {
                            Image("OpenAIChevronRight").resizable().scaledToFit().frame(width: 17, height: 17)
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                                .shadow(color: .primary.opacity(0.44), radius: 0.4)
                        }
                    }
                }
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "已展开" : "已折叠")
            if expanded {
                VStack(alignment: .leading, spacing: 4, content: content)
                    .padding(.leading, isProject ? folderWidth + labelSpacing : 0)
                    .transition(.opacity)
            }
        }
    }

    private func dashboardTrailing<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content().frame(width: 18, height: 18, alignment: .center)
    }

    private func row(_ session: WorkspaceSession, device: String) -> some View {
        let preference = state.preference(for: session, device: device)
        return NavigationLink(value: WorkspaceDestination.session(device: device, entry: session)) {
            HStack(spacing: 9) {
                Text(session.title).foregroundStyle(.primary)
                Spacer(minLength: 8)
                if preference.pinned {
                    Image("OpenAIPinFilled").resizable().scaledToFit().frame(width: 14, height: 14).foregroundStyle(.secondary)
                }
                dashboardTrailing {
                    if session.activity == "running", state.device?.online == true {
                        WorkspaceRunningIndicator()
                    } else if preference.unread {
                        Circle().fill(FarlinkTheme.action).frame(width: 8, height: 8)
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
            .disabled(state.device?.online != true || state.connectionUnconfirmed || session.activity == "running")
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
                .disabled(state.device?.online != true || state.connectionUnconfirmed || session.activity == "running")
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { time in
            let angle = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.95) / 0.95
            Image("LucideLoaderCircle").renderingMode(.template).resizable().scaledToFit()
                .frame(width: 16, height: 16)
                .rotationEffect(.degrees(reduceMotion ? 0 : 360 * angle))
        }
        .foregroundStyle(FarlinkTheme.action)
        .accessibilityLabel("运行中")
    }
}

struct WorkspaceSettings: View {
    let state: WorkspaceState
    var checkForUpdate: (@MainActor () async -> Void)? = nil
    @State private var checkingUpdates = false

    var body: some View {
        List {
            Section("账户") {
                NavigationLink(value: WorkspaceDestination.account) {
                    Label("账户", image: "OpenAIUser")
                }
            }
            Section("连接与通知") {
                NavigationLink(value: WorkspaceDestination.devices) {
                    LabeledContent {
                        Text(state.devices.isEmpty ? "未配对" : state.devices.contains(where: \.online) ? "在线" : "离线")
                    } label: {
                        Label("设备", image: "OpenAIDesktop")
                    }
                }
                NavigationLink(value: WorkspaceDestination.notifications) {
                    Label("通知", image: "OpenAIBell")
                }
            }
            Section("外观与存储") {
                NavigationLink(value: WorkspaceDestination.appearance) {
                    Label("外观", image: "OpenAIMoon")
                }
                NavigationLink(value: WorkspaceDestination.historyCache) {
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
    @AppStorage("farlink.inAppBanners") private var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var visibleText: String?
    @State private var visibleBusy = false

    var body: some View {
        Group {
            if enabled, let visibleText {
                HStack(spacing: 10) {
                    if visibleBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image("OpenAIInfoCircle").resizable().scaledToFit().frame(width: 18, height: 18)
                    }
                    Text(visibleText).font(.subheadline.weight(.medium)).lineLimit(2)
                    Spacer(minLength: 4)
                    Button { self.visibleText = nil } label: {
                        Image("OpenAIX").resizable().scaledToFit().frame(width: 17, height: 17)
                            .frame(width: 44, height: 44)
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
                            .glassEffect(.regular, in: shape)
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
        }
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

private struct WorkspaceAppearance: View {
    @AppStorage("farlink.colorScheme") private var selection: WorkspaceColorScheme = .system

    var body: some View {
        Form {
            Picker("外观", selection: $selection) {
                ForEach(WorkspaceColorScheme.allCases, id: \.self) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        .navigationTitle("外观")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct WorkspaceHistoryCache: View {
    let accountID: String
    @State private var bytes: Int?
    @State private var confirming = false
    @State private var failed = false

    var body: some View {
        Form {
            Section {
                LabeledContent("已缓存的聊天历史") {
                    if let bytes { Text(Int64(bytes).formatted(.byteCount(style: .file))) }
                    else { ProgressView() }
                }
                Button("清理聊天历史缓存", role: .destructive) { confirming = true }
                    .disabled((bytes ?? 0) == 0)
                if failed { Text("部分缓存未清理，请重试。").foregroundStyle(.secondary) }
            } footer: {
                Text("清理后会在打开聊天时向电脑重新读取历史。草稿和附件会保留。")
            }
        }
        .navigationTitle("聊天历史缓存")
        .navigationBarTitleDisplayMode(.inline)
        .task { bytes = await ChatDiskCache.shared.historyBytes(account: accountID) }
        .confirmationDialog("清理这台手机上的聊天历史缓存？", isPresented: $confirming, titleVisibility: .visible) {
            Button("清理", role: .destructive) {
                Task {
                    failed = !(await ChatDiskCache.shared.clearHistory(account: accountID))
                    bytes = await ChatDiskCache.shared.historyBytes(account: accountID)
                }
            }
        }
    }
}

private struct WorkspaceDeviceGroup: Identifiable {
    let primary: WorkspaceDevice
    let otherAuthorizations: [WorkspaceDevice]
    var id: String { primary.id }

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
    @State private var copied = false
    @State private var scanning = false
    @State private var ticket: String?
    @State private var approval: DesktopAuthorization?
    @State private var approving = false
    @State private var deviceDetail: WorkspaceDevice?
    @State private var rename = ""
    @State private var deviceMessage: String?

    private func authorizationDate(_ device: WorkspaceDevice) -> String {
        guard let authorizedAt = device.authorizedAt else { return "授权日期不可用" }
        return Date(timeIntervalSince1970: Double(authorizedAt) / 1000).formatted(date: .abbreviated, time: .shortened)
    }

    var body: some View {
        List {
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
                    copied = false
                    Task { await state.makePairing(flow) }
                }
                .disabled(state.deviceBusy)
                if let pairing = state.pairing {
                    Text(pairing.code).font(.footnote.monospaced()).textSelection(.enabled)
                    Button(copied ? "已复制" : "复制配对码") {
                        UIPasteboard.general.setItems(
                            [["public.utf8-plain-text": pairing.code]],
                            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(Double(pairing.expiresIn))]
                        )
                        copied = true
                    }
                    Text("在 Windows 的 Farlink 连接程序中输入。配对码只能使用一次。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let error = state.error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                if let deviceMessage { Text(deviceMessage).font(.footnote).foregroundStyle(.secondary) }
                if approving { ProgressView() }
            }
        }
        .listSectionSpacing(.compact)
        .navigationTitle("设备")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .refreshable { await state.refresh(flow) }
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
                            Text("请确认这台电脑在你面前，并核对 Windows 窗口上的数字。确认后电脑会自动连接。")
                        }
                        Button("确认登录并连接") {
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
                    TextField("电脑名称", text: $rename)
                    LabeledContent("状态", value: device.online ? "在线" : "离线")
                    if let platform = device.platform { LabeledContent("操作系统", value: platform) }
                    if let via = device.authorizedVia { LabeledContent("授权方式", value: via) }
                    LabeledContent("有效期", value: Date(timeIntervalSince1970: Double(device.expires) / 1000).formatted(date: .abbreviated, time: .omitted))
                    Button("保存名称") { saveName(device.id) }
                        .disabled(rename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || rename.count > 80)
                    Button("解除绑定", role: .destructive) { remove = device }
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
            Text("解除后，\(device.name) 将无法连接 Farlink。")
        }
    }

    private func inspectTicket() { if ticket != nil { approval = DesktopAuthorization() } }

    private func approve(_ ticket: String, code: String) { approval = nil; self.ticket = nil; deviceMessage = "演示授权已完成。" }

    private func saveName(_ id: String) { deviceDetail = nil }
}

private struct WorkspaceSearch<MenuActions: View>: View {
    let sessions: [WorkspaceSession]
    let device: String?
    let accountID: String
    @ViewBuilder let menuActions: (String, WorkspaceSession) -> MenuActions
    @State private var query = ""
    @State private var contentMatches: Set<String> = []
    @State private var matchedQuery = ""

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        List {
            if let device {
                ForEach(sessions.filter {
                    term.isEmpty || $0.title.localizedCaseInsensitiveContains(term) ||
                        $0.project?.name.localizedCaseInsensitiveContains(term) == true ||
                        (matchedQuery == term && contentMatches.contains($0.id))
                }) { session in
                    NavigationLink(session.title, value: WorkspaceDestination.session(device: device, entry: session))
                        .contextMenu { menuActions(device, session) }
                }
            }
        }
        .searchable(text: $query, prompt: "搜索标题或已缓存的消息")
        .task(id: term) {
            let value = term
            guard !value.isEmpty, let device else { return }
            do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            let matches = await ChatDiskCache.shared.searchHistory(value, account: accountID, device: device, chats: sessions.map(\.id))
            guard !Task.isCancelled else { return }
            contentMatches = matches
            matchedQuery = value
        }
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
    }
}

struct WorkspaceOfflineCapture: View {
    let flow: AuthFlow
    let showSearch: Bool
    var isOnline = false
    @State private var state = WorkspaceState()

    var body: some View {
        NavigationStack {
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
