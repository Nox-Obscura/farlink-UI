import SwiftUI
struct WorkspaceTransferFile: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
    let size: Int
}

struct WorkspaceTransferContent: View {
    let device: WorkspaceDevice?
    let files: [WorkspaceTransferFile]
    let loading: Bool
    let progress: Double?
    let notice: String?
    let canRetry: Bool
    let chooseFile: () -> Void
    let refresh: () -> Void
    let download: (WorkspaceTransferFile) -> Void
    let retry: () -> Void
    let discard: () -> Void

    var body: some View {
        Group {
            if let device {
                List {
                    Section {
                        Label(device.name, image: "OpenAIDesktop")
                        Button("发送文件", action: chooseFile).disabled(!device.online || progress != nil)
                        if let progress { ProgressView(value: progress).accessibilityLabel("传输进度") }
                        if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                        if canRetry {
                            Button("重试发送", action: retry).disabled(!device.online || progress != nil)
                            Button("取消发送", role: .destructive, action: discard).disabled(!device.online || progress != nil)
                        }
                    }
                    Section("从电脑接收") {
                        if !device.online {
                            Text("电脑暂未连接").foregroundStyle(.secondary)
                        } else if loading {
                            ProgressView().accessibilityLabel("正在读取文件")
                        } else if files.isEmpty {
                            Text("在电脑的 Farlink 设置中打开「待发送文件夹」，将文件放进去。").foregroundStyle(.secondary)
                        } else {
                            ForEach(files) { file in
                                Button { download(file) } label: {
                                    HStack {
                                        Label(file.name, image: "OpenAIFile").lineLimit(1)
                                        Spacer()
                                        Text(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                }.disabled(progress != nil)
                            }
                        }
                    }
                }
                .navigationTitle("互传")
                .toolbar {
                    Button("刷新", action: refresh).disabled(!device.online || loading || progress != nil)
                }
            } else {
                WorkspaceEmptyPage(title: "互传", message: "连接电脑后开始互传", icon: "OpenAICompareArrows")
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
                chooseFile: {}, refresh: {}, download: { _ in }, retry: {}, discard: {})
        }
    }
}
