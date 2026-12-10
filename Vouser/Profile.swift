import AuthenticationServices
import PhotosUI
import Security
import SwiftUI
import UIKit

@MainActor
@Observable
final class AppleAccountManager {
    static let shared = AppleAccountManager()

    private static let service = "com.albertmc.vouser.account"
    private static let userIDKey = "appleUserID"
    private static let fullNameKey = "appleFullName"
    private static let emailKey = "appleEmail"

    private(set) var userID: String
    private(set) var fullName: String
    private(set) var email: String
    var authError: String?

    var isSignedIn: Bool { !userID.isEmpty }

    private init() {
        userID = Self.read(Self.userIDKey)
        fullName = Self.read(Self.fullNameKey)
        email = Self.read(Self.emailKey)
    }

    func handleAuthorization(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else { return }
            let id = credential.user.trimmed
            guard !id.isEmpty else { return }
            userID = id
            _ = Self.write(id, account: Self.userIDKey)

            if let components = credential.fullName {
                let formatter = PersonNameComponentsFormatter()
                formatter.style = .default
                let formatted = formatter.string(from: components).trimmed
                if !formatted.isEmpty {
                    fullName = formatted
                    _ = Self.write(formatted, account: Self.fullNameKey)
                }
            }

            if let mail = credential.email?.trimmed, !mail.isEmpty {
                email = mail
                _ = Self.write(mail, account: Self.emailKey)
            }

            syncToProfile(overwriteAvatarIfPresent: false)

        case .failure(let error):
            if let authError = error as? ASAuthorizationError, authError.code == .canceled {
                return
            }
            if let authError = error as? ASAuthorizationError, authError.code == .unknown {
                self.authError = L(
                    "当前安装包签名暂不支持 Apple 登录（使用未签名 IPA 时需配合开启 Sign in with Apple 权限的证书重新签名）。",
                    "Sign in with Apple requires signing this IPA with a provisioning profile that enables the Sign in with Apple capability."
                )
            } else {
                self.authError = L("Apple 登录未完成，请稍后重试。", "Couldn't complete Sign in with Apple. Please try again.")
            }
        }
    }

    func syncToProfile(overwriteAvatarIfPresent: Bool) {
        if !fullName.isEmpty {
            UserDefaults.standard.set(fullName, forKey: "profileName")
        }
        let existingAvatar = UserDefaults.standard.data(forKey: "profileAvatar") ?? Data()
        if overwriteAvatarIfPresent || existingAvatar.isEmpty {
            let preferredName = fullName.isEmpty
                ? (UserDefaults.standard.string(forKey: "profileName") ?? "").trimmed
                : fullName
            if let generated = Self.renderMonogramAvatar(for: preferredName) {
                UserDefaults.standard.set(generated, forKey: "profileAvatar")
            }
        }
    }

    func refreshCredentialState() async {
        let currentID = userID
        guard !currentID.isEmpty else { return }
        let state = await withCheckedContinuation { continuation in
            ASAuthorizationAppleIDProvider().getCredentialState(forUserID: currentID) { status, _ in
                continuation.resume(returning: status)
            }
        }
        if state == .revoked {
            signOut()
        }
    }

    func signOut() {
        _ = Self.write("", account: Self.userIDKey)
        userID = ""
    }

    private static func monogramText(for name: String) -> String {
        let trimmed = name.trimmed
        guard !trimmed.isEmpty else { return "V" }
        let words = trimmed.split(whereSeparator: \.isWhitespace)
        if words.count >= 2,
           let first = words.first?.first,
           let second = words.last?.first,
           first.isASCII && second.isASCII {
            return String([first, second]).uppercased()
        }
        return String(trimmed.prefix(1)).uppercased()
    }

    private static func renderMonogramAvatar(for name: String) -> Data? {
        let size = CGSize(width: 240, height: 240)
        let renderer = UIGraphicsImageRenderer(size: size)
        let label = monogramText(for: name)
        let image = renderer.image { context in
            let cg = context.cgContext
            let rect = CGRect(origin: .zero, size: size)
            let colors = [UIColor.systemIndigo.cgColor, UIColor.systemBlue.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(
                    gradient,
                    start: .zero,
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            } else {
                UIColor.systemIndigo.setFill()
                cg.fill(rect)
            }

            let baseFont = UIFont.systemFont(ofSize: label.count > 1 ? 86 : 104, weight: .bold)
            let roundedFont: UIFont
            if let descriptor = baseFont.fontDescriptor.withDesign(.rounded) {
                roundedFont = UIFont(descriptor: descriptor, size: baseFont.pointSize)
            } else {
                roundedFont = baseFont
            }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: roundedFont,
                .foregroundColor: UIColor.white
            ]
            let textSize = label.size(withAttributes: attributes)
            let textOrigin = CGPoint(
                x: (size.width - textSize.width) / 2,
                y: (size.height - textSize.height) / 2
            )
            label.draw(at: textOrigin, withAttributes: attributes)
        }
        return image.jpegData(compressionQuality: 0.88)
    }

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func read(_ account: String) -> String {
        var request = query(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let value = String(data: data, encoding: .utf8) else { return "" }
        return value
    }

    private static func write(_ value: String, account: String) -> Bool {
        let request = query(account)
        if value.isEmpty {
            let deleted = SecItemDelete(request as CFDictionary)
            return deleted == errSecSuccess || deleted == errSecItemNotFound
        }
        let data = Data(value.utf8)
        let updated = SecItemUpdate(request as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }
        var item = request
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

struct ProfilePage: View {
    var activeTab: VouserTab = .profile
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("profileName") private var name = ""
    @AppStorage("profileBio") private var bio = ""
    @AppStorage("profileAvatar") private var avatar = Data()
    @State private var account = AppleAccountManager.shared

    var body: some View {
        let _ = LanguageManager.shared.current
        NavigationStack {
            GeometryReader { viewport in
                ScrollView {
                    VStack(spacing: 24) {
                        profileLink
                        if !account.isSignedIn {
                            appleSignInCard
                        }
                        TravelToolCards()
                        NavigationLink {
                            VouserSettingsPage()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "gearshape")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(Palette.accent)
                                    .accessibilityHidden(true)
                                Text("设置").font(.headline)
                                Spacer()
                                chevron
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 15)
                            .frame(minHeight: 52)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 23))
                    }
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 18)
                    .frame(minHeight: viewport.size.height, alignment: .top)
                }
            }
            .tabSlideTransition(activeTab: activeTab, ownTab: .profile, reduceMotion: reduceMotion)
            .background { TravelBackground() }
            .tabPageTitle(VouserTab.profile.title)
            .task { await account.refreshCredentialState() }
            .alert(
                "Apple 登录未完成",
                isPresented: Binding(
                    get: { account.authError != nil },
                    set: { if !$0 { account.authError = nil } }
                )
            ) {
                Button("好", role: .cancel) { account.authError = nil }
            } message: {
                Text(account.authError ?? "")
            }
        }
    }

    private var profileLink: some View {
        NavigationLink {
            ProfileEditor(name: name, bio: bio, avatar: avatar) { updatedName, updatedBio, updatedAvatar in
                name = updatedName
                bio = updatedBio
                avatar = updatedAvatar
            }
        } label: {
            HStack(spacing: 14) {
                ProfileAvatar(data: avatar, name: name)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("个人资料")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Palette.muted)
                        if account.isSignedIn {
                            Label("Apple 账户", systemImage: "apple.logo")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Palette.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Palette.accent.opacity(0.12), in: .capsule)
                        }
                    }
                    Text(name.isEmpty ? L("旅行者", "Traveler") : name)
                        .font(.title2.weight(.bold))
                    if !bio.isEmpty {
                        Text(bio)
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                            .lineLimit(2)
                    } else if account.isSignedIn && !account.email.isEmpty {
                        Text(account.email)
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                chevron
            }
            .padding(16)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
    }

    private var appleSignInCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle.badge.checkmark")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Palette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("使用 Apple 账户登录")
                        .font(.headline)
                    Text("自动同步你的 Apple 账户姓名与初始头像，后续仍可在个人资料中自由修改。")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
            }

            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = [.fullName, .email]
            } onCompletion: { result in
                Task { @MainActor in
                    account.handleAuthorization(result)
                }
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .frame(height: 46)
            .clipShape(.capsule)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Palette.muted)
            .accessibilityHidden(true)
    }
}

