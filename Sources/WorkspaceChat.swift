import SwiftUI
import UIKit
import ImageIO
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation
import CryptoKit
import QuickLook
import CoreTransferable

struct ChatConnectionNotice: PreferenceKey {
    static let defaultValue: String? = nil
    static func reduce(value: inout String?, nextValue: () -> String?) { value = nextValue() ?? value }
}

private struct ChatPickedVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let size = try received.file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard (1...20_971_520).contains(size) else { throw CocoaError(.fileReadTooLarge) }
            let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let name = received.file.lastPathComponent
            let destination = directory.appendingPathComponent(received.file.pathExtension.isEmpty ? name + ".mov" : name)
            do { try FileManager.default.copyItem(at: received.file, to: destination) }
            catch {
                try? FileManager.default.removeItem(at: directory)
                throw error
            }
            return Self(url: destination)
        }
    }
}

private struct ChatRun: Codable, Sendable {
    let requestId: String
    let turnId: String?
    let status: String
    let preview: String
    var errorCode: String? = nil
}

private struct ChatLiveText: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let turnId: String
    let text: String
}

private struct ChatQueuedEntry: Decodable, Identifiable, Sendable {
    let id: String
    let state: String
    let text: String
    let attachmentCount: Int
}

struct ChatFileReference: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let href: String
    let name: String
}

private struct ChatAttachmentDraft: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let thumbnail: Data?
    var key: String { "draft-attachment:" + id }
}

@MainActor
@Observable
private final class ChatDraftText {
    private let key: String
    private var saveTask: Task<Void, Never>?
    var text: String {
        didSet {
            if text == oldValue { return }
            saveTask?.cancel()
            saveTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                self?.save()
            }
        }
    }

    init(key: String) {
        self.key = key
        text = UserDefaults.standard.string(forKey: key) ?? ""
    }

    func save() {
        saveTask?.cancel()
        saveTask = nil
        UserDefaults.standard.set(text, forKey: key)
    }
}

private struct ChatComposerLayer<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

private struct ChatOutgoingMessage: Codable, Identifiable {
    let id: String
    let text: String
    let attachments: [ChatAttachmentDraft]
    let jpegPreview: Data?
    let previousUserID: String?
    var waiting: Bool
    var dispatched: Bool? = nil
    var retryable: Bool? = nil
    var queued: Bool? = nil
    var parameters: [String: String]? = nil
    var canonicalID: String? = nil
    var acceptedTurnID: String? = nil
    var legacyJPEG: Data? = nil
    var skill: String? = nil

    var imageCount: Int { attachments.filter { $0.thumbnail != nil }.count + (jpegPreview == nil ? 0 : 1) }
    var fileCount: Int { attachments.count - attachments.filter { $0.thumbnail != nil }.count }
}

private struct ChatQuestionReply: Decodable, Identifiable {
    let questionItemId: String
    let question: String
    let answer: String
    var id: String { questionItemId }

    static func decode(_ text: String) -> [Self]? {
        let start = "<send_user_message_question_reply>"
        let end = "</send_user_message_question_reply>"
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasPrefix(start), value.hasSuffix(end), value.count > start.count + end.count,
              let replies = try? JSONDecoder().decode([Self].self,
                from: Data(value.dropFirst(start.count).dropLast(end.count).utf8)),
              (1...3).contains(replies.count) else { return nil }
        return replies
    }
}

private struct ChatImageReference: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
}

private struct ChatGallerySelection: Identifiable {
    let id: String
    let images: [ChatImageReference]
    var isDraft = false
    var thumbnail: UIImage?
    var sourceID: String? = nil
}

struct ChatFileChange: Codable, Equatable, Identifiable, Sendable {
    let path: String
    let kind: String
    let movePath: String?
    var diff: String
    var truncated: Bool
    var added: Int
    var removed: Int
    var id: String { path }
}

private struct ChatFileReview: Identifiable {
    let id: String
    let changes: [ChatFileChange]
}

private struct ChatTurnAction: Codable, Identifiable {
    enum Kind: String, Codable {
        case undo, fork

        var title: String { self == .undo ? "撤销文件变更" : "分支到新聊天" }
    }
    let id: String
    let turnID: String
    let kind: Kind
}

private struct ChatActionResponse: Decodable, Sendable {
    let state: String?
    let revision: String?
    let session: WorkspaceSession?
    let errorCode: String?
}

private struct ChatTimelineRow: Codable, Equatable, Identifiable, Sendable {
    var turnLead: [ChatTimelineRow]? = nil
    let id: String
    let kind: String
    let text: String?
    let title: String?
    let status: String?
    let command: String?
    let output: String?
    let files: [String]?
    let detail: String?
    let images: [ChatImageReference]
    let turnId: String?
    let turnStatus: String?
    let turnDurationMs: Int?
    let phase: String?
    let turnStartedAt: Int?
    let activityType: String?
    let durationMs: Int?
    let exitCode: Int?
    let readNames: [String]?
    var changes: [ChatFileChange]? = nil
    var attachments: [ChatFileReference]? = nil
    var clientId: String? = nil
}

private struct ChatTurn: Identifiable {
    let id: String
    var rows: [ChatTimelineRow] = []

    private static let desktopMarkers = try? NSRegularExpression(
        pattern: #"(?<!\\)\\([#*_\[\]])|^( *\d+)\\(\.)|^( *)\\(-)(?= )|(?<=https)\\(:)(?=//)"#)

    // Also cover prompts cached before the Bridge learned about Desktop line breaks.
    static func displayPrompt(_ text: String) -> String {
        guard text.contains("\\"), text.contains("\n") else { return text }
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        // Desktop exports also escape list markers and URL punctuation.
        let exported = lines.dropLast().prefix(12).filter {
            $0.trimmingCharacters(in: .whitespaces).hasSuffix("\\")
        }.count >= 2
        var fence: String?
        for i in lines.indices {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            if let marker = fence {
                if line.hasPrefix(marker) { fence = nil }
                continue
            }
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                fence = String(line.prefix(3))
                continue
            }
            guard !line.contains(":\\"), !line.hasPrefix("\\\\"),
                  !lines[i].hasPrefix("    "), !lines[i].hasPrefix("\t") else { continue }
            if i + 1 < lines.count, line.hasSuffix("\\"), !line.hasSuffix("\\\\"),
               exported || !line.hasSuffix(" \\"), let end = lines[i].lastIndex(of: "\\") {
                lines[i].removeSubrange(end...)
            }
            if exported, let desktopMarkers, lines[i].contains("\\"), !lines[i].contains("`") {
                let value = lines[i]
                lines[i] = desktopMarkers.stringByReplacingMatches(in: value,
                    range: NSRange(value.startIndex..., in: value), withTemplate: "$1$2$3$4$5$6")
            }
        }
        return lines.joined(separator: "\n")
    }

    var openingPrompt: ChatTimelineRow? {
        // A cached prefix can predate turnLead. Later pages can carry the
        // original prompt even when the first cached row has no context.
        for row in rows {
            if let lead = row.turnLead?.first, lead.kind == "user", lead.turnId == id {
                return rows.first(where: { $0.kind == "user" && $0.id == lead.id }) ?? lead
            }
        }
        return rows.first?.kind == "user" ? rows.first : nil
    }

    func showsLiveTimer(lastRow: ChatTimelineRow?, running: Bool, activeID: String?) -> Bool {
        guard let tail = rows.last, tail.id == lastRow?.id, tail.turnId == lastRow?.turnId,
              running, activeID == nil || activeID == id else { return false }
        return tail.turnStatus == "inProgress" || tail.turnStatus?.isEmpty != false
    }

    // Include page context for delivery reconciliation without inserting extra
    // timeline rows or changing pagination anchors. Prefer the actual row.
    static func userRows(_ rows: [ChatTimelineRow]) -> [ChatTimelineRow] {
        var seen = Set(rows.lazy.filter { $0.kind == "user" }.map(\.id))
        var result: [ChatTimelineRow] = []
        for row in rows {
            if let lead = row.turnLead?.first, lead.kind == "user",
               let id = row.turnId, lead.turnId == id, seen.insert(lead.id).inserted {
                result.append(lead)
            }
            if row.kind == "user" { result.append(row) }
        }
        return result
    }

    // An overlapping page may have no new IDs, but still supplies context
    // missing in a pre-turnLead cache. Never replace live body/status here.
    static func restoreLeads(_ incoming: [ChatTimelineRow], in rows: inout [ChatTimelineRow]) {
        for row in incoming {
            guard let lead = row.turnLead?.first, let turn = row.turnId, lead.kind == "user",
                  lead.turnId == turn, let index = rows.firstIndex(where: {
                      $0.id == row.id && $0.turnId == turn && $0.turnLead?.first == nil
                  }) else { continue }
            rows[index].turnLead = [lead]
        }
    }

    static func group(_ rows: [ChatTimelineRow]) -> [Self] {
        var result: [Self] = []
        var turns: [String: Int] = [:]
        var lastID: String?
        for row in rows {
            let explicit = row.turnId.flatMap { $0.isEmpty ? nil : $0 }
            let id = explicit ?? (row.kind == "user" ? row.id : lastID ?? row.id)
            let index: Int
            if let existing = turns[id] {
                index = existing
            } else {
                index = result.count
                turns[id] = index
                result.append(.init(id: id))
            }
            result[index].rows.append(row)
            lastID = id
        }
        return result
    }

    // Shared presentation rules. Providers only supply the semantic event type.
    private static let activities: [(kind: String, title: String, icon: String)] = [
        ("read", "已读取文件", "OpenAIFile"),
        ("commandExecution", "运行了命令", "OpenAITerminal"),
        ("imageView", "查看了图片", "OpenAIImages"),
        ("webSearch", "搜索了网页", "OpenAISearch"),
        ("mcpToolCall", "调用 MCP 工具", "OpenAIConnectorsConnectedApps"),
        ("dynamicToolCall", "调用工具", "OpenAITools"),
        ("imageGeneration", "生成图像", "OpenAIImages"),
        ("plan", "更新计划", "OpenAIAutoSuggestedEdits")
    ]

    static func activityKind(_ row: ChatTimelineRow) -> String {
        row.readNames?.isEmpty == false ? "read" : row.activityType ?? ""
    }

    static func activityIcon(_ row: ChatTimelineRow) -> String {
        let kind = activityKind(row)
        if kind == "fileChange" { return "OpenAIFile" }
        return activities.first { $0.kind == kind }?.icon ?? "OpenAICode"
    }

    var activityHeading: (title: String, icon: String) {
        let kinds = Set(rows.map(Self.activityKind))
        let items = Self.activities.filter { kinds.contains($0.kind) }
        guard let first = items.first else { return (rows.last?.title ?? "执行记录", "OpenAICode") }
        return (items.map { $0.title }.joined(separator: "、"), first.icon)
    }

    static func standalone(_ row: ChatTimelineRow) -> Bool {
        row.kind == "activity" && (row.activityType == "contextCompaction" || row.activityType == "reconnecting")
    }

    static func batches(_ rows: [ChatTimelineRow]) -> [Self] {
        var result: [Self] = []
        for row in rows {
            let previous = result.last?.rows.first
            let joinsTools = previous.map { $0.kind == "activity" && !standalone($0) } ?? false
            if row.kind != "activity" || standalone(row) || !joinsTools {
                result.append(Self(id: row.id))
            }
            result[result.count - 1].rows.append(row)
        }
        return result
    }
}

private struct ChatSnapshot: Codable, Sendable {
    struct State: Codable, Sendable {
        let canSend: Bool
        let run: ChatRun?
        let externalRunning: Bool?
        let externalTurnId: String?
        let requests: [ChatRequest]?

        var cacheable: Self { .init(canSend: canSend, run: run, externalRunning: externalRunning, externalTurnId: externalTurnId, requests: nil) }
    }
    struct Message: Codable, Sendable, Equatable {
        struct Content: Codable, Sendable, Equatable { let text: String? }
        let role: String?
        let content: [Content]?
        var text: String { content?.compactMap(\.text).joined(separator: "\n") ?? "" }
        var isUser: Bool { role == "user" }
    }
    let messages: [Message]?
    let chat: State?
    let timeline: [ChatTimelineRow]?
    let files: [ChatFileReference]?
    var historyCursor: String? = nil
    var historyKnown: Bool? = nil
    var extendedHistory: Bool? = nil
    var historyBoundaryID: String? = nil
    var imagePageCursors: [String: String]? = nil
}

private struct ChatPreviewFile: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct ChatQuickLook: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { url as NSURL }
    }
}

private func chatElapsed(_ milliseconds: Int) -> String {
    let elapsed = max(0, milliseconds / 1000)
    let parts = [(elapsed / 3600, "小时"), (elapsed % 3600 / 60, "分钟"), (elapsed % 60, "秒")]
    let values = parts.filter { $0.0 > 0 }.map { "\($0.0)\($0.1)" }
    return values.isEmpty ? "0秒" : values.joined(separator: " ")
}

private struct ChatTurnActionSheet: View {
    @Environment(\.farlinkAccent) private var accent
    let action: ChatTurnAction
    let recovery: Bool
    let prepare: () async throws -> ChatActionResponse
    let perform: (String?, Bool) async throws -> ChatActionResponse
    @Environment(\.dismiss) private var dismiss
    @State private var inspecting = false
    @State private var executing = false
    @State private var uncertain = false
    @State private var finished = false
    @State private var revision: String?
    @State private var message: String?

    private var checking: Bool { recovery || uncertain }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(action.kind.title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(action.kind == .undo
                 ? "撤销会反向应用本轮记录的文件改动。若文件与确认时不同，操作会停止。"
                 : "创建一条保留到此回复为止的新聊天。")
                .foregroundStyle(.secondary)
            if inspecting || executing { ProgressView() }
            Spacer(minLength: 0)
            Button {
                Task { await submit() }
            } label: {
                Text(checking ? "核对结果" : action.kind == .undo ? "确认撤销" : "创建分支")
                    .frame(maxWidth: .infinity, minHeight: 42)
            }
            .farlinkGlassButton(prominent: true)
            .tint(action.kind == .undo && !checking ? .red : accent)
            .disabled(inspecting || executing || finished || (!checking && action.kind == .undo && revision == nil))
            Button("关闭") { dismiss() }.frame(maxWidth: .infinity, minHeight: 36)
                .disabled(executing)
        }
        .padding(24)
        .overlay(alignment: .top) { FarlinkStatusBanner(text: message) }
        .presentationDetents([.height(340), .medium])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(executing)
        .task {
            guard action.kind == .undo, !recovery else { return }
            inspecting = true
            defer { inspecting = false }
            do {
                let result = try await prepare()
                revision = result.revision
                if result.state == "completed" { finished = true; message = "这一轮文件变更已撤销。" }
                else if result.state == "uncertain" { finished = true; message = "另一条请求尚未确认结果。" }
            } catch { message = error.localizedDescription }
        }
    }

    private func submit() async {
        guard !executing else { return }
        executing = true
        defer { executing = false }
        message = nil
        do {
            let result = try await perform(revision, checking)
            switch result.state {
            case "completed": finished = true
            case "not_sent":
                finished = true
                message = AuthFailure.rejected(code: result.errorCode ?? "ACTION_UNAVAILABLE").localizedDescription
            default:
                uncertain = true
                message = "结果尚未确认。请核对结果。"
            }
        } catch AuthFailure.rejected(let code) {
            if ["STALE_TURN", "FILES_CHANGED", "ACTION_UNAVAILABLE", "UNDO_UNSUPPORTED", "CHAT_BUSY",
                "OPERATION_NOT_AVAILABLE", "INVALID_INPUT"].contains(code) {
                finished = true
            } else { uncertain = true }
            message = AuthFailure.rejected(code: code).localizedDescription
        } catch {
            uncertain = true
            message = "暂时无法确认结果。连接恢复后可核对。"
        }
    }
}

private struct ChatChangeCounts: View {
    let added: Int
    let removed: Int

    var body: some View {
        HStack(spacing: 6) {
            Text("+\(added)").foregroundStyle(.green)
            Text("−\(removed)").foregroundStyle(.red)
        }
        .font(.subheadline.monospacedDigit())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("增加 \(added) 行，删除 \(removed) 行")
    }
}

