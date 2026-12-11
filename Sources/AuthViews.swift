import SwiftUI
import PhotosUI
import ImageIO
import UIKit

enum FarlinkTheme {
    static let action = Color(red: 0, green: 0.56, blue: 0.56)
}

enum FarlinkAccent: String, CaseIterable, Identifiable {
    case teal, blue, violet, rose, orange
    var id: Self { self }
    var title: String {
        switch self {
        case .teal: "青色"
        case .blue: "蓝色"
        case .violet: "紫色"
        case .rose: "玫红"
        case .orange: "橙色"
        }
    }
    var color: Color {
        switch self {
        case .teal: FarlinkTheme.action
        case .blue: Color(red: 0.15, green: 0.38, blue: 0.81)
        case .violet: Color(red: 0.45, green: 0.31, blue: 0.77)
        case .rose: Color(red: 0.73, green: 0.24, blue: 0.43)
        case .orange: Color(red: 0.70, green: 0.33, blue: 0.10)
        }
    }
}

extension EnvironmentValues {
    @Entry var farlinkAccent: Color = FarlinkTheme.action
}

struct FarlinkAvatar: View {
    let imageData: Data?
    @Environment(\.farlinkAccent) private var accent

    static func tabImage(_ data: Data?) -> UIImage? {
        guard let data, let source = UIImage(data: data), source.size.width > 0, source.size.height > 0 else { return nil }
        let size = CGSize(width: 28, height: 28)
        let scale = max(size.width / source.size.width, size.height / source.size.height)
        let width = source.size.width * scale
        let height = source.size.height * scale
        return UIGraphicsImageRenderer(size: size).image { _ in
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: size)).addClip()
            source.draw(in: CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height))
        }.withRenderingMode(.alwaysOriginal)
    }

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            ZStack {
                Circle().fill(accent.opacity(0.12))
                if let imageData, let image = UIImage(data: imageData) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image("OpenAIUser").resizable().scaledToFit()
                        .frame(width: size * 0.52, height: size * 0.52)
                        .foregroundStyle(accent)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
        }
        .accessibilityHidden(true)
    }
}

