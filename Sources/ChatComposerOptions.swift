import SwiftUI
import UIKit

enum ChatComposerPanel: Equatable { case attachments, effort, plugins }

struct ChatComposerOptions: Decodable, Sendable {
    struct Choice: Decodable, Identifiable, Sendable {
        let id: String
        let name: String
    }
    struct Model: Decodable, Identifiable, Sendable {
        let id: String
        let name: String
        let isDefault: Bool
        let defaultEffort: String?
        let efforts: [String]
        let speeds: [Choice]

        var composerName: String {
            name.replacingOccurrences(of: "^GPT-(?=\\d)", with: "", options: .regularExpression)
        }
    }
    struct Skill: Decodable, Identifiable, Sendable {
        let id: String
        let name: String
        let detail: String
    }
    let models: [Model]
    let skills: [Skill]

    static func effortLabel(_ effort: String) -> String {
        switch effort {
        case "none": "无"
        case "minimal": "极低"
        case "low": "低"
        case "medium": "中"
        case "high": "高"
        case "xhigh": "极高"
        default: effort
        }
    }
}

struct ChatEffortControl: View {
    @Environment(\.farlinkAccent) private var accent
    let model: ChatComposerOptions.Model
    @Binding var effort: String

    var body: some View {
        let selected = model.efforts.firstIndex(of: effort) ?? model.efforts.firstIndex(of: model.defaultEffort ?? "") ?? 0
        let last = model.efforts.count - 1
        GeometryReader { geometry in
            let length = max(1, geometry.size.width - 72)
            let knobX = 36 + length * CGFloat(selected) / CGFloat(last)
            ZStack(alignment: .leading) {
                Capsule().fill(Color(uiColor: .systemBackground).opacity(0.78)).farlinkGlass(in: Capsule())
                Capsule().fill(accent)
                    .frame(width: knobX + 24 - 12, height: 48)
                    .offset(x: 12)
                ForEach(model.efforts.indices, id: \.self) { index in
                    Circle().fill((index < selected ? Color.white : Color.primary).opacity(0.24))
                        .frame(width: 12, height: 12)
                        .position(x: 36 + length * CGFloat(index) / CGFloat(last), y: 36)
                }
                Circle().fill(.white).frame(width: 40, height: 40)
                    .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                    .position(x: knobX, y: 36)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let index = Int(((value.location.x - 36) / length * CGFloat(last)).rounded())
                effort = model.efforts[min(last, max(0, index))]
            })
        }
        .frame(height: 72)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("思考强度")
        .accessibilityValue(ChatComposerOptions.effortLabel(model.efforts[selected]))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: effort = model.efforts[min(last, selected + 1)]
            case .decrement: effort = model.efforts[max(0, selected - 1)]
            @unknown default: break
            }
        }
    }
}

struct ChatModelConfiguration: View {
    let options: ChatComposerOptions?
    @Binding var model: String
    @Binding var effort: String
    @Binding var speed: String
    var showSpeed = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let models = options?.models ?? []
        let activeModel = models.first { $0.id == model } ?? models.first(where: \.isDefault)
        VStack(spacing: 22) {
            Text("配置").font(.system(size: 21, weight: .semibold)).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                HStack {
                    Text("模型")
                    Spacer()
                    Picker("模型", selection: $model) {
                        Text("默认").tag("")
                        ForEach(models) { Text($0.name).lineLimit(1).tag($0.id) }
                    }
                    .labelsHidden()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .layoutPriority(1)
                }
                .frame(minHeight: 56)
                if showSpeed {
                    Divider()
                    HStack {
                        Text("速度")
                        Spacer()
                        Picker("速度", selection: $speed) {
                            Text("跟随会话").tag("")
                            Text("标准").tag("default")
                            ForEach((activeModel?.speeds ?? []).filter { $0.id != "default" }) { Text($0.name).tag($0.id) }
                        }.labelsHidden()
                    }
                    .frame(minHeight: 56)
                }
            }
            .pickerStyle(.menu)
            .font(.system(size: 19))
            .tint(.primary)
            .padding(.horizontal, 14)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 23))
            Spacer(minLength: 0)
            Button { dismiss() } label: {
                Text("完成").font(.system(size: 19, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .background(Color(uiColor: .label), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .padding(.top, 21)
        .padding(.bottom, 14)
        .onChange(of: model) { _, _ in effort = ""; speed = "" }
        .presentationDetents([.height(showSpeed ? 278 : 222), .medium])
        .presentationDragIndicator(.visible)
    }
}

struct ChatPluginPicker: View {
    let skills: [ChatComposerOptions.Skill]
    let loading: Bool
    let failed: Bool
    let select: (ChatComposerOptions.Skill) -> Void
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("搜索插件", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 4)
            if loading { ProgressView().frame(maxWidth: .infinity) }
            else if failed { Text("无法读取当前电脑的插件。关闭后可重试。").font(.footnote).foregroundStyle(.secondary) }
            else {
                let matches = skills.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.detail.localizedCaseInsensitiveContains(query) }
                if matches.isEmpty { Text("没有可用插件").font(.footnote).foregroundStyle(.secondary) }
                else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(matches) { skill in
                                Button { select(skill) } label: {
                                    HStack {
                                        Label(skill.name, image: "OpenAIPlugin").lineLimit(1)
                                        Spacer()
                                        Text("插件").foregroundStyle(.secondary)
                                    }
                                    .font(.system(size: 19))
                                    .frame(minHeight: 51)
                                    .padding(.horizontal, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(height: min(204, CGFloat(matches.count) * 51))
                }
            }
        }
    }
}

struct ChatAttachmentCamera: UIViewControllerRepresentable {
    let complete: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(complete: complete) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let complete: (UIImage?) -> Void
        init(complete: @escaping (UIImage?) -> Void) { self.complete = complete }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { complete(nil) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            complete(info[.originalImage] as? UIImage)
        }
    }
}