private struct ChatChangesSheet: View {
    let changes: [ChatFileChange]
    var allowApproval = false
    var approve: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(changes) { change in
                        VStack(alignment: .leading, spacing: 0) {
                            HStack {
                                Image("OpenAIFile").resizable().scaledToFit().frame(width: 17, height: 17)
                                    .foregroundStyle(.secondary)
                                Text(change.path).font(.subheadline).lineLimit(2)
                                Spacer(minLength: 6)
                                ChatChangeCounts(added: change.added, removed: change.removed)
                            }
                            .padding(12)
                            Divider()
                            if let moved = change.movePath {
                                Text("移至 " + moved).font(.footnote).foregroundStyle(.secondary).padding(10)
                            }
                            if change.truncated {
                                Label("仅显示部分差异", image: "OpenAIInfoCircle")
                                    .font(.footnote).foregroundStyle(.secondary).padding(10)
                            }
                            if change.diff.isEmpty {
                                Text("这次变更没有可显示的差异正文。").foregroundStyle(.secondary).padding(10)
                            } else {
                                ChatDiffLines(patch: change.diff)
                            }
                        }
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(12)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("文件变更")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                if allowApproval { ToolbarItem(placement: .confirmationAction) { Button("允许本次") { confirming = true } } }
            }
            .confirmationDialog("确认应用本次文件变更？", isPresented: $confirming, titleVisibility: .visible) {
                Button("允许本次") {
                    guard allowApproval else { return }
                    approve?()
                    dismiss()
                }
            }
        }
    }
}

private struct ChatDiffLines: View {
    private struct Line {
        let old: Int?
        let new: Int?
        let text: String
        let mark: Character?

        var tint: Color {
            switch mark {
            case "+": .green.opacity(0.14)
            case "-": .red.opacity(0.13)
            case "@": .secondary.opacity(0.09)
            default: .clear
            }
        }
    }

    let patch: String

    var body: some View {
        let lines = Self.parse(patch)
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        HStack(spacing: 0) {
                            number(line.old)
                            number(line.new)
                            Text(line.mark.map { String($0) } ?? " ").foregroundStyle(.secondary).frame(width: 18)
                            Text(line.text.isEmpty ? " " : line.text)
                                .foregroundStyle(line.mark == "@" ? .secondary : .primary)
                                .fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: 12)
                        }
                        .frame(minHeight: 21)
                        .background(line.tint)
                    }
                }
                .frame(minWidth: geometry.size.width)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
            }
        }
        .frame(height: CGFloat(lines.count) * 21)
    }

    private func number(_ value: Int?) -> some View {
        Text(value.map { String($0) } ?? "").foregroundStyle(.secondary)
            .monospacedDigit()
            .frame(width: 42, alignment: .trailing).padding(.trailing, 6)
            .accessibilityHidden(true)
    }

    private static func parse(_ patch: String) -> [Line] {
        let hunk = /@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/
        var old = 1
        var new = 1
        var inHunk = false
        var text = patch.components(separatedBy: .newlines)
        if text.last == "" { text.removeLast() }
        return text.map { line in
            if let match = line.prefixMatch(of: hunk) {
                old = Int(match.1) ?? 1
                new = Int(match.2) ?? 1
                inHunk = true
                return .init(old: nil, new: nil, text: line, mark: "@")
            }
            if !inHunk && ["diff ", "index ", "--- ", "+++ "].contains(where: { line.hasPrefix($0) }) ||
                line.hasPrefix("\\ No newline") {
                return .init(old: nil, new: nil, text: line, mark: nil)
            }
            if line.hasPrefix("+") {
                defer { new += 1 }
                return .init(old: nil, new: new, text: String(line.dropFirst()), mark: "+")
            }
            if line.hasPrefix("-") {
                defer { old += 1 }
                return .init(old: old, new: nil, text: String(line.dropFirst()), mark: "-")
            }
            defer { old += 1; new += 1 }
            return .init(old: old, new: new, text: line.hasPrefix(" ") ? String(line.dropFirst()) : line, mark: nil)
        }
    }
}

private func chatActivityIcon(_ name: String) -> some View {
    Image(name).resizable().scaledToFit().frame(width: 18, height: 18)
        .shadow(color: .secondary.opacity(0.55), radius: 0.4)
        .frame(width: 21, height: 21)
        .accessibilityHidden(true)
}

private func chatActivityLabel(_ title: String, icon: String) -> some View {
    HStack(spacing: 8) {
        chatActivityIcon(icon)
        Text(title).lineLimit(1)
    }
    .frame(minHeight: 31, alignment: .leading)
    .font(.system(size: 19))
    .foregroundStyle(.secondary)
}

private struct ChatDisclosure<Content: View>: View {
    let title: String
    let icon: String?
    let initiallyExpanded: Bool
    var liveStart: Int? = nil
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var overrideExpanded: Bool?

    private var expanded: Bool { overrideExpanded ?? initiallyExpanded }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                overrideExpanded = !expanded
            } label: {
                HStack(spacing: 8) {
                    if let icon { chatActivityIcon(icon) }
                    if let liveStart {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(title + " " + chatElapsed(Int(context.date.timeIntervalSince1970 * 1000) - liveStart))
                                .monospacedDigit().lineLimit(1)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    } else { Text(title).lineLimit(1) }
                    Image("OpenAIChevronRight").resizable().scaledToFit().frame(width: 16, height: 16)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: expanded)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: icon == nil ? 32 : 31)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .font(.system(size: 19))
            .foregroundStyle(.secondary)
            .accessibilityValue(expanded ? "已展开" : "已折叠")
            if icon == nil {
                Rectangle().fill(Color(uiColor: .separator))
                    .frame(height: 1)
                    .padding(.vertical, 10)
                    .accessibilityHidden(true)
            }
            ChatReveal(expanded: expanded) { _ in
                content().padding(.bottom, icon == nil ? 14 : 6)
            }
        }
        .clipped()
        .onChange(of: initiallyExpanded) { _, _ in overrideExpanded = nil }
    }
}

@MainActor
private final class ChatThumbnailCache {
    private let images = NSCache<NSString, UIImage>()

    init() { images.totalCostLimit = 24 * 1_024 * 1_024 }

    subscript(key: String) -> UIImage? {
        get { images.object(forKey: key as NSString) }
        set {
            if let newValue, let pixels = newValue.cgImage {
                images.setObject(newValue, forKey: key as NSString, cost: pixels.bytesPerRow * pixels.height)
            }
        }
    }

    static func thumbnail(_ bytes: Data, maxPixelSize: Int = 1080) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let pixels = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: pixels)
    }
}

private struct ChatThumbnailButton<Content: View>: View {
    let name: String
    let id: String
    let namespace: Namespace.ID
    let open: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        Button(action: open) {
            content()
                .contentShape(Rectangle())
                .farlinkGallerySource(id, namespace: namespace)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}

private struct ChatInlineImage: View {
    let reference: ChatImageReference
    let sourceID: String
    let thumbnailSide: CGFloat?
    let namespace: Namespace.ID
    let open: (UIImage?) -> Void
    let load: @MainActor () async throws -> UIImage
    @State private var image: UIImage?
    @State private var failure = false

    var body: some View {
        Group {
            if let image {
                ChatThumbnailButton(name: reference.name, id: sourceID, namespace: namespace, open: { open(image) }) {
                    if let thumbnailSide {
                        Image(uiImage: image)
                            .resizable().scaledToFill()
                            .frame(width: thumbnailSide, height: thumbnailSide)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    } else {
                        Image(uiImage: image)
                            .resizable().scaledToFit()
                            .frame(maxWidth: 320, maxHeight: 350)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                .accessibilityHint("打开大图")
            } else {
                ChatThumbnailButton(name: reference.name, id: sourceID, namespace: namespace, open: { open(nil) }) {
                    placeholder {
                        if failure {
                            Image("OpenAIArrowRotateCw").resizable().scaledToFit().frame(width: 22, height: 22)
                        } else {
                            ProgressView()
                        }
                    }
                }
                .accessibilityHint(failure ? "打开大图并重试加载" : "打开大图")
            }
        }
        .buttonStyle(.plain)
        .task(id: reference.id) {
            guard image == nil else { return }
            do { image = try await load() }
            catch where !Task.isCancelled { failure = true }
            catch {}
        }
    }

    private func placeholder<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .foregroundStyle(.secondary)
            .frame(width: thumbnailSide ?? 120, height: thumbnailSide ?? 120)
            .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: thumbnailSide == nil ? 12 : 9))
            .contentShape(RoundedRectangle(cornerRadius: 12))
    }
}

private struct ChatUserText: View {
    let text: String
    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var limitedHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ChatReveal(expanded: expanded, previewHeight: limitedHeight) { mounted in
                Text(text)
                    .font(.system(size: 20))
                    .lineSpacing(6)
                    .lineLimit(mounted ? nil : 7)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .background(alignment: .topLeading) {
                        if !mounted {
                            Text(text).font(.system(size: 20)).lineSpacing(6).lineLimit(8)
                            .fixedSize(horizontal: false, vertical: true).hidden()
                            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { fullHeight = $0 }
                                .accessibilityHidden(true)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                        if !mounted { limitedHeight = height }
                    }
            }
            if expanded || fullHeight > limitedHeight + 1 {
                Button(expanded ? "收起" : "显示更多") { setExpanded(!expanded) }
                .font(.footnote.weight(.medium))
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .clipped()
        #if CHAT_CAPTURE
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("farlink.capture.toggle-long"))) { event in
            if text.hasPrefix("折叠验收："), let value = event.object as? Bool { setExpanded(value) }
        }
        #endif
        .contextMenu {
            Button { UIPasteboard.general.string = text } label: { Label("复制", image: "OpenAICopy") }
        }
    }

    private func setExpanded(_ target: Bool) {
        expanded = target
    }
}

private struct ChatScrollRequest: Equatable {
    let target: String
    let anchor: UnitPoint
    let animated: Bool
    private let id = UUID()
}

@MainActor
private final class ChatScrollDriver: NSObject {
    var visibleTurns: [String] = []
    private(set) weak var scrollView: UIScrollView?
    private var sizeObservation: NSKeyValueObservation?
    private var offsetObservation: NSKeyValueObservation?
    private var pendingCorrection = false
    private var pendingMeasurement = false
    private var legacyMomentum: Task<Void, Never>?
    private let legacyAnchors = NSMapTable<NSString, UIView>(keyOptions: .strongMemory, valueOptions: .weakMemory)
    var followsLatest: (() -> Bool)?
    var updateAtBottom: ((Bool) -> Void)?
    var updateLegacyGesture: ((Bool, Bool) -> Void)?

    func observe(_ view: UIScrollView) {
        guard view !== scrollView else { return }
        if #unavailable(iOS 18) {
            scrollView?.panGestureRecognizer.removeTarget(self, action: #selector(legacyPan(_:)))
            view.panGestureRecognizer.addTarget(self, action: #selector(legacyPan(_:)))
        }
        scrollView = view
        sizeObservation = view.observe(\.contentSize, options: [.old, .new]) { [weak self] _, change in
            guard let previous = change.oldValue, let current = change.newValue, current.height != previous.height else { return }
            // UIKit emits content-size changes during layout. Use its committed
            // viewport after SwiftUI finishes applying the same layout.
            MainActor.assumeIsolated { self?.correctAfterLayout() }
        }
        offsetObservation = view.observe(\.contentOffset) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.measureAfterLayout() }
        }
    }

    func registerLegacyAnchor(_ anchor: UIView, id: String) {
        legacyAnchors.setObject(anchor, forKey: id as NSString)
    }

    func readingTurns() -> Set<String> {
        if #available(iOS 18, *) { return Set(visibleTurns) }
        guard let scrollView else { return [] }
        let viewport = scrollView.bounds.inset(by: scrollView.adjustedContentInset)
        return Set(legacyAnchors.keyEnumerator().allObjects.compactMap { value in
            guard let id = value as? NSString, let anchor = legacyAnchors.object(forKey: id),
                  anchor.isDescendant(of: scrollView),
                  anchor.convert(anchor.bounds, to: scrollView).intersects(viewport) else { return nil }
            return id as String
        })
    }

    @objc private func legacyPan(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began, .changed:
            legacyMomentum?.cancel()
            updateLegacyGesture?(true, false)
        case .ended, .cancelled, .failed:
            legacyMomentum?.cancel()
            legacyMomentum = Task { @MainActor [weak self] in
                await Task.yield()
                while !Task.isCancelled, self?.scrollView?.isDecelerating == true {
                    do { try await Task.sleep(for: .milliseconds(24)) } catch { return }
                }
                guard !Task.isCancelled, let self, let view = scrollView else { return }
                let bottom = max(-view.adjustedContentInset.top,
                    view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height)
                updateLegacyGesture?(false, view.contentOffset.y >= bottom - 2)
            }
        default: break
        }
    }

    private func measureAfterLayout() {
        guard !pendingMeasurement else { return }
        pendingMeasurement = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            pendingMeasurement = false
            guard let view = scrollView else { return }
            let inset = view.adjustedContentInset
            let bottom = max(-inset.top, view.contentSize.height + inset.bottom - view.bounds.height)
            updateAtBottom?(view.contentOffset.y >= bottom - 2)
        }
    }

    private func correctAfterLayout() {
        guard !pendingCorrection else { return }
        pendingCorrection = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            pendingCorrection = false
            if followsLatest?() == true { moveToBottom(animated: false) }
            else { clampAfterShrink() }
            measureAfterLayout()
        }
    }

    private func clampAfterShrink() {
        guard let view = scrollView, !view.isTracking, !view.isDragging else { return }
        let inset = view.adjustedContentInset
        let bottom = max(-inset.top, view.contentSize.height + inset.bottom - view.bounds.height)
        if view.contentOffset.y > bottom + 1 { moveToBottom(animated: false) }
    }

    @discardableResult
    func moveToBottom(animated: Bool) -> Bool {
        guard let view = scrollView else { return false }
        let inset = view.adjustedContentInset
        let bottom = max(-inset.top, view.contentSize.height + inset.bottom - view.bounds.height)
        guard !view.isTracking && !view.isDragging else { return false }
        if abs(view.contentOffset.y - bottom) > 1 || abs(view.contentOffset.x + inset.left) > 1 {
            view.setContentOffset(CGPoint(x: -inset.left, y: bottom), animated: animated)
        }
        return true
    }
}

private struct ChatScrollProbe: UIViewRepresentable {
    let driver: ChatScrollDriver
    let followsLatest: () -> Bool
    let updateAtBottom: (Bool) -> Void
    let updateLegacyGesture: (Bool, Bool) -> Void

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        updateUIView(view, context: context)
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.driver = driver
        driver.followsLatest = followsLatest
        driver.updateAtBottom = updateAtBottom
        driver.updateLegacyGesture = updateLegacyGesture
    }

    final class Probe: UIView {
        weak var driver: ChatScrollDriver?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var current = superview
            while let view = current {
                if let scroll = view as? UIScrollView {
                    driver?.observe(scroll)
                    return
                }
                current = view.superview
            }
        }
    }
}

@MainActor
private final class ChatScrollTrace: NSObject {
    weak var scroll: UIScrollView?
    var phase = ""
    var readingY: CGFloat?
    private var displayLink: CADisplayLink?
    private var samples = ["time,phase,x,y,bottom,height,rangeGap"]
    private var invalid = 0
    private var shifted = 0
    private var unstable = 0
    private var pinSamples = 0
    private var pinMisses = 0
    private var recording: ChatReplayRecording?

    init(scroll: UIScrollView) { self.scroll = scroll }
    static func bottom(_ scroll: UIScrollView) -> CGFloat {
        max(-scroll.adjustedContentInset.top, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
    }

    func begin(_ phase: String, recordingTo file: URL?) throws {
        self.phase = phase
        if let file {
            guard let window = scroll?.window else { throw CocoaError(.fileWriteUnknown) }
            recording = try ChatReplayRecording(window: window, file: file)
        }
        let link = CADisplayLink(target: self, selector: #selector(sample))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func stop() { displayLink?.invalidate(); displayLink = nil }

    @objc private func sample(_ link: CADisplayLink) {
        guard let scroll else { invalid += 1; return }
        let x = scroll.contentOffset.x + scroll.adjustedContentInset.left
        let y = scroll.contentOffset.y
        let last = Self.bottom(scroll)
        let floor = -scroll.adjustedContentInset.top
        let gap = last - y
        samples.append("\(link.timestamp),\(phase),\(x),\(y),\(last),\(scroll.contentSize.height),\(gap)")
        if !x.isFinite || !y.isFinite || !last.isFinite || y < floor - 3 || y > last + 3 { invalid += 1 }
        if abs(x) > 1 { shifted += 1 }
        if ["reading", "connection-lost", "resync"].contains(phase),
           let readingY, abs(y - readingY) > 12 { unstable += 1 }
        if phase == "following-again" {
            pinSamples += 1
            if abs(gap) > 12 { pinMisses += 1 }
        }
        recording?.capture(at: link.timestamp)
    }

    func finish(at path: URL, bottomButton: Bool, collapseFailures: Int) async {
        stop()
        let gap = scroll.map { abs(Self.bottom($0) - $0.contentOffset.y) } ?? .infinity
        let summary = "samples=\(samples.count-1) invalid=\(invalid) shifted=\(shifted) readingDrift=\(unstable) pinMisses=\(pinMisses)/\(pinSamples) bottomGap=\(gap) bottomButton=\(bottomButton) collapseFailures=\(collapseFailures)"
        try? Data(samples.joined(separator: "\n").utf8).write(to: path.appendingPathComponent("scroll-replay.csv"))
        try? Data(summary.utf8).write(to: path.appendingPathComponent("scroll-replay.txt"))
        let recorded = await recording?.finish() ?? true
        let passed = recorded && samples.count > 100 && invalid == 0 && shifted == 0 && unstable == 0 &&
            pinSamples > 20 && pinMisses <= pinSamples / 10 && gap < 3 && !bottomButton && collapseFailures == 0
        try? Data((passed ? "passed" : "failed").utf8).write(to: path.appendingPathComponent("farlink-replay-done"))
    }
}

private struct ChatLegacyTurnAnchor: UIViewRepresentable {
    let id: String
    let driver: ChatScrollDriver

    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ view: UIView, context: Context) {
        driver.registerLegacyAnchor(view, id: id)
    }
}

private struct ChatScrollCallbacks: ViewModifier {
    let driver: ChatScrollDriver
    @Binding var atBottom: Bool
    @Binding var userScrolling: Bool
    @Binding var followingLatest: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.defaultScrollAnchor(.bottom, for: .initialOffset)
                .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.01) { driver.visibleTurns = $0 }
                .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, geometry in
                    updateBottom(geometry)
                }
                .onScrollPhaseChange { _, phase, context in
                    switch phase {
                    case .tracking, .interacting, .decelerating:
                        userScrolling = true
                        followingLatest = false
                    case .idle where userScrolling:
                        userScrolling = false
                        updateBottom(context.geometry)
                        followingLatest = atBottom
                    case .idle:
                        updateBottom(context.geometry)
                    default: break
                    }
                }
        } else {
            content
        }
    }

    @available(iOS 18, *)
    private func updateBottom(_ geometry: ScrollGeometry) {
        let measured = driver.scrollView.map { view in
            let limit = max(-view.adjustedContentInset.top,
                            view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height)
            return view.contentOffset.y >= limit - 2
        } ?? (geometry.visibleRect.maxY >= geometry.contentSize.height - 2)
        if atBottom != measured { atBottom = measured }
    }
}