private struct ProfileAvatar: View {
    var data: Data
    var name: String = ""

    var body: some View {
        Group {
            if let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if !name.trimmed.isEmpty {
                Text(String(name.trimmed.prefix(1)).uppercased())
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Palette.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.accent.opacity(0.14), in: .circle)
            } else {
                Image(systemName: "person.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.accent.opacity(0.12), in: .circle)
            }
        }
        .frame(width: 62, height: 62)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}

private struct ProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var name: String
    @State private var bio: String
    @State private var avatar: Data
    @State private var selection: PhotosPickerItem?
    @State private var photoFailed = false
    @State private var showingCamera = false
    @State private var cameraIssue: CameraPermission.Issue?
    @State private var confirmingSignOut = false
    @State private var account = AppleAccountManager.shared
    var save: (String, String, Data) -> Void

    init(name: String, bio: String, avatar: Data, save: @escaping (String, String, Data) -> Void) {
        _name = State(initialValue: name)
        _bio = State(initialValue: bio)
        _avatar = State(initialValue: avatar)
        self.save = save
    }

    var body: some View {
        Group {
            Form {
                Section("头像") {
                    HStack(spacing: 16) {
                        ProfileAvatar(data: avatar, name: name)
                        VStack(alignment: .leading, spacing: 10) {
                            PhotosPicker(selection: $selection, matching: .images) {
                                Label(selection == nil ? L("选择头像", "Choose Photo") : L("正在读取照片", "Loading Photo..."), systemImage: "photo")
                            }
                            .disabled(selection != nil)
                            Button {
                                CameraPermission.requestAndPresent(
                                    onReady: { showingCamera = true },
                                    onIssue: { cameraIssue = $0 }
                                )
                            } label: {
                                Label(L("现场拍摄头像", "Take Photo"), systemImage: "camera")
                            }
                            .disabled(selection != nil)
                            if !avatar.isEmpty {
                                Button("移除头像", role: .destructive) { avatar = Data() }
                                    .disabled(selection != nil)
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 5)
                }
                Section("个人资料") {
                    TextField("昵称", text: $name, prompt: Text("旅行者"))
                    TextField("个人简介（选填）", text: $bio, axis: .vertical)
                        .lineLimit(2...4)
                }
                Section {
                    if account.isSignedIn {
                        LabeledContent("登录状态") {
                            Text("已通过 Apple 登录")
                                .foregroundStyle(Palette.success)
                        }
                        if !account.email.isEmpty {
                            LabeledContent("Apple 邮箱", value: account.email)
                        }
                        Button {
                            account.syncToProfile(overwriteAvatarIfPresent: true)
                            let syncedName = (UserDefaults.standard.string(forKey: "profileName") ?? "").trimmed
                            let syncedAvatar = UserDefaults.standard.data(forKey: "profileAvatar") ?? Data()
                            if !syncedName.isEmpty { name = syncedName }
                            if !syncedAvatar.isEmpty { avatar = syncedAvatar }
                        } label: {
                            Label("从 Apple 账户重新同步姓名与头像", systemImage: "arrow.triangle.2.circlepath")
                        }
                        Button("退出 Apple 登录", role: .destructive) {
                            confirmingSignOut = true
                        }
                    } else {
                        SignInWithAppleButton(.signIn) { request in
                            request.requestedScopes = [.fullName, .email]
                        } onCompletion: { result in
                            Task { @MainActor in
                                account.handleAuthorization(result)
                                if account.isSignedIn {
                                    let syncedName = (UserDefaults.standard.string(forKey: "profileName") ?? "").trimmed
                                    let syncedAvatar = UserDefaults.standard.data(forKey: "profileAvatar") ?? Data()
                                    if !syncedName.isEmpty { name = syncedName }
                                    if !syncedAvatar.isEmpty { avatar = syncedAvatar }
                                }
                            }
                        }
                        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                        .frame(height: 44)
                        .clipShape(.capsule)
                    }
                } header: {
                    Text("Apple 账户")
                } footer: {
                    Text("由于 iOS 系统隐私限制，第三方 App 无法直接读取 Apple ID 头像；登录后会自动同步你的姓名并生成初始字母头像，上方可随时自行修改或拍摄替换。")
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background { TravelBackground() }
            .navigationTitle("个人资料")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        save(name.trimmed, bio.trimmed, avatar)
                        dismiss()
                    }
                    .disabled(selection != nil)
                }
            }
            .task(id: selection) {
                guard let selection else { return }
                let data = try? await selection.loadTransferable(type: Data.self)
                guard !Task.isCancelled else { return }
                if let data, let thumbnail = ImportedPhoto.optimizedData(data, maximumSize: 240, preserveDetail: false) {
                    avatar = thumbnail
                } else {
                    photoFailed = true
                }
                self.selection = nil
            }
            .alert("无法读取这张照片", isPresented: $photoFailed) {
                Button("好", role: .cancel) {}
            }
            .nativeCameraCapture(isPresented: $showingCamera, issue: $cameraIssue) { image in
                if let thumbnail = ImportedPhoto.optimizedData(image, maximumSize: 240, preserveDetail: false) {
                    avatar = thumbnail
                } else {
                    photoFailed = true
                }
            }
        }
        .alert("退出 Apple 登录？", isPresented: $confirmingSignOut) {
            Button("取消", role: .cancel) {}
            Button("退出登录", role: .destructive) {
                account.signOut()
            }
        } message: {
            Text("仅解除当前 Apple 账户登录状态，不会删除本地已设置的个人资料、行程或随记。")
        }
    }
}