struct WelcomeScreen: View {
    let flow: AuthFlow

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(Color(.systemBackground))
    }

    private var content: some View {
        VStack(alignment: .leading) {
            Image("FarlinkWordmark")
                .resizable().scaledToFit().frame(width: 128)
                .accessibilityLabel("Farlink")
                .padding(.top, 14)

            Spacer(minLength: 46)
            VStack(spacing: 16) {
                Image("FarlinkMark").resizable().scaledToFit().frame(width: 60, height: 60)
                    .accessibilityHidden(true)
                Text("随时继续你的工作").font(.title2.weight(.medium))
                Text("登录后即可连接电脑，查看会话并继续你的工作。")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            Spacer(minLength: 56)

            VStack(spacing: 12) {
                AuthAction(title: "登录") { flow.go(.login) }
                Button { flow.go(.register) } label: {
                    Text("注册").frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                Text("当前版本为邀请制测试")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                if let error = flow.error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

struct AuthScreen: View {
    let route: AuthRoute
    let flow: AuthFlow
    @State private var email = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var nickname = ""
    @State private var code = ""
    @State private var receivedResend = false
    @State private var localError: String?
    @ScaledMetric(relativeTo: .title) private var titleSize = 30.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(copy.title).font(.system(size: titleSize, weight: .medium))
                    .accessibilityAddTraits(.isHeader)
                Text(copy.subtitle)
                    .foregroundStyle(.secondary)
                    .padding(.top, 12)

                VStack(spacing: 15) { fields }
                    .padding(.top, fieldSpacing)

                if let error = localError ?? flow.error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                        .padding(.top, 14)
                        .accessibilityAddTraits(.updatesFrequently)
                } else if receivedResend {
                    Text("验证码已重新发送。").font(.footnote).foregroundStyle(.secondary)
                        .padding(.top, 14)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 25)
            .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemBackground))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    @ViewBuilder
    private var fields: some View {
        switch route {
        case .login:
            emailField
            passwordField("密码", "输入密码", value: $password)
            link("忘记密码？") { flow.go(.forgot) }
            submit("登录", enabled: validEmail && !password.isEmpty) {
                await send("login", ["email": cleanEmail, "password": password], email: cleanEmail)
            }
            link("没有账户？注册") { flow.go(.register) }
        case .register:
            labeled("昵称") {
                TextField("输入昵称", text: $nickname)
                    .textContentType(.nickname)
            }
            emailField
            passwordField("密码", "设置密码", value: $password, new: true)
            submit("注册", enabled: validEmail && !nickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty) {
                await send("register", ["email": cleanEmail, "name": nickname, "password": password], email: cleanEmail)
            }
            link("已有账户？登录") { flow.path = [.login] }
            Text("当前为邀请制测试。").font(.footnote).foregroundStyle(.secondary).padding(.top, 16)
        case let .verify(address, challenge):
            VerificationCode(code: $code)
            submit("验证邮箱", enabled: code.count == 6) {
                await send("verify", ["challenge": challenge, "code": code], email: address)
            }
            link("重新发送验证码") {
                Task {
                    if await send("resend", ["challenge": challenge], email: address) {
                        receivedResend = true
                    }
                }
            }
            link("修改邮箱") { flow.path = [.register] }
        case .forgot:
            emailField
            submit("发送重置验证码", enabled: validEmail) {
                await send("forgot-password", ["email": cleanEmail], email: cleanEmail)
            }
            link("返回登录") { flow.path = [.login] }
        case let .reset(address, challenge):
            VerificationCode(code: $code)
            passwordField("新密码", "输入新密码", value: $password, new: true)
            passwordField("确认密码", "再次输入新密码", value: $confirmation, new: true)
            submit("重置密码", enabled: code.count == 6 && !password.isEmpty && !confirmation.isEmpty) {
                guard password == confirmation else {
                    localError = "两次输入的密码不一致。"
                    return
                }
                await send("reset-password", ["challenge": challenge, "code": code, "password": password], email: address)
            }
        case let .totp(challenge):
            VerificationCode(code: $code)
            submit("继续", enabled: code.count == 6) {
                await send("two-factor", ["challenge": challenge, "code": code], email: "")
            }
            link("使用恢复代码") { flow.go(.recovery(challenge: challenge)) }
        case let .recovery(challenge):
            labeled("恢复代码") {
                TextField("输入恢复代码", text: $code)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            submit("继续", enabled: !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                await send("recovery-code", ["challenge": challenge, "code": code], email: "")
            }
        }
    }

    private var copy: (title: LocalizedStringKey, subtitle: LocalizedStringKey) {
        switch route {
        case .login: ("欢迎回来", "使用邮箱登录 Farlink。")
        case .register: ("创建账户", "使用邮箱创建 Farlink 账户。")
        case let .verify(email, _): ("验证邮箱", "请输入发送至 \(email) 的验证码。")
        case .forgot: ("找回密码", "输入注册时使用的邮箱。")
        case .reset: ("重置密码", "输入邮箱验证码并设置新密码。")
        case .totp: ("两步验证", "输入身份验证器中的 6 位验证码。")
        case .recovery: ("使用恢复代码", "请输入保存的账户恢复代码。")
        }
    }

    private var fieldSpacing: CGFloat {
        switch route {
        case .register: 34
        case .verify, .totp: 68
        case .reset: 48
        default: 52
        }
    }

    private var cleanEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validEmail: Bool { cleanEmail.contains("@") && !cleanEmail.contains(where: \.isWhitespace) }

    private var emailField: some View {
        labeled("邮箱") {
            TextField("name@example.com", text: $email)
                .textContentType(.emailAddress).keyboardType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
        }
    }

    private func passwordField(_ title: LocalizedStringKey, _ placeholder: LocalizedStringKey, value: Binding<String>, new: Bool = false) -> some View {
        labeled(title) {
            PasswordEntry(placeholder: placeholder, value: value, new: new)
        }
    }

    private func labeled<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.medium)).padding(.leading, 2)
            content()
                .accessibilityLabel(title)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .frame(minHeight: 52)
        }
    }

    private func link(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline).frame(minHeight: 44)
        }
        .buttonStyle(.borderless)
        .disabled(flow.busy)
    }

    private func submit(_ title: LocalizedStringKey, enabled: Bool, operation: @escaping @MainActor () async -> Void) -> some View {
        AuthAction(title: title, busy: flow.busy) { Task { await operation() } }
            .disabled(!enabled || flow.busy)
    }

    @discardableResult
    private func send(_ action: String, _ fields: [String: String], email: String) async -> Bool {
        localError = nil
        return await flow.send(action, fields, email: email)
    }
}

private struct PasswordEntry: View {
    let placeholder: LocalizedStringKey
    @Binding var value: String
    let new: Bool
    @State private var visible = false