@MainActor
private final class ChatReplayRecording {
    private weak var window: UIWindow?
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let size: CGSize
    private var start: CFTimeInterval?

    init(window: UIWindow, file: URL) throws {
        self.window = window
        try? FileManager.default.removeItem(at: file)
        size = CGSize(width: Int(window.bounds.width) / 2 * 2, height: Int(window.bounds.height) / 2 * 2)
        writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
        ])
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
    }

    func capture(at time: CFTimeInterval) {
        guard input.isReadyForMoreMediaData, let window, let pool = adaptor.pixelBufferPool else { return }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
                                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        if let context {
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: false)
            UIGraphicsPopContext()
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        guard context != nil else { return }
        if start == nil { start = time }
        adaptor.append(buffer, withPresentationTime: CMTime(seconds: time - (start ?? time), preferredTimescale: 60_000))
    }

    func finish() async -> Bool {
        input.markAsFinished()
        // Completion runs on an arbitrary AVFoundation queue; only resume the continuation there.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        return writer.status == .completed
    }
}

private struct ChatWorkspaceBrowser: View {
    struct Page: Decodable, Sendable {
        struct Entry: Decodable, Sendable, Identifiable {
            let name: String
            let path: String
            let kind: String
            var id: String { path }
        }
        let path: String
        let name: String
        var entries: [Entry]
        let next: String?
    }

    struct Preview: Decodable, Sendable { let text: String }

    let list: @MainActor (String, String?) async throws -> Page
    let read: @MainActor (String) async throws -> Preview
    let git: @MainActor () async throws -> ChatWorkspaceGit.Snapshot
    @Environment(\.dismiss) private var dismiss
    @State private var page: Page?
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let page {
                    if !page.path.isEmpty {
                        Button {
                            let parent = page.path.split(separator: "/").dropLast().joined(separator: "/")
                            Task { await refresh(parent) }
                        } label: { Label("上一级", image: "OpenAIFolder") }
                    }
                    Section(page.path.isEmpty ? page.name : page.path) {
                        if page.entries.isEmpty && !loading { Text("文件夹为空").foregroundStyle(.secondary) }
                        ForEach(page.entries) { entry in
                            if entry.kind == "directory" {
                                Button { Task { await refresh(entry.path) } } label: {
                                    Label(entry.name, image: "OpenAIFolder")
                                }
                            } else {
                                NavigationLink {
                                    WorkspaceTextPreview(name: entry.name) { try await read(entry.path) }
                                } label: { Label(entry.name, image: "OpenAIFile") }
                            }
                        }
                        if let next = page.next {
                            Button("加载更多") { Task { await refresh(page.path, cursor: next) } }
                        }
                    }
                }
                if loading { ProgressView() }
                if error != nil {
                    Button("重试") { Task { await refresh(page?.path ?? "") } }
                }
            }
            .navigationTitle("工作区")
            .overlay(alignment: .top) { FarlinkStatusBanner(text: error) }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        ChatWorkspaceGit(load: git)
                    } label: { Label("Git", image: "OpenAIBranch") }
                }
            }
            .task { if page == nil { await refresh("") } }
            .refreshable { await refresh(page?.path ?? "") }
        }
    }

    private func refresh(_ path: String, cursor: String? = nil) async {
        guard !loading else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            var result = try await list(path, cursor)
            if cursor != nil, let previous = page, previous.path == result.path {
                result.entries.insert(contentsOf: previous.entries, at: 0)
            }
            page = result
        } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
}

private struct WorkspaceTextPreview: View {
    let name: String
    let load: @MainActor () async throws -> ChatWorkspaceBrowser.Preview
    @State private var text: String?
    @State private var error: String?

    var body: some View {
        ScrollView {
            if let text {
                Text(text.isEmpty ? "文件为空" : text).font(.system(.body, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding()
            } else if error != nil { Button("重试") { Task { do { text = try await load().text; error = nil } catch { self.error = error.localizedDescription } } } }
            else { ProgressView().padding() }
        }
        .navigationTitle(name)
        .overlay(alignment: .top) { FarlinkStatusBanner(text: error) }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { text = try await load().text }
            catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}

private struct ChatWorkspaceGit: View {
    struct Snapshot: Decodable, Sendable {
        struct Change: Decodable, Sendable { let path: String; let state: String }
        let branch: String
        let changes: [Change]
        let working: String
        let staged: String
        let truncated: Bool
    }

    let load: @MainActor () async throws -> Snapshot
    @State private var status: Snapshot?
    @State private var error: String?

    var body: some View {
            List {
                if let status {
                    Section("分支") { Text(status.branch) }
                    Section("变更") {
                        if status.changes.isEmpty { Text("没有 Git 变更").foregroundStyle(.secondary) }
                        ForEach(Array(status.changes.enumerated()), id: \.offset) { _, change in
                            LabeledContent(change.path, value: change.state)
                        }
                    }
                    if !status.staged.isEmpty {
                        Section("已暂存") { patch(status.staged) }
                    }
                    if !status.working.isEmpty {
                        Section("未暂存") { patch(status.working) }
                    }
                    if status.truncated { Text("变更较多，已显示部分结果。").foregroundStyle(.secondary) }
                } else if error != nil {
                    Button("重试") { Task { await refresh() } }
                } else { ProgressView() }
            }
            .navigationTitle("Git")
            .overlay(alignment: .top) { FarlinkStatusBanner(text: error) }
            .navigationBarTitleDisplayMode(.inline)
            .task { await refresh() }
            .refreshable { await refresh() }
    }

    private func patch(_ text: String) -> some View {
        ScrollView(.horizontal) {
            Text(text).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
        }
    }

    private func refresh() async {
        do { status = try await load(); error = nil }
        catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
}

private struct ChatImageGallery: View {
    let selection: ChatGallerySelection
    let load: @MainActor (ChatImageReference) async throws -> UIImage
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedID: String?
    @State private var sharedPage: (id: String, image: UIImage)?
    @State private var controlsVisible = true
    @State private var zoomed = false
    @GestureState private var dismissOffset: CGFloat = 0

    init(selection: ChatGallerySelection, load: @escaping @MainActor (ChatImageReference) async throws -> UIImage) {
        self.selection = selection
        self.load = load
        _selectedID = State(initialValue: Optional(selection.id))
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(max(0.35, 1 - Double(dismissOffset / 430))).ignoresSafeArea()
            GeometryReader { viewport in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(selection.images) { reference in
                            ChatGalleryPage(reference: reference, selected: selectedID == reference.id,
                                initial: reference.id == selection.id ? selection.thumbnail : nil,
                                load: { try await load(reference) },
                                loaded: { image in
                                    if selectedID == reference.id { sharedPage = image.map { (reference.id, $0) } }
                                }, zoomChanged: { enlarged in
                                    if selectedID == reference.id { zoomed = enlarged }
                                }, toggleControls: {
                                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { controlsVisible.toggle() }
                                })
                                .frame(width: viewport.size.width, height: viewport.size.height)
                                .clipped()
                                .id(reference.id)
                        }
                    }
                    .scrollTargetLayout()
                    .background { ChatGalleryPagingBounds().allowsHitTesting(false) }
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $selectedID)
                .scrollIndicators(.hidden)
                .scrollDisabled(zoomed || selection.images.count < 2)
            }
            .ignoresSafeArea()
            .offset(y: dismissOffset)
            .simultaneousGesture(DragGesture(minimumDistance: 14)
                .updating($dismissOffset) { value, offset, _ in
                    guard !zoomed, value.translation.height > abs(value.translation.width) * 1.35 else { return }
                    offset = value.translation.height
                }
                .onEnded { value in
                    let distance = value.translation.height
                    guard !zoomed, distance > 35, distance > abs(value.translation.width) * 1.35,
                          distance > 110 || value.predictedEndTranslation.height > 190 else { return }
                    dismiss()
                })
            .animation(reduceMotion || dismissOffset != 0 ? nil : .easeOut(duration: 0.20), value: dismissOffset)
            if controlsVisible {
                HStack {
                    Button { dismiss() } label: { controlIcon("OpenAIX") }
                        .accessibilityLabel("关闭预览")
                    Spacer()
                    if let sharedPage, sharedPage.id == selectedID,
                       let reference = selection.images.first(where: { $0.id == selectedID }) {
                        let image = Image(uiImage: sharedPage.image)
                        ShareLink(item: image, preview: SharePreview(reference.name, image: image)) { controlIcon("OpenAIShare") }
                            .accessibilityLabel("共享图片")
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(true)
        .accessibilityAction(.escape) { dismiss() }
        .onChange(of: selectedID) { _, _ in zoomed = false }
    }

    private func controlIcon(_ name: String) -> some View {
        Image(name).resizable().scaledToFit().frame(width: 22, height: 22)
            .foregroundStyle(.white).frame(width: 46, height: 46)
            .background(.black.opacity(0.72), in: Circle())
            .overlay { Circle().strokeBorder(.white.opacity(0.16), lineWidth: 1) }
            .contentShape(Circle())
    }
}

private struct ChatGalleryPagingBounds: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) { view.disableEdgeBounce() }

    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            disableEdgeBounce()
        }

        func disableEdgeBounce() {
            DispatchQueue.main.async { [weak self] in
                var parent = self?.superview
                while let candidate = parent {
                    if let pager = candidate as? UIScrollView {
                        pager.bounces = false
                        pager.isDirectionalLockEnabled = true
                        pager.alwaysBounceVertical = false
                        break
                    }
                    parent = candidate.superview
                }
            }
        }
    }
}

private struct ChatGalleryPage: View {
    let reference: ChatImageReference
    let selected: Bool
    let initial: UIImage?
    let load: @MainActor () async throws -> UIImage
    let loaded: (UIImage?) -> Void
    let zoomChanged: (Bool) -> Void
    let toggleControls: () -> Void
    @State private var image: UIImage?
    @State private var failure: String?
    @State private var retry = 0

    var body: some View {
        Group {
            if let display = image ?? initial {
                ChatGalleryZoom(image: display, label: reference.name, selected: selected,
                                onZoom: zoomChanged, onTap: toggleControls)
            } else if failure != nil {
                ContentUnavailableView {
                    Label("无法打开图片", image: "OpenAIImageSquare")
                } actions: {
                    Button("重新加载") { self.failure = nil; retry += 1 }
                }
            } else { ProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) { FarlinkStatusBanner(text: selected ? failure : nil) }
        .task(id: selected ? retry : -1) {
            guard selected else { return }
            loaded(image ?? initial)
            guard image == nil else { return }
            do {
                let result = try await load()
                try Task.checkCancellation()
                image = result
                loaded(result)
            } catch where !Task.isCancelled {
                failure = error.localizedDescription
            } catch {}
        }
    }
}

private struct ChatGalleryZoom: UIViewRepresentable {
    let image: UIImage
    let label: String
    let selected: Bool
    let onZoom: (Bool) -> Void
    let onTap: () -> Void

    func makeUIView(context: Context) -> ZoomScrollView { ZoomScrollView() }

    func updateUIView(_ view: ZoomScrollView, context: Context) {
        view.onTap = onTap
        view.onZoom = onZoom
        view.picture.accessibilityLabel = label
        if !selected && view.zoomScale > 1 { view.setZoomScale(1, animated: false) }
        if view.picture.image !== image {
            view.picture.image = image
            view.setNeedsLayout()
        }
    }

