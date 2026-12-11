import SwiftUI
import UIKit

struct ChatMarkdown: View {
    @Environment(\.farlinkAccent) private var accent
    let text: String
    let files: [ChatFileReference]
    let openFile: (ChatFileReference) -> Void

    private enum Block {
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
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .prose(let body): styled(body).font(.system(size: 20)).lineSpacing(6).textSelection(.enabled)
                case .title(let title, let level):
                    styled(title).font(level == 1 ? .title2 : .headline).fontWeight(.semibold)
                        .accessibilityAddTraits(.isHeader)
                case .code(let language, let code): codeBlock(code, language: language)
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

    private func styled(_ text: String) -> Text {
        var source = text
        for file in files where text.contains(file.href) {
            let url = "farlink-chat-file://" + file.id
            source = source.replacingOccurrences(of: "](<\(file.href)>)", with: "](\(url))")
                .replacingOccurrences(of: "](\(file.href))", with: "](\(url))")
        }
        let key = source as NSString
        if let saved = Self.inline.object(forKey: key) { return Text(saved.value) }
        let styled = (try? AttributedString(markdown: source,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        Self.inline.totalCostLimit = 2_000_000
        Self.inline.setObject(Inline(styled), forKey: key, cost: max(1, source.utf8.count))
        return Text(styled)
    }

    private func codeBlock(_ code: String, language: String) -> some View {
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
                Text(code).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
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

    private static func parse(_ text: String) -> [Block] {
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

    private static func cells(_ line: String) -> [String]? {
        var line = line.trimmingCharacters(in: .whitespaces)
        guard line.contains("|") else { return nil }
        if line.first == "|" { line.removeFirst() }
        if line.last == "|" && !line.hasSuffix("\\|") { line.removeLast() }
        return line.replacingOccurrences(of: "\\|", with: "\u{001F}")
            .components(separatedBy: "|")
            .map { $0.replacingOccurrences(of: "\u{001F}", with: "|").trimmingCharacters(in: .whitespaces) }
    }
}