    var body: some View {
        HStack {
            Group {
                if visible { TextField(placeholder, text: $value) }
                else { SecureField(placeholder, text: $value) }
            }
            .textContentType(new ? .newPassword : .password)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            Button { visible.toggle() } label: {
                Image(visible ? "OpenAIEyeOff" : "OpenAIEye")
                    .renderingMode(.template)
                    .frame(minWidth: 38, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .accessibilityLabel(visible ? "隐藏密码" : "显示密码")
        }
    }
}

private struct VerificationCode: View {
    @Binding var code: String

    var body: some View {
        TextField("6 位验证码", text: $code)
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .textFieldStyle(.roundedBorder)
            .controlSize(.large)
            .font(.title3.monospacedDigit())
            .accessibilityLabel("六位验证码")
            .onChange(of: code) { _, value in
                let filtered = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6))
                if code != filtered { code = filtered }
            }
            .frame(minHeight: 52)
    }
}

private struct AuthAction: View {
    let title: LocalizedStringKey
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if busy { ProgressView().tint(.white).accessibilityLabel(title) }
                else { Text(title) }
            }
            .frame(maxWidth: .infinity, minHeight: 28)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }
}

struct AccountHome: View {
    @Environment(\.farlinkAccent) private var accent
    let account: FarlinkAccount
    let flow: AuthFlow
    @State private var photo: PhotosPickerItem?
    @State private var editingName = false
    @State private var nameDraft = ""
    @State private var profileError: String?
    @State private var saving = false
    @MainActor private var name: String { flow.profile?.account.name ?? account.name }

    var body: some View {
        List {
            Section {
                PhotosPicker(selection: $photo, matching: .images) {
                    VStack(spacing: 13) {
                        FarlinkAvatar(imageData: flow.profile?.avatar)
                            .frame(width: 96, height: 96)
                            .overlay(alignment: .bottomTrailing) {
                                Image("OpenAICamera").resizable().scaledToFit()
                                    .frame(width: 17, height: 17)
                                    .foregroundStyle(.white)
                                    .frame(width: 29, height: 29)
                                    .background(accent, in: Circle())
                                    .overlay { Circle().strokeBorder(Color(uiColor: .systemGroupedBackground), lineWidth: 2) }
                            }
                        Text("更换头像").font(.body.weight(.medium))
                    }
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .disabled(saving)
                .contextMenu {
                    if flow.profile?.avatar != nil {
                        Button("移除自定义头像", role: .destructive) { Task { await saveAvatar(nil) } }
                            .disabled(saving)
                    }
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 14, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            Section {
                Button {
                    nameDraft = name
                    editingName = true
                } label: {
                    LabeledContent {
                        HStack(spacing: 9) {
                            Text(name).lineLimit(1)
                            Image("OpenAIChevronRight").resizable().scaledToFit()
                                .frame(width: 12, height: 12)
                                .foregroundStyle(.tertiary)
                        }
                    } label: { Text("昵称").foregroundStyle(.primary) }
                }
                .buttonStyle(.plain)
                .disabled(saving)
                LabeledContent("邮箱", value: account.email)
            }
            Section {
                Button("退出登录", role: .destructive) { Task { await flow.signOut() } }
                    .disabled(flow.busy)
                if let error = flow.error { Text(error).foregroundStyle(.red) }
            }
        }
        .navigationTitle("账户")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .alert("更改昵称", isPresented: $editingName) {
            TextField("昵称", text: $nameDraft)
            Button("保存") {
                let value = String(nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
                Task { await save { try JSONEncoder().encode(["name": value]) } }
            }
            .disabled(nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("取消", role: .cancel) {}
        }
        .alert("无法更新账户", isPresented: Binding(get: { profileError != nil }, set: { if !$0 { profileError = nil } })) {
            Button("确定", role: .cancel) {}
        } message: { Text(profileError ?? "") }
        .task(id: photo) {
            guard let photo else { return }
            defer { if self.photo == photo { self.photo = nil } }
            do {
                let data = try await photo.loadTransferable(type: Data.self)
                guard !Task.isCancelled else { return }
                guard let data, data.count <= 20 * 1024 * 1024,
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
                      let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
                      let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
                      (1...16_000).contains(width), (1...16_000).contains(height), width * height <= 64_000_000,
                      let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 256
                      ] as CFDictionary),
                      let encoded = UIImage(cgImage: thumbnail).jpegData(compressionQuality: 0.82),
                      encoded.count <= 100 * 1024 else {
                    profileError = "无法读取这张图片。"
                    return
                }
                await saveAvatar(encoded)
            } catch {
                if !Task.isCancelled { profileError = error.localizedDescription }
            }
        }
    }

    private func saveAvatar(_ value: Data?) async {
        await save { try JSONEncoder().encode(["avatar": value]) }
    }

    private func save(_ body: () throws -> Data) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do { try await flow.updateProfile(body()) }
        catch { if !Task.isCancelled { profileError = error.localizedDescription } }
    }
}