    final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {
        let picture = UIImageView()
        var onZoom: ((Bool) -> Void)?
        var onTap: (() -> Void)?
        private var fittedViewport: CGSize = .zero
        private var imageRatio: CGFloat = 0
        private var wasZoomed = false

        init() {
            super.init(frame: .zero)
            delegate = self
            minimumZoomScale = 1
            maximumZoomScale = 4
            contentInsetAdjustmentBehavior = .never
            bounces = false
            showsHorizontalScrollIndicator = false
            showsVerticalScrollIndicator = false
            panGestureRecognizer.isEnabled = false
            picture.contentMode = .scaleAspectFit
            picture.isAccessibilityElement = true
            picture.accessibilityTraits = .image
            addSubview(picture)
            let double = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
            double.numberOfTapsRequired = 2
            let single = UITapGestureRecognizer(target: self, action: #selector(singleTap))
            single.require(toFail: double)
            addGestureRecognizer(double)
            addGestureRecognizer(single)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let size = picture.image?.size, size.width > 0, size.height > 0,
                  bounds.width > 0, bounds.height > 0 else { return }
            let ratio = size.width / size.height
            let needsFit = fittedViewport != bounds.size || abs(imageRatio - ratio) > 0.005
            if needsFit {
                fittedViewport = bounds.size
                imageRatio = ratio
                setZoomScale(1, animated: false)
                let scale = min(bounds.width / size.width, bounds.height / size.height)
                picture.frame = CGRect(origin: .zero, size: CGSize(width: size.width * scale, height: size.height * scale))
                contentSize = picture.frame.size
            }
            centerPicture()
            if needsFit, zoomScale <= 1 {
                setContentOffset(CGPoint(x: -contentInset.left, y: -contentInset.top), animated: false)
            }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centerPicture()
            let enlarged = zoomScale > 1.01
            if enlarged != wasZoomed {
                wasZoomed = enlarged
                panGestureRecognizer.isEnabled = enlarged
                onZoom?(enlarged)
            }
        }

        private func centerPicture() {
            let horizontal = max(0, bounds.width - contentSize.width) / 2
            let vertical = max(0, bounds.height - contentSize.height) / 2
            let centering = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
            if centering != contentInset { contentInset = centering }
        }

        @objc private func singleTap() { onTap?() }

        @objc private func doubleTap(_ tap: UITapGestureRecognizer) {
            if zoomScale > 1.01 { setZoomScale(1, animated: true); return }
            let point = tap.location(in: picture)
            let width = bounds.width / 2, height = bounds.height / 2
            zoom(to: CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height), animated: true)
        }
    }
}


struct WorkspaceChat: View {
    @Environment(\.farlinkAccent) private var accent
    let device: String
    let session: WorkspaceSession
    let flow: AuthFlow
    let openSession: ((String, WorkspaceSession) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var draftText: ChatDraftText
    private var draft: String {
        get { draftText.text }
        nonmutating set { draftText.text = newValue }
    }
    @AppStorage private var pendingID: String
    @AppStorage private var outgoingData: Data
    @AppStorage private var pendingTurnID: String
    @AppStorage private var draftJPEG: Data
    @AppStorage private var attachmentMetadata: Data
    @State private var draftProgress: [String: Double] = [:]
    @State private var draftExpiry: [String: Date] = [:]
    @State private var draftUploads: [String: Task<Bool, Error>] = [:]
    @State private var stagingAvailable = true
    @AppStorage private var modelID: String
    @AppStorage private var effort: String
    @AppStorage private var speed: String
    @AppStorage private var skillID: String
    @State private var messages: [ChatSnapshot.Message]?
    @State private var timeline: [ChatTimelineRow] = []
    @State private var run: ChatRun?
    @State private var externalRunning = false
    @State private var externalTurnId: String?
    @State private var latestStatusTime: Int?
    @State private var historyCursor: String?
    @State private var historyKnown = false
    @State private var extendedHistory = false
    @State private var historyBoundaryID: String?
    @State private var paging = false
    @State private var pagingError: String?
    @State private var chatRequests: [ChatRequest] = []
    @State private var answeringRequest: String?
    @State private var files: [ChatFileReference] = []
    @State private var downloadingFile: String?
    @State private var document: ChatPreviewFile?
    @State private var fileReview: ChatFileReview?
    @State private var turnAction: ChatTurnAction?
    @State private var undoneTurns: Set<String> = []
    @AppStorage private var pendingTurnAction: Data
    @AppStorage private var pendingChatRequest: String
    @State private var presentedRequest: ChatRequest?
    @State private var requestDrafts: [String: [String: String]] = [:]
    @State private var inspectedRequest: ChatRequest?
    @State private var requestReceiptLabel: String?
    @State private var checkingRequest = false
    @State private var offerQueue = false
    @State private var canSend = false
    @State private var confirmedReadOnly = false
    @State private var submitting = false
    @State private var stoppingTurnID: String?
    private var stopping: Bool { stoppingTurnID != nil && stoppingTurnID == activeTurnId }
    @State private var error: String?
    @State private var connectionError: String?
    @State private var atBottom = true
    @State private var followingLatest = true
    @State private var initialScrollPending = true
    @State private var userScrolling = false
    @State private var imagePageCursors: [String: String] = [:]
    @State private var scrollRequest: ChatScrollRequest?
    @State private var revision = 0
    @State private var scrollDriver = ChatScrollDriver()
    @State private var showingWorkspace = false
    @State private var confirmingReset = false
    @State private var gallery: ChatGallerySelection?
    @Namespace private var galleryTransition
    @State private var restoreGalleryFocus = false
    @State private var viewportWidth: CGFloat = 0
    @FocusState private var composerFocused: Bool
    @State private var imageCache = ChatThumbnailCache()
    @State private var options: ChatComposerOptions?
    @State private var optionsLoading = false
    @State private var optionsError = false
    @State private var composerPanel: ChatComposerPanel?
    @State private var configuration = false
    @State private var resumeEffort = false
    @State private var resumeEditing = false
    @State private var camera = false
    @State private var photoPicker = false
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var checkingDelivery = false
    @State private var liveCursor = ""
    @State private var liveText: [ChatLiveText] = []
    @State private var liveRetry: ChatLiveText?
    @State private var liveOutputs: [ChatLiveText] = []
    @State private var liveAvailable = false
    @State private var queueEntries: [ChatQueuedEntry] = []
    @State private var cancellingQueueID: String?
    @State private var selectedQueueEntry: ChatQueuedEntry?
    @State private var filePicker = false
    @State private var speech = AVSpeechSynthesizer()
    @State private var dictation = ChatDictation()
    @State private var restoredCache = false
    @State private var loadingRevision: Int?
    #if CHAT_CAPTURE
    @State private var keyboardProbe: UIWindow?
    #endif

    init(device: String, session: WorkspaceSession, flow: AuthFlow, openSession: ((String, WorkspaceSession) -> Void)? = nil) {
        self.device = device
        self.session = session
        self.flow = flow
        self.openSession = openSession
        let key = "Farlink.Chat.\(device).\(session.id)"
        _draftText = State(initialValue: ChatDraftText(key: key + ".draft"))
        _pendingID = AppStorage(wrappedValue: "", key + ".request")
        _outgoingData = AppStorage(wrappedValue: Data(), key + ".outgoing")
        _pendingTurnID = AppStorage(wrappedValue: "", key + ".request-turn")
        _draftJPEG = AppStorage(wrappedValue: Data(), key + ".jpeg")
        _attachmentMetadata = AppStorage(wrappedValue: Data(), key + ".attachment-metadata")
        _modelID = AppStorage(wrappedValue: "", key + ".model")
        _effort = AppStorage(wrappedValue: "", key + ".effort")
        _speed = AppStorage(wrappedValue: "", key + ".speed")
        _skillID = AppStorage(wrappedValue: "", key + ".skill")
        _pendingTurnAction = AppStorage(wrappedValue: Data(), key + ".pending-action")
        _pendingChatRequest = AppStorage(wrappedValue: "", key + ".pending-request")
    }

    private var chatNotice: String? {
        if let downloadingFile { return "正在下载 \(downloadingFile)" }
        if let failure = error ?? pagingError ?? connectionError { return failure }
        if messages != nil && loadingRevision == nil && confirmedReadOnly && timeline.last?.kind != "quota" && run?.errorCode != "CODEX_USAGE_LIMIT" {
            return "这段会话暂时只能读取。"
        }
        return nil
    }

    private var running: Bool { run?.status == "running" }

    private var activeTurnId: String? { running ? run?.turnId : externalTurnId }

    private var paused: Bool {
        guard !running, !externalRunning, !stopping else { return false }
        return run?.status == "interrupted" || timeline.last?.turnStatus == "interrupted"
    }

    private var cacheScope: ChatDiskCache.Scope? {
        flow.session.map { .init(account: $0.account.id, device: device, chat: session.id) }
    }

    private var draftAttachments: [ChatAttachmentDraft] {
        (try? JSONDecoder().decode([ChatAttachmentDraft].self, from: attachmentMetadata)) ?? []
    }

    private var hasAttachments: Bool { !draftAttachments.isEmpty || !draftJPEG.isEmpty }

    private var hasDraft: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasAttachments }

    private var selectedModel: ChatComposerOptions.Model? {
        options?.models.first { $0.id == modelID } ?? options?.models.first(where: \.isDefault)
    }

