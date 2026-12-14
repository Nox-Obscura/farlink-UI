import SwiftUI

struct ChatRequest: Codable, Identifiable, Equatable, Sendable {
    struct Question: Codable, Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let options: [String]
    }

    let id: String
    let kind: String
    let turnId: String
    let reason: String
    let command: String
    let decisions: [String]
    let questions: [Question]
    var state: String
    var changes: [ChatFileChange]? = nil
    var reviewIncomplete: Bool? = nil
    var serverName: String? = nil
    var fields: [ChatMCPField]? = nil
}

struct ChatMCPField: Codable, Equatable, Identifiable, Sendable {
    struct Choice: Codable, Equatable, Sendable {
        let value: String
        let title: String
    }

    let id: String
    let type: String
    let title: String?
    let description: String?
    let required: Bool
    let minLength: Int?
    let maxLength: Int?
    let minimum: Double?
    let maximum: Double?
    let choices: [Choice]?
    let initial: ChatMCPValue?

    var label: String { title?.isEmpty == false ? title ?? id : id }

    func accepts(_ value: ChatMCPValue?) -> Bool {
        guard let value else { return !required }
        switch value {
        case .text(let text):
            return type == "string" && text.unicodeScalars.count >= (minLength ?? 0) &&
                text.unicodeScalars.count <= (maxLength ?? 4096) &&
                (choices?.contains { $0.value == text } ?? true)
        case .number(let number):
            return number.isFinite && number >= (minimum ?? -.infinity) && number <= (maximum ?? .infinity) &&
                (type == "number" || type == "integer" && number.rounded() == number && abs(number) <= 9_007_199_254_740_991)
        case .flag:
            return type == "boolean"
        case .multiple(let items):
            return type == "array" && Set(items).count == items.count && Double(items.count) >= (minimum ?? 0) &&
                Double(items.count) <= (maximum ?? Double(choices?.count ?? 0)) &&
                items.allSatisfy { item in choices?.contains { $0.value == item } == true }
        }
    }
}

enum ChatMCPValue: Codable, Equatable, Hashable, Sendable {
    case text(String), number(Double), flag(Bool), multiple([String])

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let flag = try? value.decode(Bool.self) { self = .flag(flag) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else if let items = try? value.decode([String].self) { self = .multiple(items) }
        else { self = .text(try value.decode(String.self)) }
    }

    func encode(to encoder: Encoder) throws {
        var output = encoder.singleValueContainer()
        switch self {
        case .text(let text): try output.encode(text)
        case .number(let number): try output.encode(number)
        case .flag(let flag): try output.encode(flag)
        case .multiple(let items): try output.encode(items)
        }
    }
}

struct ChatMCPForm: View {
    let request: ChatRequest
    let canSubmit: Bool
    let submit: ([String: ChatMCPValue]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: ChatMCPValue]
    @State private var numericInput: [String: String] = [:]

    init(request: ChatRequest, canSubmit: Bool, submit: @escaping ([String: ChatMCPValue]) -> Void) {
        self.request = request
        self.canSubmit = canSubmit
        self.submit = submit
        _values = State(initialValue: Dictionary(uniqueKeysWithValues: (request.fields ?? []).compactMap { field in
            field.initial.map { (field.id, $0) }
        }))
    }

