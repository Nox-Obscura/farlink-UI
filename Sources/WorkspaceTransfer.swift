import SwiftUI
struct WorkspaceTransferFile: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
    let size: Int
    var isTextMessage: Bool {
        size <= 16_000 && name.range(of: #"^Farlink-Text-[0-9a-f]{32}\.txt$"#, options: .regularExpression) != nil
    }
}

struct WorkspaceTransferContent: View {
    let device: WorkspaceDevice?
    let files: [WorkspaceTransferFile]
    let loading: Bool
    let progress: Double?
    let notice: String?
    let canRetry: Bool
    @Binding var text: String
    let sendingText: Bool
    let sendText: () -> Void
    let chooseFile: () -> Void
    let refresh: () -> Void
    let download: (WorkspaceTransferFile) -> Void
    let retry: () -> Void
    let discard: () -> Void

    struct Entry: Identifiable {
        let id: String
        let device: String
        let label: String
        var file: WorkspaceTransferFile? = nil
        var attachment = false
        var content: String? = nil
    }
    var history: [Entry] = []
    private var entries: [Entry] {
        history.isEmpty ? files.reversed().map { Entry(id: $0.id, device: "", label: $0.name, file: $0) } : history
    }

    var body: some View {
        Group {
            if let device {
                conversation(device)
                    .navigationTitle(device.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        Button("刷新", action: refresh).disabled(!device.online || loading || progress != nil)
                    }
            } else {
                WorkspaceEmptyPage(title: "互传", message: "连接电脑后开始互传", icon: "OpenAICompareArrows")
            }
        }

    }

    private func conversation(_ device: WorkspaceDevice) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(entries) { entry in
                        if let content = entry.content {
                            Text(verbatim: content).textSelection(.enabled).padding(14)
                                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
                                .padding(.trailing, 36).frame(maxWidth: .infinity, alignment: .leading)
                        } else if let file = entry.file {
                            Button { download(file) } label: {
                                HStack {
                                    Image("OpenAIFile")
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(file.isTextMessage ? "查看电脑发送的文字" : file.name).lineLimit(2).truncationMode(.middle)
                                        Text(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .padding(14).background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
                            }
                            .buttonStyle(.plain).disabled(progress != nil || !device.online)
                            .padding(.trailing, 36).frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            HStack {
                                if entry.attachment { Image("OpenAIFile") }
                                Text(entry.label).textSelection(.enabled)
                            }
                            .padding(14).foregroundStyle(Color.accentColor)
                            .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 20))
                            .padding(.leading, 36).frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                    Color.clear.frame(height: 1).id("transfer-bottom")
                }.padding(16)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .overlay {
                if entries.isEmpty {
                    if loading { ProgressView() }
                    else {
                        ContentUnavailableView {
                            Label("互传", image: "OpenAICompareArrows")
                        } description: {
                            Text(device.online ? "发送文字到电脑剪贴板，或在电脑上右键选择文件发送到手机。" : "电脑离线")
                        }
                    }
                }
            }
            .onChange(of: entries.last?.id) { _, _ in
                if entries.last?.file == nil { proxy.scrollTo("transfer-bottom", anchor: .bottom) }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if let progress { ProgressView(value: progress).accessibilityLabel("传输进度") }
                    if canRetry && progress == nil {
                        HStack {
                            Button("重试发送", action: retry)
                            Button("取消发送", role: .destructive, action: discard)
                        }.disabled(!device.online)
                    }
                    HStack(alignment: .bottom, spacing: 6) {
                        Button(action: chooseFile) {
                            Image("OpenAIPlusComposer").resizable().scaledToFit().frame(width: 23, height: 23)
                                .frame(width: 44, height: 44)
                        }.accessibilityLabel("发送文件").disabled(progress != nil || canRetry)
                        TextField("发送文字", text: $text, axis: .vertical).lineLimit(1...5).padding(.vertical, 11)
                        Button(action: sendText) {
                            Group {
                                if sendingText { ProgressView().tint(.white) }
                                else { Image("OpenAIArrowUp").resizable().scaledToFit().frame(width: 21, height: 21) }
                            }.foregroundStyle(.white).frame(width: 36, height: 36)
                                .background(Color.accentColor, in: Circle()).frame(width: 44, height: 44)
                        }.accessibilityLabel("发送到剪贴板")
                        .disabled(sendingText || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .buttonStyle(.plain).disabled(!device.online).padding(4)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 26))
                }.padding(.horizontal, 16).padding(.bottom, 8)
            }
        }
    }
}

struct WorkspaceTransfer: View {
    let state: WorkspaceState
    let flow: AuthFlow
    var body: some View {
        NavigationStack {
            WorkspaceTransferContent(
                device: .init(id: "demo-transfer", name: "DEMO-STUDIO", online: true, expires: 0,
                              platform: "Windows", authorizedVia: nil),
                files: [.init(id: "demo-file", name: "设计稿.pdf", size: 310000)],
                loading: false, progress: nil, notice: nil, canRetry: false,
                text: .constant(""), sendingText: false, sendText: {},
                chooseFile: {}, refresh: {}, download: { _ in }, retry: {}, discard: {})
        }
    }
}
