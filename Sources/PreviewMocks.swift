import SwiftUI
import UIKit

struct FarlinkAccount: Sendable {
    let id = "demo-account"
    let name = "演示用户"
    let email = "demo@example.invalid"
}

struct PreviewSession: Sendable { let account = FarlinkAccount() }
struct FarlinkProfile: Sendable { let account: FarlinkAccount; let avatar: Data? }

enum AuthRoute: Hashable {
    case login, register, forgot, verify(email: String, challenge: String), reset(email: String, challenge: String)
    case totp(challenge: String), recovery(challenge: String)
}

enum AuthFailure: LocalizedError {
    case unexpected
    case rejected(code: String)

    var errorDescription: String? {
        switch self {
        case .unexpected: "预览资源不可用。"
        case .rejected(let code): code == "CHAT_IMAGE_UNAVAILABLE" ? "图片暂时不可用。" : "此操作仅适用于正式客户端。"
        }
    }
}

@MainActor @Observable final class AuthFlow {
    var session: PreviewSession? = PreviewSession()
    var path: [AuthRoute] = []
    var error: String?
    var busy = false
    var profile: FarlinkProfile?

    func go(_ route: AuthRoute) { path.append(route) }
    func signOut() async { session = nil }
    func refreshProfile() async {
        if profile == nil { profile = .init(account: FarlinkAccount(), avatar: UIImage(named: "FarlinkMark")?.pngData()) }
    }
    func updateProfile(_ body: Data) async throws { await refreshProfile() }
    func send(_ action: String, _ fields: [String: String], email: String) async -> Bool {
        // Inputs stay on this simulator. Preview has no authentication service.
        session = PreviewSession()
        return true
    }
}

struct DesktopAuthorization {
    let name = "DEMO-STUDIO"
    let platform = "Windows 11"
    let comparisonCode = "123456"
}

struct DesktopScanner: View {
    let scan: (String) -> Void
    let onError: () -> Void

    init(_ scan: @escaping (String) -> Void, onError: @escaping () -> Void) {
        self.scan = scan
        self.onError = onError
    }

    var body: some View {
        Button("使用演示二维码") { scan("demo-pairing") }
    }
}

actor ChatDiskCache {
    struct Scope: Hashable, Sendable { let account: String; let device: String; let chat: String }
    static let shared = ChatDiskCache()
    private var values: [Scope: [String: Data]] = [:]

    func read(_ key: String, in scope: Scope) -> (data: Data, saved: Date)? {
        values[scope]?[key].map { ($0, Date()) }
    }
    func write(_ data: Data, key: String, in scope: Scope) { values[scope, default: [:]][key] = data }
    func remove(_ key: String, in scope: Scope) { values[scope]?.removeValue(forKey: key) }
    func historyBytes(account: String) -> Int { values.filter { $0.key.account == account }.values.flatMap(\.values).reduce(0) { $0 + $1.count } }
    func clearHistory(account: String) -> Bool { values = values.filter { $0.key.account != account }; return true }
    func searchHistory(_ query: String, account: String, device: String, chats: [String]) -> Set<String> {
        query.contains("验收") ? Set(chats.prefix(1)) : []
    }
    func searchContent(_ query: String, account: String, device: String, chats: [String]) -> [WorkspaceCachedHit] {
        guard let chat = chats.first else { return [] }
        return [
            .init(id: "mock-chat", chat: chat, kind: "chat", title: "", snippet: "验收记录中的阅读位置和截图对照"),
            .init(id: "mock-image", chat: chat, kind: "image", title: "界面验收截图.png", snippet: "图像"),
            .init(id: "mock-document", chat: chat, kind: "document", title: "验收报告.pdf", snippet: "文档"),
            .init(id: "mock-page", chat: chat, kind: "page", title: "示例页面", snippet: "验收参考"),
        ]
    }
    func cacheUsage(account: String, scopes: [Scope]) -> [WorkspaceCacheKind: Int] {
        [.history: 2_510_000, .images: 5_200_000, .files: 640_000]
    }
    func clear(_ kind: WorkspaceCacheKind, account: String, scopes: [Scope]) -> Bool { true }
    func entries(_ kind: WorkspaceCacheKind, account: String, scopes: [Scope]) async -> [WorkspaceCacheEntry] {
        guard kind == .images, let data = await MainActor.run(body: { UIImage(named: "FarlinkMark")?.pngData() }) else { return [] }
        return (0..<6).compactMap { index in
            let url = URL.temporaryDirectory.appending(path: "sample-cache-\(index).png")
            guard (try? data.write(to: url)) != nil else { return nil }
            return .init(url: url, bytes: data.count, saved: Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 86_400))
        }
    }
    func removeEntries(_ ids: Set<URL>, kind: WorkspaceCacheKind, account: String, scopes: [Scope]) -> Bool { true }
}