    private var outgoingMessages: [ChatOutgoingMessage] {
        get { (try? JSONDecoder().decode([ChatOutgoingMessage].self, from: outgoingData)) ?? [] }
        nonmutating set { outgoingData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    private var unmatchedOutgoing: [ChatOutgoingMessage] {
        guard !outgoingData.isEmpty else { return [] }
        let queued = outgoingMessages
        guard !queued.isEmpty else { return [] }
        let users = ChatTurn.userRows(timeline)
        var consumed = Set(queued.compactMap(\.canonicalID))
        return queued.filter { message in
            guard message.canonicalID == nil else { return false }
            if let exact = users.first(where: { $0.clientId == message.id }) {
                consumed.insert(exact.id)
                return false
            }
            guard let turn = message.acceptedTurnID, message.dispatched == true,
                  let row = users.first(where: {
                      $0.clientId == nil && $0.turnId == turn && !consumed.contains($0.id) &&
                      message.text == $0.text
                  }) else { return true }
            consumed.insert(row.id)
            return false
        }
    }

    @ViewBuilder
    private func requestPanel(_ selected: ChatRequest) -> some View {
        if chatRequests.contains(selected) {
            ChatRequestCard(request: selected, sending: answeringRequest == selected.id,
                canRespond: canSend && answeringRequest == nil && pendingChatRequest != selected.id,
                decide: { choice in Task { await respond(to: selected, decision: choice) } },
                answer: { values in Task { await respond(to: selected, answers: values) } },
                inspect: { inspectedRequest = selected },
                refresh: { Task { await refreshRequestStatus(selected.id) } },
                answers: Binding(get: { requestDrafts[selected.id] ?? [:] },
                                 set: { requestDrafts[selected.id] = $0 }))
            .sheet(item: $inspectedRequest) { request in
                requestDetail(request)
            }
        }
    }

    @ViewBuilder
    private func requestDetail(_ selected: ChatRequest) -> some View {
        let current = chatRequests.first { $0.id == selected.id }
        let available = current == selected && selected.state == "pending" && canSend && answeringRequest == nil && pendingChatRequest != selected.id
        if selected.kind == "mcp", current == selected {
            ChatMCPForm(request: selected, canSubmit: available) { values in
                Task { await respond(to: selected, form: values) }
            }
        } else if selected.kind == "file", current == selected {
            ChatChangesSheet(changes: selected.changes ?? [], allowApproval: available &&
                selected.reviewIncomplete == false && selected.decisions.contains("accept")) {
                Task { await respond(to: selected, decision: "accept") }
            }
        } else {
            ContentUnavailableView("请求已更新或结束", systemImage: "clock",
                description: Text("关闭后可在聊天中查看最新状态。"))
                .presentationDetents([.medium])
        }
    }

    @ViewBuilder
    private var requestShortcut: some View {
        if let first = chatRequests.first {
            if chatRequests.count == 1 {
                Button { closeComposer(); presentedRequest = first } label: {
                    Label(first.sheetTitle, systemImage: first.kind == "question" ? "questionmark.bubble" : "checkmark.shield")
                }
            } else {
                Menu {
                    ForEach(chatRequests) { item in
                        Button(item.reason.isEmpty ? item.sheetTitle : item.reason) {
                            closeComposer()
                            presentedRequest = item
                        }
                    }
                } label: {
                    Label("查看请求（\(chatRequests.count)）", systemImage: "checklist")
                }
            }
        }
    }

    private var chatLayout: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { viewport in
                transcript(width: viewport.size.width)
            }
                .ignoresSafeArea(.keyboard, edges: .bottom)
            Color(uiColor: .systemBackground)
                .frame(height: 72)
                .offset(y: 58)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if composerPanel != nil {
                Color.clear.contentShape(Rectangle()).onTapGesture { showPanel(nil) }
                    .accessibilityHidden(true)
            }
            ChatComposerLayer {
                composer
                    .background(alignment: .bottom) { composerBackdrop }
                    .overlay(alignment: .top) { returnToBottomButton }
            }
            panelOverlay
        }
        .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .pad ? 820 : .infinity)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
            viewportWidth = width
        }
        .preference(key: ChatConnectionNotice.self, value: chatNotice)
        .navigationTitle(session.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(UIDevice.current.userInterfaceIdiom == .pad ? .automatic : .hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingWorkspace = true } label: {
                    Image("OpenAIFolder").resizable().scaledToFit()
                        .frame(width: 23, height: 23)
                        .foregroundStyle(.primary)
                }
                .tint(.primary)
                .disabled(WorkspaceDevice.provider(device) != "codex")
                .accessibilityLabel("打开工作区")
            }
        }
    }

    private var chatSession: some View {
        chatLayout
        .sheet(isPresented: $showingWorkspace) {
            ChatWorkspaceBrowser(list: { path, _ in
                .init(path: path, name: "Farlink", entries: [
                    .init(name: "Sources", path: "Sources", kind: "directory"),
                    .init(name: "README.md", path: "README.md", kind: "file")
                ], next: nil)
            }, read: { _ in .init(text: "这是演示工作区。") }) {
                .init(branch: "main", changes: [.init(path: "WorkspaceChat.swift", state: " M")],
                      working: "-旧输入区\n+独立输入区", staged: "", truncated: false)
            }
        }
        .task {
            let fixture = ProcessInfo.processInfo.environment["FARLINK_CHAT_CAPTURE"] ?? "compact"
            await prepareCapture(fixture == "pad-keyboard" ? "focused" : fixture)
        }
        .refreshable { await loadOlder() }

    }

    private var chatSheets: some View {
        chatSession
        .fullScreenCover(item: $gallery, onDismiss: {
            if restoreGalleryFocus {
                restoreGalleryFocus = false
                composerFocused = true
            }
        }) { selection in
            ChatImageGallery(selection: selection) { image in
                #if CHAT_CAPTURE
                if image.id == "fixture-unloaded" {
                    try await Task.sleep(for: .seconds(20))
                }
                if image.id.hasPrefix("fixture-"),
                   let fixture = UIImage(named: image.id == "fixture-photo-two" ? "FarlinkWordmark" : "FarlinkMark") {
                    return fixture
                }
                #endif
                if selection.isDraft {
                    if image.id == "legacy-draft", let decoded = UIImage(data: draftJPEG) { return decoded }
                    guard let scope = cacheScope, let item = draftAttachments.first(where: { $0.id == image.id }),
                          let original = await ChatDiskCache.shared.read(item.key, in: scope),
                          let decoded = UIImage(data: original.data) else { throw AuthFailure.unexpected }
                    return decoded
                }
                guard let decoded = UIImage(data: try await imageBytes(image.id)) else { throw AuthFailure.unexpected }
                return decoded
            }
            .farlinkGalleryDestination(selection.sourceID ?? selection.id, namespace: galleryTransition)
        }
        .sheet(item: $document) { file in
            ChatQuickLook(url: file.url)
                .ignoresSafeArea()
                .onDisappear { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
        }
        .sheet(item: $fileReview) { review in
            ChatChangesSheet(changes: review.changes)
        }
        .sheet(item: $presentedRequest) { selected in
            requestPanel(selected)
        }
        .onChange(of: chatRequests) { previous, current in
            requestDrafts = requestDrafts.filter { entry in
                current.contains { $0.id == entry.key && $0.state == "pending" && previous.contains($0) }
            }
            if let selected = presentedRequest, !current.contains(selected) {
                inspectedRequest = nil
                presentedRequest = nil
            }
            if presentedRequest == nil, let next = current.first(where: {
                $0.state == "pending" && !previous.contains($0) && $0.id != pendingChatRequest
            }) {
                closeComposer()
                presentedRequest = next
            }
        }
        .sheet(item: $turnAction) { action in
            ChatTurnActionSheet(action: action, recovery: !pendingTurnAction.isEmpty,
                prepare: { try await prepareTurnAction(action) },
                perform: { try await performTurnAction(action, revision: $0, check: $1) })
        }
        .sheet(isPresented: $configuration, onDismiss: {
            restoreComposerFocus()
            if resumeEffort { resumeEffort = false; showPanel(.effort) }
        }) {
            ChatModelConfiguration(options: options, model: $modelID, effort: $effort, speed: $speed, showSpeed: WorkspaceDevice.provider(device) == "codex")
        }
        .fullScreenCover(isPresented: $camera, onDismiss: restoreComposerFocus) {
            ChatAttachmentCamera { image in
                if let image { Task { await stageImage(image) } }
                camera = false
            }.ignoresSafeArea()
        }
    }

    var body: some View {
        chatSheets
        .photosPicker(isPresented: $photoPicker, selection: $selectedPhotos, maxSelectionCount: 4, matching: .any(of: [.images, .videos]))
        .onChange(of: photoPicker) { _, open in
            if !open && selectedPhotos.isEmpty { restoreComposerFocus() }
        }
        .task(id: selectedPhotos) {
            guard !selectedPhotos.isEmpty else { return }
            defer { selectedPhotos = []; restoreComposerFocus() }
            for item in selectedPhotos {
                guard !Task.isCancelled, draftAttachments.count < 4 else { break }
                do {
                    if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                        if let video = try await item.loadTransferable(type: ChatPickedVideo.self) {
                            defer { try? FileManager.default.removeItem(at: video.url.deletingLastPathComponent()) }
                            await stageFile(video.url)
                        }
                    } else if let bytes = try await item.loadTransferable(type: Data.self) {
                        await stageImageData(bytes)
                    }
                } catch let failure as CocoaError where failure.code == .fileReadTooLarge {
                    self.error = "单个视频最大 20 MB。"
                } catch where !Task.isCancelled { self.error = "无法读取所选照片或视频。" }
                catch {}
            }
        }
        .fileImporter(isPresented: $filePicker, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            Task {
                defer { restoreComposerFocus() }
                switch result {
                case .success(let urls):
                    for url in urls.prefix(4) { await stageFile(url) }
                case .failure: error = "无法读取所选文件。"
                }
            }
        }
        .confirmationDialog("电脑正在执行任务，尚未同步当前轮次。", isPresented: $offerQueue, titleVisibility: .visible) {
            Button("完成后发送") { Task { await submit(queued: true) } }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("结束发送核对", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("保留草稿") { restoreOutgoingDraft(); error = nil }
            Button("取消", role: .cancel) {}
        } message: {
            Text("请先查看会话记录，确认这条消息是否已送达。")
        }
        .alert("移出队列？", isPresented: Binding(get: { selectedQueueEntry != nil }, set: {
            if !$0 { selectedQueueEntry = nil }
        }), presenting: selectedQueueEntry) { entry in
            Button("移出", role: .destructive) { Task { await cancelQueued(entry) } }
            Button("取消", role: .cancel) {}
        } message: { _ in Text("电脑将取消这条尚未发送的排队消息。") }
        .onDisappear { draftText.save(); speech.stopSpeaking(at: .immediate); dictation.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { draftText.save(); dictation.stop() }
        }
    }

    @ViewBuilder
    private var historyHeader: some View {
        if paging || historyCursor != nil || pagingError != nil || (extendedHistory && historyKnown) {
            VStack(spacing: 4) {
                if paging {
                    ProgressView().controlSize(.small).accessibilityLabel("正在读取更早消息")
                } else if pagingError != nil {
                    Button("重试读取") { Task { await loadOlder() } }.buttonStyle(.plain)
                } else if historyCursor != nil {
                    Button("加载更早消息") { Task { await loadOlder() } }.buttonStyle(.plain)
                } else {
                    Text("已到最早消息")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 28)
        }
    }

    private func prepareCapture(_ name: String) async {
        let picture = ChatImageReference(id: name == "image-unavailable" ? "fixture-missing" : "fixture-image", name: "验收示例")
        if name != "image-unavailable", let image = UIImage(named: "FarlinkMark") { imageCache[device + ":" + session.id + ":" + picture.id] = image }
        let secondImage = ChatImageReference(id: "fixture-photo-two", name: "Farlink 标识")
        if name == "message-images", let wordmark = UIImage(named: "FarlinkWordmark") {
            imageCache[device + ":" + session.id + ":" + secondImage.id] = wordmark
        }
        let active = ["active", "active-draft", "live", "scroll-replay"].contains(name)
        func row(_ id: String, kind: String, text: String? = nil, title: String? = nil,
                 phase: String? = nil, images: [ChatImageReference] = [], turnID: String = "fixture-turn", event: String? = nil) -> ChatTimelineRow {
            ChatTimelineRow(id: id, kind: kind, text: text, title: title, status: nil,
                command: kind == "activity" ? "swift --version" : nil,
                output: kind == "activity" ? "Swift 6" : nil, files: id == "change" ? ["WorkspaceChat.swift"] : nil, detail: nil, images: images,
                turnId: turnID, turnStatus: active && (name != "scroll-replay" || turnID == "replay-stream-turn") ? "inProgress" : "completed",
                turnDurationMs: 4200, phase: phase,
                turnStartedAt: Int(Date().timeIntervalSince1970 * 1000) - 4200,
                activityType: event ?? (kind == "activity" ? ((id == "cmd" || id == "replay-tool") ? "commandExecution" : id == "change" ? "fileChange" : "imageView") : nil),
                durationMs: nil, exitCode: nil, readNames: nil,
                changes: id == "change" ? [.init(path: "Sources/WorkspaceChat.swift", kind: "update", movePath: nil,
                    diff: "@@ -1,2 +1,2 @@\n-旧的聊天标题\n+更新后的聊天标题\n 其余正文",
                    truncated: false, added: 1, removed: 1)] : nil)
        }
        messages = []
        canSend = name != "offline" && name != "quota-chat"
        draft = name == "plugins" ? "@" : name == "active-draft" ? "补充一个要求" : ""
        pendingID = ["delivery", "delivery-retry"].contains(name) ? "fixture-pending" : ""
        outgoingMessages = []
        if name == "long-draft" {
            draft = String(repeating: "长草稿保留在输入框中，操作按钮沿底部排列。", count: 5)
        }
        if name == "paused" {
            run = .init(requestId: "fixture-pause", turnId: "fixture-turn", status: "interrupted", preview: "")
        }
        if name == "queue" {
            queueEntries = [.init(id: "queue-one", state: "queued", text: "当前任务结束后，请继续检查附件。", attachmentCount: 1),
                            .init(id: "queue-two", state: "uncertain", text: "最后整理检查结果。", attachmentCount: 0)]
        }
        if name == "live" {
            liveAvailable = true
            liveText = [.init(id: "fixture-live", turnId: "fixture-turn", text: "继续读取本轮记录，正在更新这条回复。")]
        }
        if name == "activity-expanded" {
            liveOutputs = [.init(id: "cmd", turnId: "fixture-turn", text: "Swift 6\nTarget: arm64-apple-ios26.0\n命令输出持续更新。")]
        }
        attachmentMetadata = Data()
        draftProgress = [:]
        if ["multi-attachments", "draft-preview", "draft-uploading", "draft-upload-preview"].contains(name) {
            let preview = UIImage(named: "FarlinkMark")?.jpegData(compressionQuality: 0.75)
            attachmentMetadata = (try? JSONEncoder().encode([
                ChatAttachmentDraft(id: "fixture-draft-photo", name: "照片.jpg", thumbnail: preview),
                ChatAttachmentDraft(id: "draft-pdf", name: "报告.pdf", thumbnail: nil),
                ChatAttachmentDraft(id: "draft-table", name: "数据.csv", thumbnail: nil),
            ])) ?? Data()
            if name.hasPrefix("draft-upload") { draftProgress["fixture-draft-photo"] = 0.62 }
        }
        options = .init(models: [.init(id: "fixture", name: name == "configuration" ? "GPT-6.1 Terra" : "GPT-6.2 Astra", isDefault: true, defaultEffort: "medium",
            efforts: ["minimal", "low", "medium", "high", "xhigh"], speeds: [.init(id: "fast", name: "快速")])],
            skills: ["创建图像", "绘图", "Figma", "Template Creator"].enumerated().map { index, title in
                .init(id: "skill-\(index)", name: title, detail: "")
            })
        let table = """
        | 名字 | 字符组合 | 示例域名 | 备注 |
        | --- | --- | --- | --- |
        | SilkPath | k-h | `silkpath.invalid` | 示例一 |
        | RoamLine | m-l | `roamline.invalid` | 这是一段用于核对表格换行的长说明，滑动查看其余列时，整段文字仍然可读。 |
        | LinkLane | k-b | `linklane.invalid` | 示例三 |

        **已完成演示列表**。可以横向滚动查看其他列。
        """
        let prompt = name == "long" ? String(repeating: "这是用于对照长消息折叠的文本。", count: 14) : "帮我比较这三个名称。"
        if name != "empty" {
            let pictures = ["gallery", "message-images"].contains(name) ? [picture, secondImage]
                : ["image", "image-unavailable"].contains(name) ? [picture] : []
            timeline = [row("user", kind: "user", text: prompt, images: pictures),
                        row("note", kind: "assistant", text: "我先核对候选项。", phase: "commentary"),
                        row("cmd", kind: "activity", title: "执行命令"),
                        row("view", kind: "activity", title: "查看图片", images: [picture]),
                        row("change", kind: "activity", title: "文件变更")]
            if !active {
                timeline.append(row("reply", kind: "assistant", text: table, phase: "final_answer",
                                    images: name == "image" ? [picture] : []))
            } else { externalRunning = true; externalTurnId = "fixture-turn" }
            if name == "bubble-card" {
                timeline.append(row("next", kind: "user",
                    text: "请检查演示模型列表和选择器。",
                    turnID: "fixture-next"))
            }
        }
        if name == "activity-collapsed" || name == "activity-expanded" {
            timeline = [row("divider-user", kind: "user", text: "请核对分隔线。"),
                        row("cmd", kind: "activity"), row("compact", kind: "activity", event: "contextCompaction"),
                        row("retry", kind: "activity", title: "重新连接 1/5", event: "reconnecting"),
                        row("divider-comment", kind: "assistant", text: "先检查整个思考区的上下间距。", phase: "commentary"),
                        row("divider-reply", kind: "assistant", text: "展开或收起时，分隔线与相邻文字保持相同间距。", phase: "final_answer")]
        }
        if name == "git-view" {
            showingWorkspace = true
        }
        if name == "scroll-replay" || name == "scroll-reopen" {
            let fixture = (1...90).flatMap { index in
                let turn = "replay-turn-\(index)"
                return [row("replay-user-\(index)", kind: "user", text: "历史消息 \(index) · 阅读锚点", turnID: turn),
                        row("replay-output-\(index)", kind: "assistant",
                            text: "历史第 \(index) 轮。这里有多行正文，用来验证工具输出和流式消息更新时的阅读位置。",
                            phase: "final_answer", turnID: turn)]
            }
            timeline = fixture
            let temporary = URL.temporaryDirectory
            if name == "scroll-reopen" {
                // Same chat ID on every navigation entry. Confirm the bottom is in range before the next pop.
                for _ in 0..<40 {
                    try? await Task.sleep(for: .milliseconds(50))
                    if Task.isCancelled { return }
                    if let scroll = scrollDriver.scrollView, scroll.bounds.height > 0, scroll.contentSize.height > 500,
                       abs(scroll.contentOffset.y - ChatScrollTrace.bottom(scroll)) < 8 {
                        try? Data("visible".utf8).write(to: temporary.appendingPathComponent("farlink-reopen-entry"), options: .atomic)
                        return
                    }
                }
                return
            }
            for _ in 0..<120 {
                try? await Task.sleep(for: .milliseconds(50))
                if Task.isCancelled { return }
                if let scroll = scrollDriver.scrollView, scroll.bounds.height > 0, scroll.contentSize.height > 500,
                   abs(scroll.contentOffset.y - ChatScrollTrace.bottom(scroll)) < 8 { break }
            }
            guard let scroll = scrollDriver.scrollView else { preconditionFailure("Missing transcript scroll view") }
            let trace = ChatScrollTrace(scroll: scroll)
            try? Data("ready".utf8).write(to: temporary.appendingPathComponent("farlink-replay-ready"), options: .atomic)
            for _ in 0..<240 {
                if FileManager.default.fileExists(atPath: temporary.appendingPathComponent("farlink-replay-start").path) { break }
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
            }
            let recording = ProcessInfo.processInfo.environment["FARLINK_EXTERNAL_REPLAY_RECORDING"] == "1"
                ? nil : temporary.appendingPathComponent("scroll-replay.mp4")
            try! trace.begin("following", recordingTo: recording)
            var text = "正在生成回复。"
            let activeTurn = "replay-stream-turn"
            for step in 0..<150 {
                if Task.isCancelled { trace.stop(); return }
                if step == 42 {
                    trace.phase = "seek-history"
                    followingLatest = false
                    requestScroll(to: "replay-turn-60", anchor: .top)
                }
                if step == 48 { trace.phase = "reading"; trace.readingY = scroll.contentOffset.y }
                if step == 70 {
                    trace.phase = "connection-lost"
                    connectionError = "Farlink 服务暂时不可用，请稍后重试。"
                    canSend = false
                }
                if step == 83 {
                    trace.phase = "resync"
                    connectionError = nil
                    canSend = true
                    precondition(mergingLatest([], historyAvailable: true) == timeline, "Empty sync dropped cached messages")
                }
                if step == 105 {
                    trace.phase = "return-to-bottom"
                    jumpToBottom()
                }
                if step == 121 { trace.phase = "following-again" }
                text += step % 3 == 0 ? "新一段流式输出。 " : "继续更新。 "
                let updated = row("replay-tool", kind: "activity", title: "正在运行第 \(step) 次状态更新",
                                  turnID: activeTurn)
                let stream = row("replay-stream", kind: "assistant", text: text, phase: "commentary",
                                 turnID: activeTurn)
                if step == 0 { timeline.append(contentsOf: [updated, stream]) }
                else {
                    timeline[fixture.count] = updated
                    timeline[fixture.count + 1] = stream
                }
                if step == 90 {
                    let disjoint = [row("sync-tool", kind: "activity", title: "已同步工具状态", turnID: "replay-turn-89")]
                    let merged = mergingLatest(disjoint, historyAvailable: true)
                    precondition(merged.count == timeline.count + 1, "Disjoint sync dropped existing messages")
                    let groups = ChatTurn.group(merged)
                    precondition(Set(groups.map(\.id)).count == groups.count, "Interleaved turn ID is duplicated")
                    timeline = merged
                }
                try? await Task.sleep(for: .milliseconds(52))
            }
            trace.phase = "collapse-preparation"
            let followups = ChatTurn.group([
                row("first", kind: "user", text: "第一条", turnID: "multi"),
                row("second", kind: "user", text: "第二条", turnID: "multi")
            ])
            precondition(followups.first?.openingPrompt?.id == "first")
            var partial = row("activity-before", kind: "activity", title: "工具", turnID: "multi")
            partial.turnLead = [row("first", kind: "user", text: "第一条", turnID: "multi")]
            precondition(ChatTurn.group([partial]).first?.openingPrompt?.id == "first")
            let cached = row("legacy", kind: "activity", title: "工具", turnID: "multi")
            precondition(ChatTurn.group([cached, partial]).first?.openingPrompt?.id == "first")
            precondition(ChatTurn.displayPrompt("\\# 标题\\\n1\\. 任务\\\n\\- 继续") == "# 标题\n1. 任务\n- 继续")
            precondition(ChatTurn.displayPrompt("甲\\\n\\\n乙") == "甲\n\n乙")
            precondition(ChatTurn.displayPrompt("C:\\work\\\n乙") == "C:\\work\\\n乙")
            let collapseText = String(repeating: "折叠验收：这是一段用于验证长消息收起位置的文本。\n", count: 60)
            timeline.append(row("replay-collapse", kind: "user", text: collapseText, turnID: "replay-collapse-turn"))
            requestScroll(to: "replay-collapse-turn", anchor: .bottom)
            try? await Task.sleep(for: .milliseconds(550))
            let collapsed = scroll.contentSize.height
            var collapseFailures = 0
            for _ in 0..<3 {
                trace.phase = "expand-message"
                NotificationCenter.default.post(name: Notification.Name("farlink.capture.toggle-long"), object: true)
                try? await Task.sleep(for: .milliseconds(450))
                let expanded = scroll.contentSize.height
                if expanded <= collapsed + 500 { collapseFailures += 1 }
                followingLatest = false
                trace.phase = "collapse-message"
                NotificationCenter.default.post(name: Notification.Name("farlink.capture.toggle-long"), object: false)
                try? await Task.sleep(for: .milliseconds(450))
                if abs(scroll.contentSize.height - collapsed) >= 20 { collapseFailures += 1 }
                jumpToBottom()
            }
            trace.phase = "following-again"
            try? await Task.sleep(for: .milliseconds(650))
            await trace.finish(at: temporary, bottomButton: !atBottom, collapseFailures: collapseFailures)
            return
        }
        if name.hasPrefix("reading-") || name == "rotation-repeat" {
            timeline = (1...18).flatMap { n in
                let turnID = "reading-turn-\(n)"
                return [row("reading-user-\(n)", kind: "user", text: "第 \(n) 条历史消息", turnID: turnID),
                        row("reading-reply-\(n)", kind: "assistant",
                            text: "这段历史包含多行正文，用于检查有新输出时阅读位置是否保持。", phase: "final_answer", turnID: turnID)]
            }
            await Task.yield()
            if name == "rotation-repeat" { try? await Task.sleep(for: .milliseconds(500)) }
            requestScroll(to: "reading-turn-4", anchor: .top)
            followingLatest = false
            if name == "rotation-repeat" {
                guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
                    preconditionFailure("No window scene for rotation")
                }
                let orientations: [(UIInterfaceOrientationMask, UIInterfaceOrientation)] = [
                    (.landscapeRight, .landscapeRight), (.portrait, .portrait), (.landscapeLeft, .landscapeLeft),
                    (.portrait, .portrait), (.landscapeRight, .landscapeRight),
                ]
                for (mask, orientation) in orientations {
                    scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
                    for _ in 0..<30 {
                        try? await Task.sleep(for: .milliseconds(100))
                        if scene.interfaceOrientation == orientation && (viewportWidth > 550) == orientation.isLandscape { break }
                    }
                    try? await Task.sleep(for: .milliseconds(400))
                    precondition(scene.interfaceOrientation == orientation && (viewportWidth > 550) == orientation.isLandscape,
                                 "Transcript did not adopt the requested orientation")
                    guard let scroll = scrollDriver.scrollView else { preconditionFailure("Transcript scroll view missing after rotation") }
                    let viewport = scroll.bounds
                    precondition(!viewport.isEmpty && scroll.contentSize.height > viewport.height,
                                 "Transcript content missing after rotation")
                    precondition(abs(scroll.contentOffset.x + scroll.adjustedContentInset.left) < 1,
                                 "Transcript shifted horizontally after rotation")
                }
                print("Farlink rotation replay passed")
                try? Data("passed".utf8).write(to: URL.temporaryDirectory.appendingPathComponent("farlink-rotation-replay"))
                return
            }
            if name == "reading-keyboard" || name == "reading-dismissed" {
                composerFocused = true
                draft = "输入中的草稿"
                try? await Task.sleep(for: .milliseconds(220))
                draft += String(repeating: "，模拟接着输入更长的消息", count: 6)
            }
            try? await Task.sleep(for: .milliseconds(600))
            timeline.append(row("new-command", kind: "activity", title: "后台命令已完成", turnID: "new-turn"))
            timeline.append(row("new-reply", kind: "assistant", text: "最新输出", phase: "final_answer", turnID: "new-turn"))
            if name == "reading-dismissed" { closeComposer() }
            if name == "reading-bottom" {
                jumpToBottom()
                try? await Task.sleep(for: .milliseconds(650))
                guard let scroll = scrollDriver.scrollView else { preconditionFailure("Transcript scroll view missing") }
                precondition(scroll.contentOffset.y + scroll.bounds.height + scroll.adjustedContentInset.bottom >= scroll.contentSize.height - 3,
                             "One tap did not reach the last transcript item")
            }
            if name == "reading-reconnect" {
                guard let scroll = scrollDriver.scrollView else { preconditionFailure("Transcript scroll view missing") }
                let before = scroll.contentOffset
                connectionError = "Farlink 服务暂时不可用，请稍后重试。"
                canSend = false
                try? await Task.sleep(for: .milliseconds(400))
                precondition(abs(scroll.contentOffset.x + scroll.adjustedContentInset.left) < 1,
                             "Transcript left inset changed during a connection failure")
                precondition(abs(scroll.contentOffset.y - before.y) < 2,
                             "Reading position changed during a connection failure")
            }
            return
        }
        if name == "offline" { error = "电脑离线，已显示本机记录。" }
        if name == "history-top" || name == "history-loaded" {
            historyKnown = true
            historyCursor = name == "history-top" ? "fixture-older" : nil
            extendedHistory = name == "history-loaded"
            if extendedHistory {
                timeline.insert(contentsOf: [row("old-user", kind: "user", text: "这是更早的提问。", turnID: "fixture-old"),
                    row("old-reply", kind: "assistant", text: "这是从前一页补回的历史消息。", phase: "final_answer", turnID: "fixture-old")], at: 0)
            }
        }
        if name == "claude-write" {
            chatRequests = [.init(id: "fixture-write", kind: "command", turnId: "fixture-turn",
                reason: "Claude · Write", command: #"{"file_path":"E:\\Demo\\Review\\example.txt","content":"6"}"#,
                decisions: ["decline", "accept", "allowDirectoryForSession"], questions: [], state: "pending")]
        }
        if name == "approval" || name == "question" {
            let question = name == "question"
            chatRequests = [.init(id: "fixture-request", kind: question ? "question" : "command", turnId: "fixture-turn",
                reason: question ? "" : "确认本次执行的命令", command: question ? "" : "swift --version",
                decisions: question ? [] : ["decline", "accept"], questions: question ? [
                    .init(id: "format", title: "希望用哪种格式生成报告？", options: ["Markdown", "PDF"])
                ] : [], state: "pending")]
        }
        if ["delivery", "delivery-confirmed", "delivery-retry"].contains(name) {
            let image = UIImage(named: "FarlinkMark")?.pngData()
            outgoingMessages = [.init(id: "fixture-pending", text: "请核对我刚附上的图片。",
                attachments: [.init(id: "fixture-outgoing-photo", name: "预览.png", thumbnail: image)],
                jpegPreview: nil, previousUserID: "user", waiting: name != "delivery-confirmed", retryable: name == "delivery-retry")]
        }
        if name == "question-answer",
           let answer = try? JSONEncoder().encode([["questionItemId": "fixture-answer",
            "question": "你希望使用哪一种报告格式？请考虑你是否需要保留可编辑文字，以便后续继续调整标题和目录。",
            "answer": "使用 Markdown"]]) {
            timeline.append(row("question-answer", kind: "user", text: "<send_user_message_question_reply>\n" +
                String(decoding: answer, as: UTF8.self) + "\n</send_user_message_question_reply>", turnID: "fixture-answer-turn"))
        }
        if name == "approval-diff" || name == "mcp-form" {
            let file = name == "approval-diff"
            chatRequests = [.init(id: "fixture-sheet", kind: file ? "file" : "mcp", turnId: "fixture-turn",
                reason: file ? "更新项目说明" : "为报告选择输出格式和详细程度。", command: "",
                decisions: ["decline", "accept"], questions: [], state: "pending",
                changes: file ? timeline.first(where: { $0.changes != nil })?.changes : nil,
                reviewIncomplete: file ? false : nil, serverName: file ? nil : "报告工具",
                fields: file ? nil : [
                    .init(id: "format", type: "string", title: "格式", description: nil, required: true,
                          minLength: nil, maxLength: nil, minimum: nil, maximum: nil,
                          choices: [.init(value: "markdown", title: "Markdown"), .init(value: "pdf", title: "PDF")],
                          initial: .text("markdown")),
                    .init(id: "detail", type: "boolean", title: "包含细节", description: "在报告中附上核对过程。",
                          required: false, minLength: nil, maxLength: nil, minimum: nil, maximum: nil,
                          choices: nil, initial: .flag(true)),
                ])]
        }
        try? await Task.sleep(for: .milliseconds(550))
        if name == "quota-chat" {
            timeline = [row("quota-user", kind: "user", text: "请继续处理。"), row("quota", kind: "quota")]
        }
        switch name {
        case "landscape":
            if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
            }
        case "focused", "effort", "attachments", "menu-overlap", "plugins", "closed", "keyboard-probe", "active-draft":
            composerFocused = true
            try? await Task.sleep(for: .milliseconds(650))
            if name == "effort" { composerPanel = .effort }
            if name == "attachments" || name == "menu-overlap" {
                if name == "menu-overlap" { atBottom = false }
                showPanel(.attachments)
            }
            if name == "plugins" { composerPanel = .plugins }
            if name == "closed" {
                showPanel(.attachments)
                try? await Task.sleep(for: .milliseconds(140))
                showPanel(nil)
            }
            if name == "keyboard-probe",
               let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                let window = UIWindow(windowScene: scene)
                window.windowLevel = .alert + 1
                let controller = UIViewController()
                controller.view.backgroundColor = .clear
                let stripe = UIView()
                stripe.backgroundColor = .magenta
                stripe.frame = CGRect(x: 24, y: 496, width: 210, height: 178)
                controller.view.addSubview(stripe)
                window.rootViewController = controller
                window.isUserInteractionEnabled = false
                window.isHidden = false
                keyboardProbe = window
            }
        case "configuration": modelID = "fixture"; configuration = true
        case "file-review":
            if let changes = timeline.first(where: { $0.changes != nil })?.changes {
                fileReview = .init(id: "fixture-turn", changes: changes)
            }
        case "undo-confirm":
            turnAction = .init(id: "fixture-action", turnID: "fixture-turn", kind: .undo)
        case "approval-diff", "mcp-form":
            presentedRequest = chatRequests.first
            inspectedRequest = chatRequests.first
        case "draft-preview", "draft-upload-preview":
            openDraftGallery("fixture-draft-photo", thumbnail: UIImage(named: "FarlinkMark"))
        case "gallery":
            setGallery(.init(id: secondImage.id, images: [picture, secondImage],
                             thumbnail: UIImage(named: "FarlinkWordmark"), sourceID: "user:" + secondImage.id))
        case "gallery-unloaded":
            let unloaded = ChatImageReference(id: "fixture-unloaded", name: "加载中的演示图片")
            setGallery(.init(id: unloaded.id, images: [picture, unloaded]))
        case "long", "active", "activity-expanded", "activity-collapsed", "history-top", "history-loaded", "message-images": requestScroll(to: "chat-transcript-top", anchor: .top)
        case "approval", "question", "question-answer", "delivery", "delivery-retry", "delivery-confirmed", "bubble-card": requestScroll(to: "chat-transcript-bottom", anchor: .bottom)
        default: break
        }
    }

    private func transcript(width: CGFloat) -> some View {
        let horizontalInset: CGFloat = width > 550 ? 28 : 16
        // Decode staged previews once for the entire transcript, not per expanded row.
        let staged = outgoingData.isEmpty ? [] : outgoingMessages
        return ScrollViewReader { reader in
        ScrollView(.vertical) {
            // LazyVStack estimates the offscreen height using visible rows. A
            // long bubble changing height can move the entire scroll range.
            VStack(alignment: .leading, spacing: 22) {
                if messages != nil || !staged.isEmpty {
                    let messages = self.messages ?? []
                    Color.clear.frame(height: 0).accessibilityHidden(true).id("chat-transcript-top")
                    historyHeader
                    if messages.isEmpty && timeline.isEmpty && staged.isEmpty && !running {
                        ContentUnavailableView { Label("暂无消息", image: "OpenAIChat") }
                    }
                    ForEach(ChatTurn.group(timeline)) { turn in
                        VStack(alignment: .leading, spacing: 22) {
                            turnContent(turn, staged: staged, active: turn.showsLiveTimer(lastRow: timeline.last,
                                running: running || externalRunning, activeID: activeTurnId))
                        }
                        .background {
                            if #unavailable(iOS 18) {
                                ChatLegacyTurnAnchor(id: turn.id, driver: scrollDriver)
                                    .allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                        .id(turn.id)
                    }
                    if !timeline.contains(where: { $0.kind != "activity" }) {
                        ForEach(Array(messages.enumerated()), id: \.offset) { _, message in
                            if message.isUser { userBubble(message.text) }
                            else { replyText(message.text) }
                        }
                    }
                    ForEach(unmatchedOutgoing) { message in
                        VStack(alignment: .trailing, spacing: 8) {
                            outgoingAttachments(message)
                            if !message.text.isEmpty {
                                userBubble(message.text, waiting: message.waiting)
                            }
                        }
                        .overlay(alignment: .topLeading) {
                            if message.text.isEmpty && message.waiting { deliveryIndicator.offset(x: -38) }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .id(message.id)
                    }
                    ForEach(liveText.filter { entry in
                        !timeline.contains { $0.id == entry.id && $0.turnId == entry.turnId }
                    }) { entry in
                        replyText(entry.text, streaming: true)
                    }
                    if !liveAvailable, liveText.isEmpty, let preview = run?.preview, !preview.isEmpty, messages.last?.text != preview {
                        replyText(preview, streaming: true)
                    }
                    if liveAvailable, let retry = liveRetry, activeTurnId == nil || retry.turnId == activeTurnId {
                        chatActivityLabel(retry.text, icon: "LucideWifi")
                    }
                    ForEach(queueEntries) { entry in queueEntry(entry) }
                    if let requestReceiptLabel, !pendingChatRequest.isEmpty,
                       !chatRequests.contains(where: { $0.id == pendingChatRequest }) {
                        HStack {
                            Text(requestReceiptLabel)
                            Spacer()
                            Button("核对") { Task { await refreshRequestStatus(pendingChatRequest) } }
                                .disabled(checkingRequest)
                        }.font(.footnote).foregroundStyle(.secondary)
                    }
                    if (running || externalRunning) && timeline.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(externalRunning ? "电脑端任务正在执行" : "正在回复").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if let pending = try? JSONDecoder().decode(ChatTurnAction.self, from: pendingTurnAction) {
                        Button("核对上次操作") { turnAction = pending }
                            .font(.footnote)
                    }
                    if let run, run.errorCode == "CODEX_USAGE_LIMIT",
                       !timeline.contains(where: { $0.kind == "quota" && $0.turnId == run.turnId }) { quotaNotice }
                } else if error != nil {
                    ContentUnavailableView {
                        Label("无法读取会话", image: "OpenAIInfoCircle")
                    } actions: {
                        Button("重试") { Task { await load(restoreCatalog: true) } }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 22)
                }
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .accessibilityHidden(true)
                    .id("chat-transcript-bottom")
            }
            .scrollTargetLayout()
            .frame(width: max(1, min(width, 760) - 2 * horizontalInset), alignment: .leading)
            .padding(.horizontal, horizontalInset)
            .frame(width: max(1, width), alignment: .center)
            .padding(.top, 14)
            .clipped()
            .background {
                transcriptScrollProbe().allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .modifier(ChatScrollCallbacks(driver: scrollDriver, atBottom: $atBottom,
                                      userScrolling: $userScrolling, followingLatest: $followingLatest))
        .onChange(of: messages != nil || !timeline.isEmpty, initial: true) { _, loaded in
            guard loaded, initialScrollPending else { return }
            initialScrollPending = false
            if followingLatest { requestScroll(to: "chat-transcript-bottom", anchor: .bottom) }
        }
        .onChange(of: scrollRequest) { _, request in
            guard let request else { return }
            withAnimation(request.animated ? .easeInOut(duration: 0.34) : nil) {
                reader.scrollTo(request.target, anchor: request.anchor)
            }
        }
        .scrollDismissesKeyboard(.never)
        }
    }

    private func transcriptScrollProbe() -> some View {
        let following = $followingLatest
        let scrolling = $userScrolling
        let bottom = $atBottom
        return ChatScrollProbe(driver: scrollDriver,
            followsLatest: { following.wrappedValue && !scrolling.wrappedValue },
            updateAtBottom: { value in
                if bottom.wrappedValue != value { bottom.wrappedValue = value }
            }, updateLegacyGesture: { active, atEnd in
                if #available(iOS 18, *) { return }
                scrolling.wrappedValue = active
                bottom.wrappedValue = atEnd
                following.wrappedValue = !active && atEnd
            })
    }

    @ViewBuilder
    private var returnToBottomButton: some View {
        if !atBottom && composerPanel == nil {
            Button { jumpToBottom() } label: {
                Image("OpenAIArrowDown").resizable().scaledToFit().frame(width: 30, height: 30)
                    .frame(width: 45, height: 45)
                    .background(Color(uiColor: .systemBackground).opacity(0.76), in: Circle())
                    .farlinkGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .accessibilityLabel("返回底部")
            .offset(y: -47)
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 7) {
            requestShortcut.font(.subheadline.weight(.medium)).tint(accent)
            if !pendingID.isEmpty && !submitting && error != nil {
                Button("结束核对，保留草稿") { confirmingReset = true }
                    .font(.footnote)
                    .buttonStyle(.borderless)
            }
            let expanded = composerExpanded
            let layout = expanded ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) :
                AnyLayout(HStackLayout(alignment: .bottom, spacing: 0))
            VStack(alignment: .leading, spacing: 0) {
                if expanded { attachmentStrip }
                layout {
                if !expanded { addButton }
                TextField("发送消息", text: Binding(get: { draft }, set: { draft = $0 }),
                          prompt: Text("发送消息").foregroundStyle(Color(uiColor: .secondaryLabel)), axis: .vertical)
                    .font(.system(size: 20))
                    .lineLimit(1...5)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, expanded ? 9 : 3)
                    .padding(.top, expanded ? 10 : 0)
                    .frame(maxWidth: .infinity, minHeight: expanded ? 49 : 44,
                           alignment: expanded ? .topLeading : .leading)
                    .focused($composerFocused)
                    .disabled(submitting || !pendingID.isEmpty)
                    .accessibilityLabel("输入消息")
                HStack(spacing: 6) {
                    if expanded {
                        addButton
                        Button { showPanel(.effort) } label: {
                            let level = effort.isEmpty ? selectedModel?.defaultEffort : effort
                            HStack(spacing: 4) {
                                Text(WorkspaceDevice.provider(device) == "claude" ? "Claude Code" : (selectedModel?.composerName ?? (optionsError ? "模型加载失败" : "正在读取模型")))
                                    .fontWeight(.medium)
                                if selectedModel != nil, let level { Text(ChatComposerOptions.effortLabel(level)).foregroundStyle(.secondary) }
                            }
                            .font(.system(size: 19))
                            .lineLimit(1)
                            .padding(.horizontal, 4)
                            .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .disabled(WorkspaceDevice.provider(device) == "claude" || !pendingID.isEmpty || !canSend)
                        Spacer(minLength: 0)
                    }
                    if expanded || !hasDraft || activeTurnId != nil { microphoneButton }
                    composerAction
                }
                }
                .simultaneousGesture(DragGesture(minimumDistance: 16).onEnded { value in
                    guard composerFocused, value.translation.height > 42,
                          value.translation.height > abs(value.translation.width) * 1.5 else { return }
                    closeComposer()
                })
            }
            .padding(.horizontal, 2)
            .padding(.vertical, expanded ? 4 : 3)
            .farlinkComposerSurface(in: composerShape)
            .animation(reduceMotion ? nil : expanded ? .easeOut(duration: 0.25) : .easeInOut(duration: 0.18), value: expanded)
            .opacity(composerPanel == .effort ? 0 : 1)
        }
        .padding(.horizontal, composerExpanded ? 12 : 20)
        .padding(.top, 8)
            .padding(.bottom, composerFocused || composerPanel != nil ? 12 : 4)
    }

    private var composerExpanded: Bool {
        if composerFocused || composerPanel == .effort || composerPanel == .plugins ||
            draft.contains("\n") || hasAttachments || !skillID.isEmpty { return true }
        guard !draft.isEmpty else { return false }
        let width = (draft as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 20)]).width
        return width > max(64, (viewportWidth > 0 ? viewportWidth : 390) - 148)
    }

    private var composerBackdrop: some View {
        Rectangle()
            .fill(.regularMaterial)
            .overlay {
                LinearGradient(stops: [.init(color: Color(uiColor: .systemBackground).opacity(reduceTransparency ? 1 : 0), location: 0),
                                       .init(color: Color(uiColor: .systemBackground), location: 0.84)],
                               startPoint: .top, endPoint: .bottom)
            }
            .mask(alignment: .bottom) {
                LinearGradient(stops: [.init(color: .clear, location: 0),
                                       .init(color: .white.opacity(0.74), location: 0.55),
                                       .init(color: .white, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .padding(.top, -28)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var composerShape: RoundedRectangle { RoundedRectangle(cornerRadius: 24, style: .circular) }

    @ViewBuilder
    private var panelOverlay: some View {
        if let composerPanel {
            let anchor: CGFloat = composerPanel == .effort ? 10 : composerPanel == .attachments ? 63 : 72
            composerPopover(composerPanel)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, composerExpanded ? 12 : 20)
                .padding(.bottom, anchor)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .transition(.opacity)
        }
    }

    private var addButton: some View {
        Button {
            guard pendingID.isEmpty, !submitting else { return }
            showPanel(.attachments)
        } label: {
            Image("OpenAIPlusComposer").resizable().scaledToFit()
                .frame(width: 32, height: 32).frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .accessibilityLabel("添加")
        }
            .buttonStyle(.plain)
            .disabled(!canSend || WorkspaceDevice.provider(device) == "claude")
            .allowsHitTesting(pendingID.isEmpty && !submitting)
    }

    private var microphoneButton: some View {
        Button {
            guard pendingID.isEmpty, !submitting else { return }
            if dictation.listening { dictation.stop(); return }
            let original = draft
            Task {
                await dictation.start { transcript in
                    draft = original.isEmpty ? transcript : original + " " + transcript
                } onError: { message in error = message }
            }
        } label: {
            chatIcon(dictation.listening ? "OpenAIStop" : "FarlinkMicrophone", label: dictation.listening ? "停止听写" : "听写",
                     size: dictation.listening ? 26 : 36)
        }
        .buttonStyle(.plain)
        .disabled(confirmedReadOnly)
        .allowsHitTesting(pendingID.isEmpty && !submitting)
    }

    @ViewBuilder
    private var attachmentStrip: some View {
        if !draftAttachments.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(draftAttachments) { item in
                        Group {
                            if let bytes = item.thumbnail, let image = UIImage(data: bytes) {
                                ChatThumbnailButton(name: "预览 " + item.name, id: item.id, namespace: galleryTransition, open: {
                                    openDraftGallery(item.id, thumbnail: image)
                                }) {
                                    Image(uiImage: image).resizable().scaledToFill()
                                        .frame(width: 108, height: 108)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                            } else {
                                Button { Task { await previewDraftFile(item) } } label: {
                                    VStack(spacing: 4) {
                                        Image("OpenAIFile").resizable().scaledToFit().frame(width: 20, height: 20)
                                        Text(item.name).font(.caption2).lineLimit(2)
                                    }
                                    .frame(width: 84, height: 108)
                                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .overlay { draftUploadRing(item.id) }
                        .overlay(alignment: .topTrailing) {
                            Button { Task { await removeAttachment(item) } } label: {
                                Image("OpenAIX").resizable().scaledToFit().frame(width: 12, height: 12)
                                    .foregroundStyle(.white).frame(width: 22, height: 22)
                                    .background(.black, in: Circle()).padding(6)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("移除 " + item.name)
                            .disabled(!pendingID.isEmpty || submitting)
                        }
                    }
                }
                .padding(.leading, 8)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .clipped()
        }
        if let thumb = UIImage(data: draftJPEG) {
            HStack(spacing: 6) {
                ChatThumbnailButton(name: "预览待发送照片", id: "legacy-draft", namespace: galleryTransition, open: {
                    openDraftGallery("legacy-draft", thumbnail: thumb)
                }) {
                    Image(uiImage: thumb).resizable().scaledToFill().frame(width: 108, height: 108)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                Button { draftJPEG = Data() } label: { chatIcon("OpenAIX", label: "移除照片") }
            }
            .buttonStyle(.plain)
            .disabled(!pendingID.isEmpty)
        }
        if let skill = options?.skills.first(where: { $0.id == skillID }) {
            HStack {
                Label(skill.name, image: "OpenAIPlugin").font(.footnote).lineLimit(1)
                Button { skillID = "" } label: { chatIcon("OpenAIX", label: "移除插件") }
            }
            .buttonStyle(.plain)
            .disabled(!pendingID.isEmpty)
        }
    }

    @ViewBuilder
    private func draftUploadRing(_ id: String) -> some View {
        if let progress = draftProgress[id] {
            ZStack {
                Circle().fill(.black.opacity(0.48))
                Circle().stroke(.white.opacity(0.35), lineWidth: 2.5).padding(5)
                Circle().trim(from: 0, to: max(0.03, min(1, progress)))
                    .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(5)
            }
            .frame(width: 32, height: 32)
            .allowsHitTesting(false)
            .accessibilityLabel("上传进度")
            .accessibilityValue("\(Int(progress * 100))%")
        }
    }

    private func closeComposer() {
        showPanel(nil)
        composerFocused = false
    }

    private func showPanel(_ panel: ChatComposerPanel?) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            composerPanel = composerPanel == panel ? nil : panel
        }
    }

    private var quotaNotice: some View {
        HStack(spacing: 6) {
            Rectangle().fill(Color(uiColor: .separator)).frame(height: 1).frame(minWidth: 14, maxWidth: .infinity)
            Image("OpenAIInfoCircle").resizable().scaledToFit().frame(width: 15, height: 15)
            Text("你已达到 Codex 所登录的 OpenAI 账户使用额度上限。请稍后再试。")
                .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
            Rectangle().fill(Color(uiColor: .separator)).frame(height: 1).frame(minWidth: 14, maxWidth: .infinity)
        }
        .font(.footnote).foregroundStyle(.secondary)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func composerPopover(_ panel: ChatComposerPanel) -> some View {
        Group {
            switch panel {
            case .attachments:
                let layout = viewportWidth > 550 ? AnyLayout(HStackLayout(spacing: 8)) :
                    AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                layout {
                    attachmentAction("相机", icon: "OpenAICamera") {
                        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                            error = "此设备的相机暂不可用。"; showPanel(nil); return
                        }
                        openPicker { camera = true }
                    }
                    attachmentAction("照片和视频", icon: "OpenAIImageSquare") { openPicker { photoPicker = true } }
                    attachmentAction("文件", icon: "OpenAIPaperclipAttach") { openPicker { filePicker = true } }
                    if WorkspaceDevice.provider(device) == "codex" { attachmentAction("插件", icon: "OpenAIPlugin") { showPanel(.plugins) } }
                    if WorkspaceDevice.provider(device) == "codex", (running || externalRunning), hasDraft, pendingID.isEmpty {
                        attachmentAction("完成后发送", icon: "OpenAIArrowUp") {
                            showPanel(nil)
                            Task { await submit(queued: true) }
                        }
                    }
                }
                .frame(width: viewportWidth > 550 ? min(570, viewportWidth - 48) : 254)
            case .effort:
                VStack(spacing: 13) {
                    Button {
                        resumeEffort = true
                        openPicker { configuration = true }
                    } label: {
                        ZStack(alignment: .leading) {
                            Image("OpenAIBolt").resizable().scaledToFit().frame(width: 24, height: 24).foregroundStyle(.secondary)
                            HStack(spacing: 7) {
                                Text(selectedModel?.name ?? "模型配置").font(.system(size: 24, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                                if let level = selectedModel?.defaultEffort {
                                    Text(ChatComposerOptions.effortLabel(effort.isEmpty ? level : effort)).foregroundStyle(.secondary)
                                }
                                Image("OpenAIChevronRight").resizable().scaledToFit().frame(width: 15, height: 15)
                            }.frame(maxWidth: .infinity)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedModel == nil)
                    if let selectedModel, selectedModel.efforts.count > 1 {
                        ChatEffortControl(model: selectedModel, effort: $effort)
                    } else if optionsLoading {
                        ProgressView()
                    } else if optionsError {
                        Button("重新加载模型") { Task { await loadOptions() } }
                    }
                }
                .padding(.horizontal, 7)
                .frame(maxWidth: .infinity)
            case .plugins:
                ChatPluginPicker(skills: options?.skills ?? [], loading: optionsLoading, failed: optionsError) { skill in
                    skillID = skill.id
                    showPanel(nil)
                    composerFocused = true
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(12)
        .background {
            if panel == .effort {
                ZStack {
                    Rectangle().fill(.regularMaterial)
                    Rectangle().fill(Color(uiColor: .systemBackground).opacity(0.76))
                }
                    .padding(.horizontal, -48)
                    .padding(.vertical, -60)
                    .mask {
                        RoundedRectangle(cornerRadius: 54)
                            .padding(-16)
                            .blur(radius: 39)
                    }
                    .allowsHitTesting(false)
            } else {
                RoundedRectangle(cornerRadius: panel == .attachments ? 36 : 24, style: .circular)
                    .fill(Color(uiColor: .systemBackground).opacity(0.83))
                    .farlinkGlass(in: RoundedRectangle(cornerRadius: panel == .attachments ? 36 : 24, style: .circular))
            }
        }
        .padding(.leading, 2)
        .accessibilityAction(.escape) { showPanel(nil) }
    }

    private func attachmentAction(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(icon).resizable().scaledToFit().frame(width: 25, height: 25)
                    .frame(width: 48, height: 48)
                    .background(.primary.opacity(0.055), in: Circle())
                Text(title).font(.system(size: viewportWidth > 550 ? 15 : 22))
                    .fixedSize()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, viewportWidth > 550 ? 2 : 8)
            .frame(minHeight: viewportWidth > 550 ? 44 : 67)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func openPicker(_ action: () -> Void) {
        resumeEditing = composerFocused || composerPanel == .plugins
        composerFocused = false
        showPanel(nil)
        action()
    }

    private func restoreComposerFocus() {
        if resumeEditing { composerFocused = true }
        resumeEditing = false
    }

    @ViewBuilder
    private var composerAction: some View {
        if activeTurnId != nil && !hasDraft {
            Button { Task { await interrupt() } } label: {
                RoundedRectangle(cornerRadius: 2)
                    .fill(.white)
                    .frame(width: 11, height: 11)
                    .frame(width: 38, height: 38)
                    .background(accent, in: Circle())
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(stopping)
            .accessibilityLabel("停止执行")
        } else if paused && !hasDraft {
            Button { Task { await submit(resuming: true) } } label: {
                Image("OpenAIPlay").resizable().scaledToFit()
                    .frame(width: 30, height: 30)
                    .frame(width: 38, height: 38)
                    .foregroundStyle(.white)
                    .background(accent, in: Circle())
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(!canSend || submitting || !pendingID.isEmpty)
            .accessibilityLabel("继续任务")
        } else if hasDraft {
            Button { Task { await submit() } } label: {
                Image("OpenAIArrowUp")
                    .resizable().scaledToFit().frame(width: 25, height: 25)
                    .frame(width: 38, height: 38)
                    .foregroundStyle(.white)
                    .background(accent, in: Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(submitting || !pendingID.isEmpty || confirmedReadOnly)
            .opacity(submitting || !pendingID.isEmpty || confirmedReadOnly ? 0.45 : 1)
            .accessibilityLabel("发送消息")
            .contextMenu {
                if WorkspaceDevice.provider(device) == "codex", (running || externalRunning), hasDraft, pendingID.isEmpty {
                    Button("完成后发送", systemImage: "clock") { Task { await submit(queued: true) } }
                }
            }
        }
    }

    private var deliveryIndicator: some View {
        let retry = !submitting && outgoingMessages.contains { $0.id == pendingID && $0.retryable == true }
        return Button {
            Task {
                if retry { await retryDelivery() } else { await checkDelivery() }
            }
        } label: {
            Group {
                if retry {
                    Image("OpenAIArrowRotateCw").renderingMode(.template).resizable()
                        .scaledToFit().frame(width: 21, height: 21).foregroundStyle(.red)
                } else { WorkspaceRunningIndicator() }
            }
            .frame(width: 40, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(submitting || checkingDelivery)
        .accessibilityLabel(retry ? "重试发送" : "核对发送")
    }

    private func userBubble(_ text: String, images: [ChatImageReference] = [], attachments: [ChatFileReference] = [],
                            batchID: String? = nil, waiting: Bool = false) -> some View {
        let visibleText = ChatTurn.displayPrompt(text).replacingOccurrences(of: "[ \\t\\r\\n]+$", with: "", options: .regularExpression)
        return VStack(alignment: .trailing, spacing: 8) {
            if !images.isEmpty {
                FarlinkMessageAttachmentStrip {
                    imageButtons(images, batchID: batchID ?? "message", thumbnailSide: 102)
                }
            }
            if !visibleText.isEmpty || !attachments.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(attachments) { file in
                        Button { Task { await openFile(file) } } label: {
                            Label(file.name, image: "OpenAIFile").lineLimit(1).font(.footnote)
                        }
                        .buttonStyle(.plain)
                    }
                    if let replies = ChatQuestionReply.decode(visibleText) {
                        ForEach(replies) { reply in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(reply.question)
                                    .font(.subheadline)
                                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                                    .lineLimit(2)
                                ChatUserText(text: reply.answer)
                            }
                        }
                    } else if !visibleText.isEmpty {
                        ChatUserText(text: visibleText)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.94) : accent)
                .background(accent.opacity(colorScheme == .dark ? 0.42 : 0.14),
                            in: RoundedRectangle(cornerRadius: 22, style: .circular))
                .overlay(alignment: .topLeading) {
                    if waiting { deliveryIndicator.offset(x: -38, y: 2) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 32)
    }

    @ViewBuilder
    private func replyText(_ text: String, streaming: Bool = false) -> some View {
        if streaming {
            ChatStreamingMarkdown(text: text, files: files) { file in Task { await openFile(file) } }
        } else {
            ChatMarkdown(text: text, files: files) { file in Task { await openFile(file) } }
        }
    }

    @ViewBuilder
    private func turnContent(_ turn: ChatTurn, staged: [ChatOutgoingMessage], active: Bool) -> some View {
        let first = turn.openingPrompt
        let assistant = turn.rows.last { $0.kind == "assistant" }
        let final = !active && assistant?.phase != "commentary" ? assistant : nil
        let steps = turn.rows.filter { $0.id != first?.id && $0.id != final?.id && $0.activityType != "fileChange" && $0.kind != "quota" }
        let changedFiles = Array(Set(turn.rows.filter { $0.activityType == "fileChange" && $0.status != "failed" }
            .flatMap { $0.files ?? [] })).sorted()
        let changes = combinedChanges(turn.rows)
        if let first { timelineEntry(first, staged: staged) }
        let hasDisclosure = !steps.isEmpty || active || turn.rows.last?.turnDurationMs != nil
        VStack(alignment: .leading, spacing: 0) {
            if hasDisclosure {
                let duration = turn.rows.last?.turnDurationMs
                let started = active ? turn.rows.last?.turnStartedAt : nil
                let title = active ? "已处理" : "用时 " + (duration.map(chatElapsed) ?? "未记录")
                ChatDisclosure(title: title, icon: nil, initiallyExpanded: active || captureExpanded, liveStart: started) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(ChatTurn.batches(steps)) { batch in
                            if let event = batch.rows.first, ChatTurn.standalone(event) {
                                if event.activityType == "contextCompaction" {
                                    let busy = active && ["running", "inProgress"].contains(event.status ?? "")
                                    chatActivityLabel(busy ? "正在压缩上下文" : event.status == "failed" ? "上下文压缩失败" : "上下文已自动压缩", icon: "OpenAISelectText")
                                } else {
                                    chatActivityLabel(event.title ?? "重新连接", icon: "LucideWifi")
                                }
                            } else if batch.rows.first?.kind == "activity" {
                                let heading = batch.activityHeading
                                ChatDisclosure(title: heading.title, icon: heading.icon, initiallyExpanded: captureExpanded) {
                                    VStack(alignment: .leading, spacing: 5) {
                                        ForEach(batch.rows) { activityEntry($0) }
                                    }
                                }
                            } else if let row = batch.rows.first {
                                timelineEntry(row, staged: staged)
                            }
                        }
                    }
                }
                .task(id: active) {
                    guard !active else { return }
                    let texts = steps.compactMap { $0.kind == "assistant" ? $0.text : nil }
                    if !texts.isEmpty { await ChatMarkdown.prepareDisclosure(texts) }
                }
            }
            if let final {
                VStack(alignment: .leading, spacing: 16) {
                    timelineEntry(final, staged: staged)
                    if let text = final.text, !text.isEmpty {
                        HStack(spacing: 0) {
                            Button { UIPasteboard.general.string = text } label: {
                                chatIcon("OpenAICopy", label: "复制")
                            }
                            Menu {
                                Button {
                                    if speech.isSpeaking { speech.stopSpeaking(at: .immediate) }
                                    else {
                                        let utterance = AVSpeechUtterance(string: text)
                                        utterance.prefersAssistiveTechnologySettings = true
                                        speech.speak(utterance)
                                    }
                                } label: { Label("朗读或停止朗读", image: "OpenAISpeak") }
                                ShareLink(item: text) { Label("共享", image: "OpenAIShare") }
                                if openSession != nil, turn.rows.last?.turnStatus == "completed" {
                                    Button { queueTurnAction(.fork, turnID: turn.id) } label: {
                                        Label("分支到新聊天", systemImage: "arrow.triangle.branch")
                                    }
                                }
                            } label: { chatIcon("OpenAIDotsHorizontal", label: "更多消息操作") }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                }
            }
            if turn.rows.contains(where: { $0.kind == "quota" }) { quotaNotice }
        }
        if !active, turn.rows.last?.turnStatus == "completed", !changes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "pencil").font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(changes.count == 1 ? "已编辑 " + changes[0].path : "已编辑 \(changes.count) 个文件")
                        .font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 8)
                    ChatChangeCounts(added: changes.reduce(0) { $0 + $1.added }, removed: changes.reduce(0) { $0 + $1.removed })
                }
                HStack(spacing: 12) {
                    if turn.id == timeline.last?.turnId, canSend, !running, !externalRunning {
                        Button { queueTurnAction(.undo, turnID: turn.id) } label: {
                            Label(undoneTurns.contains(turn.id) ? "已撤销" : "撤销", systemImage: "arrow.uturn.backward")
                                .font(.system(size: 15))
                                .frame(minHeight: 36)
                        }
                        .disabled(undoneTurns.contains(turn.id))
                    }
                    Button { fileReview = .init(id: turn.id, changes: changes) } label: {
                        HStack(spacing: 8) {
                            Text("查看变更")
                            Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .medium))
                        }
                        .font(.system(size: 15))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 36)
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.10)) }
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 22))
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.primary.opacity(0.10)) }
        } else if !active, turn.rows.last?.turnStatus == "completed", !changedFiles.isEmpty {
            ChatDisclosure(title: "文件变更 · \(changedFiles.count) 个文件", icon: "OpenAIFile", initiallyExpanded: false) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(changedFiles, id: \.self) { chatActivityLabel($0, icon: "OpenAIFile") }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.primary.opacity(0.10)) }
        }
    }

    private func combinedChanges(_ rows: [ChatTimelineRow]) -> [ChatFileChange] {
        var changes: [String: ChatFileChange] = [:]
        for change in rows.flatMap({ $0.changes ?? [] }) {
            guard var previous = changes[change.id] else { changes[change.id] = change; continue }
            previous.added += change.added
            previous.removed += change.removed
            let patches = [previous.diff, change.diff].filter { !$0.isEmpty }.joined(separator: "\n")
            previous.diff = String(patches.prefix(16_384))
            previous.truncated = previous.truncated || change.truncated || patches.count > 16_384
            changes[change.id] = previous
        }
        return changes.values.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    private func queueTurnAction(_ kind: ChatTurnAction.Kind, turnID: String) {
        if let pending = try? JSONDecoder().decode(ChatTurnAction.self, from: pendingTurnAction) {
            turnAction = pending
        } else {
            turnAction = .init(id: UUID().uuidString.lowercased(), turnID: turnID, kind: kind)
        }
    }

    private var captureExpanded: Bool {
        #if CHAT_CAPTURE
        ProcessInfo.processInfo.environment["FARLINK_CHAT_CAPTURE"] == "activity-expanded"
        #else
        false
        #endif
    }

    @ViewBuilder
    private func activityEntry(_ row: ChatTimelineRow) -> some View {
        if let reads = row.readNames, !reads.isEmpty {
            chatActivityLabel("已读取 " + reads.joined(separator: "、"), icon: "OpenAIFile")
        } else if row.activityType == "commandExecution", let command = row.command, !command.isEmpty {
            let elapsed = row.durationMs.flatMap { $0 >= 1000 ? chatElapsed($0) : nil }
            let running = ["running", "inProgress"].contains(row.status ?? "")
            let prefix = running ? "正在运行" : elapsed.map { "已在 \($0) 内运行" } ?? "已运行"
            let suffix = row.exitCode.flatMap { $0 == 0 ? nil : "（退出码 \($0)）" } ?? ""
            ChatDisclosure(title: "\(prefix) \(command.split(separator: "\n").first ?? "")\(suffix)",
                           icon: ChatTurn.activityIcon(row), initiallyExpanded: captureExpanded) { activityDetails(row) }
        } else if !row.images.isEmpty {
            chatActivityLabel(row.title ?? "查看图片", icon: ChatTurn.activityIcon(row))
            imageButtons(row.images, batchID: row.id)
        } else if let detail = row.detail, !detail.isEmpty {
            ChatDisclosure(title: row.title ?? "执行记录", icon: ChatTurn.activityIcon(row), initiallyExpanded: false) {
                activityDetails(row)
            }
        } else {
            chatActivityLabel(row.title ?? "执行记录", icon: ChatTurn.activityIcon(row))
        }
    }

    private func chatIcon(_ name: String, label: String, size: CGFloat = 20) -> some View {
        Image(name).resizable().scaledToFit().frame(width: size, height: size)
            .frame(width: size == 20 ? 30 : 44, height: size == 20 ? 32 : 44)
            .accessibilityLabel(label)
    }

    @ViewBuilder
    private func outgoingAttachments(_ message: ChatOutgoingMessage) -> some View {
        if !message.attachments.isEmpty || message.jpegPreview != nil {
            FarlinkMessageAttachmentStrip {
                if let bytes = message.jpegPreview, let image = UIImage(data: bytes) {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 102, height: 102)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }
                ForEach(message.attachments) { item in
                    Group {
                        if let bytes = item.thumbnail, let image = UIImage(data: bytes) {
                            Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: 102, height: 102)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                        } else {
                            Label(item.name, image: "OpenAIFile").font(.footnote).lineLimit(1)
                        }
                    }
                    .overlay { draftUploadRing(item.id) }
                }
            }
        }
    }

    @ViewBuilder
    private func timelineEntry(_ row: ChatTimelineRow, staged: [ChatOutgoingMessage]) -> some View {
        if row.kind == "user" {
            let outgoing = staged.first { $0.canonicalID == row.id }
            let showStaged = outgoing.map {
                row.images.count < $0.imageCount || (row.attachments?.count ?? 0) < $0.fileCount
            } ?? false
            VStack(alignment: .trailing, spacing: 8) {
                if let outgoing, showStaged { outgoingAttachments(outgoing) }
                userBubble(row.text ?? "", images: showStaged ? [] : row.images,
                           attachments: showStaged ? [] : row.attachments ?? [], batchID: row.id,
                           waiting: outgoing?.waiting == true)
            }
            .overlay(alignment: .topLeading) {
                if showStaged, (row.text ?? "").isEmpty, outgoing?.waiting == true { deliveryIndicator.offset(x: -38) }
            }
        } else {
            let base = row.text ?? ""
            let live = liveText.first { $0.id == row.id && $0.turnId == row.turnId }?.text
            let text = row.turnStatus == "inProgress" && live?.hasPrefix(base) == true ? live ?? base : base
            if !text.isEmpty { replyText(text, streaming: row.turnStatus == "inProgress") }
            imageButtons(row.images, batchID: row.id)
        }
    }

    private func activityDetails(_ row: ChatTimelineRow) -> some View {
        let savedOutput = row.output ?? ""
        let streamed = liveOutputs.first { $0.id == row.id && $0.turnId == row.turnId }?.text
        let output = streamed.flatMap { text in
            savedOutput.isEmpty || (text.count > savedOutput.count && text.contains(savedOutput)) ? text : nil
        } ?? savedOutput
        return VStack(alignment: .leading, spacing: 8) {
            Text(row.title ?? "执行记录").font(.footnote.weight(.semibold))
            if let command = row.command, !command.isEmpty {
                Text(command).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
            }
            if !output.isEmpty {
                Text(output).font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(Array((row.files ?? []).enumerated()), id: \.offset) { _, file in
                Label(file, image: "OpenAIFile").font(.footnote)
            }
            if let detail = row.detail, !detail.isEmpty { Text(detail).font(.footnote) }
            imageButtons(row.images, batchID: row.id)
            if row.images.isEmpty && (row.command ?? "").isEmpty && output.isEmpty &&
                (row.detail ?? "").isEmpty && (row.files ?? []).isEmpty {
                Text(row.title == "查看图片" || row.title == "生成图片" ? "此记录没有可预览的本地图片。" : "没有更多详情。")
                    .font(.footnote)
            }
        }
        .padding(.vertical, 5)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func imageButtons(_ images: [ChatImageReference], batchID: String, thumbnailSide: CGFloat? = nil) -> some View {
        ForEach(images) { image in
            let sourceID = batchID + ":" + image.id
            ChatInlineImage(reference: image, sourceID: sourceID, thumbnailSide: thumbnailSide, namespace: galleryTransition, open: { thumbnail in
                openGallery(at: image, including: images, sourceID: sourceID, thumbnail: thumbnail)
            }) {
                let key = device + ":" + session.id + ":" + image.id
                if let cached = imageCache[key] { return cached }
                #if CHAT_CAPTURE
                if image.id == "fixture-missing" { throw AuthFailure.rejected(code: "CHAT_IMAGE_UNAVAILABLE") }
                #endif
                let bytes = try await imageBytes(image.id)
                try Task.checkCancellation()
                guard let thumbnail = ChatThumbnailCache.thumbnail(bytes) else { throw AuthFailure.unexpected }
                imageCache[key] = thumbnail
                return thumbnail
            }
        }
    }

    private func openDraftGallery(_ id: String, thumbnail: UIImage? = nil) {
        var images = draftAttachments.compactMap { item in
            item.thumbnail == nil ? nil : ChatImageReference(id: item.id, name: item.name)
        }
        if !draftJPEG.isEmpty { images.append(.init(id: "legacy-draft", name: "照片")) }
        guard images.contains(where: { $0.id == id }) else { return }
        restoreGalleryFocus = composerFocused
        setGallery(.init(id: id, images: images, isDraft: true, thumbnail: thumbnail))
    }

    private func openGallery(at image: ChatImageReference, including images: [ChatImageReference], sourceID: String, thumbnail: UIImage?) {
        var seen = Set<String>()
        let batch = images.filter { seen.insert($0.id).inserted }
        setGallery(.init(id: image.id, images: batch, thumbnail: thumbnail, sourceID: sourceID))
    }

    private func setGallery(_ selection: ChatGallerySelection?) {
        gallery = selection
    }

    private func jumpToBottom() {
        followingLatest = true
        userScrolling = false
        if !scrollDriver.moveToBottom(animated: !reduceMotion) {
            requestScroll(to: "chat-transcript-bottom", anchor: .bottom, animated: true)
        }
    }

    private func requestScroll(to target: String, anchor: UnitPoint, animated: Bool = false) {
        scrollRequest = .init(target: target, anchor: anchor, animated: animated && !reduceMotion)
    }

    private func mergingLatest(_ latest: [ChatTimelineRow], historyAvailable: Bool) -> [ChatTimelineRow] {
        if latest.isEmpty { return timeline }
        let newIDs = Set(latest.map(\.id))
        if let overlap = timeline.firstIndex(where: { newIDs.contains($0.id) }) {
            return Array(timeline[..<overlap]) + latest
        }
        return historyAvailable && !timeline.isEmpty ? timeline + latest : latest
    }

    private func queueEntry(_ entry: ChatQueuedEntry) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            userBubble(entry.text.isEmpty ? "\(entry.attachmentCount) 个附件" : entry.text)
            HStack(spacing: 9) {
                if !entry.text.isEmpty, entry.attachmentCount > 0 { Text("\(entry.attachmentCount) 个附件") }
                switch entry.state {
                case "queued": Text("排队中")
                case "not_sent": Text("未发送")
                case "uncertain": Text("送达待确认")
                default: Text("正在提交")
                }
                if entry.state == "queued" || entry.state == "not_sent" {
                    Button("移出队列") { selectedQueueEntry = entry }.disabled(cancellingQueueID != nil)
                } else if entry.state == "uncertain" {
                    Button("核对") { Task { await checkQueued(entry) } }
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var runError: String? {
        guard !running, !externalRunning else { return nil }
        if run?.errorCode == "CODEX_USAGE_LIMIT" { return nil }
        if run?.errorCode == "ANTIGRAVITY_REGION_UNAVAILABLE" {
            return "Google 暂不支持当前地区使用 Antigravity。"
        }
        if run?.status == "failed", device.hasSuffix("~antigravity") {
            return "Antigravity 执行失败，请检查电脑端的登录和运行状态。"
        }
        if run?.errorCode == "CODEX_LOGIN_REQUIRED" {
            return "电脑上的 Codex 登录已失效。请在电脑上重新登录后再试。"
        }
        return switch run?.status {
        case "uncertain": "暂时无法确认消息是否送达。请先核对会话记录。"
        case "failed": "这次执行失败。请检查电脑上的 Codex 登录与运行状态。"
        case "interrupted":
            if let latestTurn = timeline.last?.turnId, let runTurn = run?.turnId, latestTurn != runTurn {
                nil
            } else {
                "已停止执行。"
            }
        default: nil
        }
    }

    private func restoreOutgoingDraft() {
        if let message = outgoingMessages.first(where: { $0.id == pendingID }) {
            draft = message.text
            attachmentMetadata = (try? JSONEncoder().encode(message.attachments)) ?? Data()
            draftJPEG = message.legacyJPEG ?? Data()
            skillID = message.skill ?? ""
            outgoingMessages.removeAll { $0.id == message.id }
        }
        pendingID = ""
        pendingTurnID = ""
    }
    private func restoreChatCache() async {}
    private func migrateLegacyPhoto() async {}
    private func watchLive() async {}
    private func load(restoreCatalog: Bool) async { await prepareCapture("compact") }
    private func loadOptions() async {}
    private func loadOlder(recover: Bool = true) async {
        historyCursor = nil
    }
    private func refreshRequestStatus(_ id: String) async { pendingChatRequest = "" }
    private func retryDelivery() async { await checkDelivery() }
    private func checkDelivery(reportFailure: Bool = true) async {
        if let index = outgoingMessages.firstIndex(where: { $0.id == pendingID }) {
            outgoingMessages[index].waiting = false
        }
        pendingID = ""
        pendingTurnID = ""
    }
    private func stageImageData(_ bytes: Data) async {
        if let image = UIImage(data: bytes) { await stageImage(image) }
    }
    private func stageImage(_ image: UIImage) async {
        guard let data = image.jpegData(compressionQuality: 0.75) else { return }
        let item = ChatAttachmentDraft(id: UUID().uuidString, name: "演示图片.jpg", thumbnail: data)
        attachmentMetadata = (try? JSONEncoder().encode(draftAttachments + [item])) ?? Data()
        if let cacheScope { await ChatDiskCache.shared.write(data, key: item.key, in: cacheScope) }
    }
    private func stageFile(_ url: URL) async {
        let item = ChatAttachmentDraft(id: UUID().uuidString, name: url.lastPathComponent, thumbnail: nil)
        attachmentMetadata = (try? JSONEncoder().encode(draftAttachments + [item])) ?? Data()
    }
    private func removeAttachment(_ item: ChatAttachmentDraft) async {
        attachmentMetadata = (try? JSONEncoder().encode(draftAttachments.filter { $0.id != item.id })) ?? Data()
    }
    private func openFile(_ file: ChatFileReference) async { error = "这是演示文件。" }
    private func imageBytes(_ image: String) async throws -> Data {
        guard image != "fixture-missing", let data = UIImage(named: "FarlinkMark")?.pngData() else {
            throw AuthFailure.rejected(code: "CHAT_IMAGE_UNAVAILABLE")
        }
        return data
    }
    private func prepareTurnAction(_ action: ChatTurnAction) async throws -> ChatActionResponse {
        .init(state: nil, revision: "fixture", session: nil, errorCode: nil)
    }
    private func performTurnAction(_ action: ChatTurnAction, revision: String?, check: Bool) async throws -> ChatActionResponse {
        if action.kind == .undo { undoneTurns.insert(action.turnID) }
        return .init(state: "completed", revision: revision, session: nil, errorCode: nil)
    }
    private func cancelQueued(_ entry: ChatQueuedEntry) async { queueEntries.removeAll { $0.id == entry.id } }
    private func checkQueued(_ entry: ChatQueuedEntry) async { await cancelQueued(entry) }
    private func respond(to item: ChatRequest, decision: String? = nil, answers: [String: String]? = nil,
                         form: [String: ChatMCPValue]? = nil) async {
        chatRequests.removeAll { $0.id == item.id }
        inspectedRequest = nil
    }
    private func submit(queued: Bool = false, resuming: Bool = false) async {
        guard hasDraft || (resuming && paused) else { return }
        if resuming { run = nil; externalRunning = true }
        pendingID = UUID().uuidString
        outgoingMessages.append(.init(id: pendingID, text: resuming ? "继续" : draft,
            attachments: draftAttachments, jpegPreview: nil, previousUserID: nil, waiting: true))
        draft = ""
        draftJPEG = Data()
        attachmentMetadata = Data()
        closeComposer()
        jumpToBottom()
        try? await Task.sleep(for: .seconds(1))
        await checkDelivery()
    }
    private func interrupt() async {
        run = .init(requestId: "fixture-pause", turnId: activeTurnId, status: "interrupted", preview: "")
        externalRunning = false
        externalTurnId = nil
    }

    private func previewDraftFile(_ item: ChatAttachmentDraft) async {}

}
