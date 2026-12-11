import Foundation
enum WorkspaceCacheKind: String, CaseIterable, Identifiable, Sendable {
    case history, images, files
    var id: Self { self }
    var title: String {
        switch self {
        case .history: "聊天记录"
        case .images: "图片缓存"
        case .files: "文档缓存"
        }
    }
}

struct WorkspaceCachedHit: Identifiable, Sendable {
    let id: String
    let chat: String
    let kind: String
    let title: String
    let snippet: String
    var url: URL? = nil
    var preview: Data? = nil
}

struct WorkspaceCacheEntry: Identifiable, Sendable {
    let url: URL
    let bytes: Int
    let saved: Date
    var id: URL { url }
}