    private var valid: Bool {
        let scalars = request.fields ?? []
        return scalars.allSatisfy { field in
            if let entered = numericInput[field.id], !entered.isEmpty, values[field.id] == nil { return false }
            return field.accepts(values[field.id])
        } && ((try? JSONEncoder().encode(values).count) ?? Int.max) <= 3000
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(request.serverName?.isEmpty == false ? request.serverName ?? "插件" : "插件") {
                    Text(request.reason)
                }
                ForEach(request.fields ?? []) { field in
                    Section {
                        control(field)
                    } header: {
                        Text(field.required ? "\(field.label)（必填）" : field.label)
                    } footer: {
                        if let description = field.description { Text(description) }
                    }
                }
            }
            .navigationTitle("填写插件表单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("提交") {
                        submit(values)
                        dismiss()
                    }
                    .disabled(!valid || !canSubmit)
                }
            }
        }
    }

    @ViewBuilder private func control(_ field: ChatMCPField) -> some View {
        if field.type == "array" {
            ForEach(field.choices ?? [], id: \.value) { choice in
                Toggle(choice.title, isOn: Binding(get: {
                    if case .multiple(let items) = values[field.id] { return items.contains(choice.value) }
                    return false
                }, set: { enabled in
                    var items: [String] = []
                    if case .multiple(let current) = values[field.id] { items = current }
                    if enabled { items.append(choice.value) }
                    else { items.removeAll { $0 == choice.value } }
                    values[field.id] = items.isEmpty && !field.required ? nil : .multiple(items)
                }))
            }
            if field.required, (field.minimum ?? 0) == 0, values[field.id] == nil {
                Button("选择空列表") { values[field.id] = .multiple([]) }
            }
        } else if field.type == "boolean" || field.choices != nil {
            Picker(field.label, selection: Binding(get: { values[field.id] }, set: { values[field.id] = $0 })) {
                Text(field.required ? "请选择" : "留空").tag(nil as ChatMCPValue?)
                if field.type == "boolean" {
                    Text("是").tag(ChatMCPValue.flag(true) as ChatMCPValue?)
                    Text("否").tag(ChatMCPValue.flag(false) as ChatMCPValue?)
                } else {
                    ForEach(field.choices ?? [], id: \.value) { choice in
                        Text(choice.title).tag(ChatMCPValue.text(choice.value) as ChatMCPValue?)
                    }
                }
            }
        } else if field.type == "integer" || field.type == "number" {
            TextField("输入数值", text: Binding(get: {
                if let raw = numericInput[field.id] { return raw }
                if case .number(let number) = values[field.id] { return number.formatted(.number.grouping(.never)) }
                return ""
            }, set: { text in
                numericInput[field.id] = text
                let decimal = Locale.current.decimalSeparator ?? "."
                values[field.id] = Double(text.replacingOccurrences(of: decimal, with: ".")).map(ChatMCPValue.number)
            }))
            .keyboardType(.numbersAndPunctuation).accessibilityLabel(field.label)
        } else {
            TextField("填写内容", text: Binding(get: {
                if case .text(let text) = values[field.id] { return text }
                return ""
            }, set: { text in
                values[field.id] = !field.required && text.isEmpty ? nil : .text(text)
            }), axis: .vertical)
            .accessibilityLabel(field.label)
        }
    }
}

extension ChatRequest {
    var sheetTitle: String {
        switch kind {
        case "question": return "回答问题"
        case "mcp": return "插件请求"
        default: return "审批请求"
        }
    }

    struct FileOperation {
        let path: String
        let content: String?
        var name: String {
            path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? path
        }
    }

    // Only simplify the exact Claude schema. Unknown arguments must stay visible.
    var claudeFile: FileOperation? {
        guard kind == "command", reason == "Claude · Write" || reason == "Claude · Read",
              let fields = try? JSONDecoder().decode([String: String].self, from: Data(command.utf8)),
              let path = fields["file_path"], !path.isEmpty else { return nil }
        if reason == "Claude · Write", fields.count == 2, let content = fields["content"] {
            return FileOperation(path: path, content: content)
        }
        if reason == "Claude · Read", fields.count == 1 { return FileOperation(path: path, content: nil) }
        return nil
    }
}

struct ChatRequestCard: View {
    @Environment(\.farlinkAccent) private var accent
    let request: ChatRequest
    let sending: Bool
    let canRespond: Bool
    let decide: (String) -> Void
    let answer: ([String: String]) -> Void
    let inspect: () -> Void
    let refresh: () -> Void
    @Binding var answers: [String: String]
    @Environment(\.dismiss) private var dismiss

    @State private var confirmDirectory = false

