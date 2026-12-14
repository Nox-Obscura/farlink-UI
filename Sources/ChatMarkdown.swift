import SwiftUI
import UIKit

struct ChatMarkdown: View {
    @Environment(\.farlinkAccent) private var accent
    let text: String
    let files: [ChatFileReference]
    var streaming = false
    let openFile: (ChatFileReference) -> Void

    private enum Block: Sendable {
        case prose(String)
        case title(String, Int)
        case code(String, String)
        case table([[String]])
    }

    private final class Parsed: NSObject {
        let blocks: [Block]
        init(_ blocks: [Block]) { self.blocks = blocks }
    }

    private final class Inline: NSObject {
        let value: AttributedString
        init(_ value: AttributedString) { self.value = value }
    }

    private static let parsed = NSCache<NSString, Parsed>()
    private static let inline = NSCache<NSString, Inline>()

    // Prepare immutable Markdown values off the UI thread before opening a long disclosure.
    @MainActor static func prepareDisclosure(_ texts: [String]) async {
        for text in texts {
            if Task.isCancelled { return }
            guard !text.isEmpty, text.utf8.count <= 200_000,
                  parsed.object(forKey: text as NSString) == nil else { continue }
            let work = Task.detached(priority: .utility) { () -> ([Block], [String: AttributedString]) in
                let parts = parse(text)
                var spans: [String: AttributedString] = [:]
                for part in parts {
                    if Task.isCancelled { break }
                    switch part {
                    case .prose(let body), .title(let body, _):
                        spans[body] = try? AttributedString(markdown: body,
                            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
                    default: break
                    }
                }
                return (parts, spans)
            }
            let (parts, spans) = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
            if Task.isCancelled { return }
            parsed.totalCostLimit = 2_000_000
            inline.totalCostLimit = 2_000_000
            parsed.setObject(Parsed(parts), forKey: text as NSString, cost: text.utf8.count)
            for (key, value) in spans {
                inline.setObject(Inline(value), forKey: key as NSString, cost: max(1, key.utf8.count))
            }
        }
    }

    private var blocks: [Block] {
        let key = text as NSString
        if let saved = Self.parsed.object(forKey: key) { return saved.blocks }
        let blocks = Self.parse(text)
        Self.parsed.totalCostLimit = 2_000_000
        Self.parsed.setObject(Parsed(blocks), forKey: key, cost: max(1, text.utf8.count))
        return blocks
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let parts = blocks
            ForEach(Array(parts.enumerated()), id: \.offset) { index, block in
                let live = streaming && index == parts.count - 1
                switch block {
                case .prose(let body): styled(body, live: live).font(.system(size: 20)).lineSpacing(6).textSelection(.enabled)
                case .title(let title, let level):
                    styled(title, live: live).font(level == 1 ? .title2 : .headline).fontWeight(.semibold)
                        .accessibilityAddTraits(.isHeader)
                case .code(let language, let code): codeBlock(code, language: language, live: live)
                case .table(let rows): table(rows)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(accent)
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == "farlink-chat-file", let file = files.first(where: { $0.id == url.host }) {
                openFile(file)
                return .handled
            }
            if ["https", "http"].contains(url.scheme?.lowercased() ?? "") { return .systemAction }
            return .discarded
        })
    }

    @ViewBuilder private func render(_ value: AttributedString, live: Bool) -> some View {
        if live { ChatStreamText(value: value) }
        else { Text(value) }
    }

    private func styled(_ text: String, live: Bool = false) -> some View {
        render(attributed(text), live: live)
    }

    private func attributed(_ text: String) -> AttributedString {
        var source = text
        for file in files where text.contains(file.href) {
            let url = "farlink-chat-file://" + file.id
            source = source.replacingOccurrences(of: "](<\(file.href)>)", with: "](\(url))")
                .replacingOccurrences(of: "](\(file.href))", with: "](\(url))")
        }
        let key = source as NSString
        if let saved = Self.inline.object(forKey: key) { return saved.value }
        let styled = (try? AttributedString(markdown: source,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        Self.inline.totalCostLimit = 2_000_000
        Self.inline.setObject(Inline(styled), forKey: key, cost: max(1, source.utf8.count))
        return styled
    }

    private func codeBlock(_ code: String, language: String, live: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(language.isEmpty ? "代码" : language).foregroundStyle(.secondary)
                Spacer()
                Button { UIPasteboard.general.string = code } label: {
                    Image("OpenAICopy").resizable().scaledToFit().frame(width: 17, height: 17)
                        .frame(width: 44, height: 38)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制代码")
            }
            .font(.footnote)
            ScrollView(.horizontal) {
                render(AttributedString(code), live: live).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }

    private func table(_ rows: [[String]]) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, cells in
                    GridRow(alignment: .top) {
                        ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                            styled(cell).font(.system(size: 20)).fontWeight(index == 0 ? .semibold : .regular)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(minWidth: 72, idealWidth: 180, maxWidth: 300, alignment: .leading)
                                .padding(.vertical, 8)
                        }
                    }
                    if index + 1 < rows.count { Divider().gridCellUnsizedAxes(.horizontal) }
                }
            }
            .textSelection(.enabled)
        }
    }

    nonisolated private static func parse(_ text: String) -> [Block] {
        let lines = text.components(separatedBy: .newlines)
        var blocks: [Block] = []
        var paragraph: [String] = []
        func flush() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.prose(paragraph.joined(separator: "\n")))
            paragraph.removeAll(keepingCapacity: true)
        }
        var i = 0
        while i < lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush() }
            else if line.hasPrefix("```") || line.hasPrefix("~~~") {
                flush()
                let fence = line.prefix { $0 == line.first }
                var code: [String] = []
                i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    code.append(lines[i]); i += 1
                }
                blocks.append(.code(String(line.dropFirst(fence.count)).trimmingCharacters(in: .whitespaces), code.joined(separator: "\n")))
            } else if i + 1 < lines.count, line.contains("|"), let header = cells(line),
                      let separator = cells(lines[i + 1]), separator.count == header.count,
                      separator.allSatisfy({ $0.trimmingCharacters(in: CharacterSet(charactersIn: ":")).range(of: "^-{3,}$", options: .regularExpression) != nil }) {
                flush()
                var rows = [header]
                i += 2
                while i < lines.count, let row = cells(lines[i]), row.count == header.count {
                    rows.append(row); i += 1
                }
                blocks.append(.table(rows)); continue
            } else {
                let hashes = line.prefix { $0 == "#" }.count
                if (1...6).contains(hashes), line.dropFirst(hashes).first == " " {
                    flush(); blocks.append(.title(String(line.dropFirst(hashes + 1)), hashes))
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    paragraph.append("• " + line.dropFirst(2))
                } else {
                    paragraph.append(lines[i])
                }
            }
            i += 1
        }
        flush()
        return blocks
    }

    nonisolated private static func cells(_ line: String) -> [String]? {
        var line = line.trimmingCharacters(in: .whitespaces)
        guard line.contains("|") else { return nil }
        if line.first == "|" { line.removeFirst() }
        if line.last == "|" && !line.hasSuffix("\\|") { line.removeLast() }
        return line.replacingOccurrences(of: "\\|", with: "\u{001F}")
            .components(separatedBy: "|")
            .map { $0.replacingOccurrences(of: "\u{001F}", with: "|").trimmingCharacters(in: .whitespaces) }
    }
}

// Keep the original Markdown and selection intact. Only recent appended
// characters in the active block change opacity, never cached history.
private struct ChatStreamFade {
    struct Run {
        let range: Range<Int>
        let start: TimeInterval
    }
    static let duration: TimeInterval = 0.20
    private(set) var runs: [Run] = []

    mutating func update(from old: AttributedString, to new: AttributedString, now: TimeInterval) {
        let before = old.characters.count
        let after = new.characters.count
        guard after > before, after - before <= 256, new.characters.starts(with: old.characters) else {
            runs.removeAll()
            return
        }
        runs.removeAll { now - $0.start >= Self.duration }
        if runs.count >= 12 { runs.removeFirst() }
        runs.append(Run(range: before..<after, start: now))
    }
}

private struct ChatStreamText: View {
    let value: AttributedString
    @State private var presented: AttributedString
    @State private var fade: ChatStreamFade

    init(value: AttributedString) {
        self.value = value
        _presented = State(initialValue: value)
        var initial = ChatStreamFade()
        if value.characters.prefix(257).count <= 256 {
            initial.update(from: AttributedString(), to: value, now: ProcessInfo.processInfo.systemUptime)
        }
        _fade = State(initialValue: initial)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: fade.runs.isEmpty)) { _ in
            Text(fadedValue(at: ProcessInfo.processInfo.systemUptime))
        }
        .onChange(of: value) { _, next in
            fade.update(from: presented, to: next, now: ProcessInfo.processInfo.systemUptime)
            presented = next
        }
        .task(id: fade.runs.last?.start) {
            guard !fade.runs.isEmpty else { return }
            do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            if !Task.isCancelled && presented == value { fade = ChatStreamFade() }
        }
    }

    private func fadedValue(at now: TimeInterval) -> AttributedString {
        var output = presented
        var end = output.endIndex
        for run in fade.runs.reversed() {
            let age = max(0, now - run.start) / ChatStreamFade.duration
            if age >= 1 { break }
            let start = output.characters.index(end, offsetBy: -run.range.count)
            output[start..<end].foregroundColor = Color.primary.opacity(1 - 0.82 * (1 - age) * (1 - age))
            end = start
        }
        return output
    }
}