    private var isQuestion: Bool { request.kind == "question" }
    private var isMCP: Bool { request.kind == "mcp" }
    private var disabled: Bool { sending || !canRespond || request.state != "pending" }
    private var complete: Bool { request.questions.allSatisfy { !(answers[$0.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if isQuestion { questions }
                    else if isMCP { plugin }
                    else { approval }
                    status
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(request.sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("收起") { dismiss() }
                }
            }
        }
        .tint(accent)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder private var status: some View {
        if sending || request.state != "pending" {
            HStack {
                if sending { ProgressView().controlSize(.small) }
                Text(sending ? "正在提交…" : request.state == "submitted" ? "已提交，等待电脑确认" : "结果待确认")
                Spacer(minLength: 0)
                if !sending { Button("核对状态", action: refresh) }
            }
            .font(.footnote).foregroundStyle(.secondary)
        } else if !canRespond {
            Text("请在对应的电脑运行实例上处理。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func filePreview(_ file: ChatRequest.FileOperation) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label {
                Text(file.content == nil ? "允许 Claude 读取 \(file.name)？" : "允许 Claude 写入 \(file.name)？")
                    .font(.headline)
            } icon: {
                Image(systemName: file.content == nil ? "doc.text" : "square.and.pencil").foregroundStyle(accent)
            }
            Text(verbatim: file.path)
                .font(.system(.footnote, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 12))
            if let content = file.content {
                Text("待写入内容").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        let lines = content.components(separatedBy: "\n")
                        Text((1...lines.count).map { String($0) }.joined(separator: "\n"))
                            .foregroundStyle(.secondary)
                        Text(verbatim: content.isEmpty ? "（空文件）" : content).textSelection(.enabled)
                    }
                    .font(.system(.footnote, design: .monospaced))
                    .padding(12)
                }
                .background(Color.green.opacity(0.09))
                .overlay(alignment: .leading) { Rectangle().fill(Color.green).frame(width: 3) }
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var approval: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let file = request.claudeFile {
                filePreview(file)
            } else {
                Text(request.reason.isEmpty ? (request.kind == "file" ? "Codex 请求修改文件" : "Codex 请求运行命令") : request.reason)
                if !request.command.isEmpty {
                    Text(verbatim: request.command).font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            if request.kind == "file" {
                if request.reviewIncomplete == true {
                    Text("请在电脑上查看完整差异后处理。").font(.footnote).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                if request.decisions.contains("decline") { Button("拒绝", role: .destructive) { decide("decline") }.buttonStyle(.bordered) }
                if request.kind == "file", request.changes?.isEmpty == false {
                    Button("查看差异", action: inspect).buttonStyle(.borderedProminent)
                } else if request.kind == "command", request.decisions.contains("accept") {
                    Button("允许本次") { decide("accept") }.buttonStyle(.borderedProminent)
                    if request.decisions.contains("allowDirectoryForSession"),
                       let file = request.claudeFile, file.content != nil {
                        let directory = (file.path.replacingOccurrences(of: "\\", with: "/") as NSString).deletingLastPathComponent
                        Menu {
                            Button("始终允许（本次会话）") { confirmDirectory = true }
                        } label: {
                            Image(systemName: "chevron.down").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("更多授权选项")
                        .alert("允许 Claude 在本次会话中编辑整个目录？", isPresented: $confirmDirectory) {
                            Button("取消", role: .cancel) {}
                            Button("允许编辑此目录") {
                                if !disabled { decide("allowDirectoryForSession") }
                            }
                        } message: {
                            Text(verbatim: directory + "\n\nClaude 可以在此目录及其子目录中创建和修改文件，后续编辑可能不再询问。仅当前会话有效。")
                        }
                    }
                }
            }.disabled(disabled)
        }
    }

    private var plugin: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let name = request.serverName, !name.isEmpty { Text(name).font(.subheadline.weight(.semibold)) }
            Text(request.reason)
            if request.fields == nil {
                Text("请在电脑上完成这个请求。").font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("取消") { decide("cancel") }.buttonStyle(.bordered)
                Button("拒绝", role: .destructive) { decide("decline") }.buttonStyle(.bordered)
                if request.fields != nil { Button("填写", action: inspect).buttonStyle(.borderedProminent) }
            }.disabled(disabled)
        }
    }

    private var questions: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(request.questions) { question in
                VStack(alignment: .leading, spacing: 6) {
                    Text(question.title).font(.body.weight(.semibold))
                    ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                        let selected = answers[question.id] == option
                        Button { answers[question.id] = option } label: {
                            HStack {
                                Text("\(index + 1)").font(.subheadline.monospacedDigit())
                                    .frame(width: 24, height: 24)
                                    .foregroundStyle(selected ? accent : Color.secondary)
                                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 6))
                                Text(option).frame(maxWidth: .infinity, alignment: .leading)
                                if selected { Image("OpenAICheck").foregroundStyle(accent) }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(minHeight: 44)
                            .background(selected ? accent.opacity(0.13) : Color(uiColor: .tertiarySystemFill),
                                        in: RoundedRectangle(cornerRadius: 11))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    TextField("或自行撰写回复", text: Binding(get: { answers[question.id] ?? "" },
                                                             set: { answers[question.id] = String($0.prefix(600)) }), axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel(question.title)
                }
            }
            HStack {
                Button("跳过") {
                    answer(Dictionary(uniqueKeysWithValues: request.questions.map {
                        ($0.id, "跳过本次问题，按现有信息继续。")
                    }))
                }
                .buttonStyle(.plain)
                Spacer()
                Button("发送") { answer(answers.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }) }
                    .buttonStyle(.borderedProminent).disabled(!complete)
            }
        }.disabled(disabled)
    }
}