struct ChatStreamingMarkdown: View {
    let text: String
    let files: [ChatFileReference]
    let openFile: (ChatFileReference) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var size: CGSize?

    var body: some View {
        ChatMarkdown(text: text, files: files, streaming: !reduceMotion, openFile: openFile)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { next in
                let growth = next.height - (size?.height ?? 0)
                let animate = !reduceMotion && size?.width == next.width && growth > 0 && growth <= 150
                withAnimation(animate ? .easeOut(duration: 0.18) : nil) { size = next }
            }
            .frame(height: reduceMotion ? nil : size?.height, alignment: .top)
            .clipped()
    }
}

// Mount on demand. Keep the same full-size subtree through a reversal,
// releasing it only when the closing animation actually finishes.
struct ChatReveal<Content: View>: View {
    let expanded: Bool
    var previewHeight: CGFloat? = nil
    @ViewBuilder let content: (Bool) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mounted = false
    @State private var open = false
    @State private var measured: CGFloat?
    @State private var generation = 0

    init(expanded: Bool, previewHeight: CGFloat? = nil, @ViewBuilder content: @escaping (Bool) -> Content) {
        self.expanded = expanded
        self.previewHeight = previewHeight
        self.content = content
        _mounted = State(initialValue: expanded)
        _open = State(initialValue: expanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if mounted || previewHeight != nil {
                content(mounted)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                        if mounted && expanded && !open {
                            measured = height
                            withAnimation(reduceMotion ? nil : .smooth(duration: 0.32)) { open = true }
                        } else {
                            measured = height
                        }
                    }
                    .opacity(open || previewHeight != nil ? 1 : 0.3)
                    .frame(height: open ? measured : (previewHeight == 0 ? nil : (previewHeight ?? 0)), alignment: .topLeading)
                    .clipped()
                    .allowsHitTesting(expanded || !mounted)
                    .accessibilityHidden(!expanded && previewHeight == nil)
            }
        }
        .onChange(of: expanded) { _, next in
            generation += 1
            let token = generation
            if reduceMotion {
                mounted = next
                open = next
                return
            }
            if next {
                if mounted {
                    withAnimation(.smooth(duration: 0.32)) { open = true }
                } else {
                    mounted = true
                }
                return
            }
            guard open else { mounted = false; return }
            withAnimation(.smooth(duration: 0.27), completionCriteria: .removed) {
                open = false
            } completion: {
                if !next && token == generation { mounted = false }
            }
        }
    }
}
