import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import Security
import SwiftUI
import UIKit

// MARK: - Server Config & Username Validation

enum VouserServerConfig {
    static let baseURL = URL(string: "http://16.162.118.36:8080")!
    static let maxDevicesPerUID = 3
}

enum UsernameValidator {
    static let maxLength = 8

    static func validate(_ raw: String) -> String? {
        let trimmed = raw.trimmed
        guard !trimmed.isEmpty else {
            return L("用户名不能为空。", "Username cannot be empty.")
        }
        guard trimmed.count <= maxLength else {
            return L("用户名最多 8 个字符（每个中文字计 1 个字符）。", "Username must be 8 characters or fewer.")
        }
        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            let isASCIIUpper = (0x41...0x5A).contains(v)
            let isASCIILower = (0x61...0x7A).contains(v)
            let isASCIIDigit = (0x30...0x39).contains(v)
            let isCJK = (0x4E00...0x9FFF).contains(v)
            if !(isASCIIUpper || isASCIILower || isASCIIDigit || isCJK) {
                return L("用户名仅能包含中文字、英文字母与数字，不能包含任何符号或空格。",
                         "Use only Chinese characters, English letters, and digits (no symbols or spaces).")
            }
        }
        return nil
    }

    static func randomDefaultUsername() -> String {
        let chars = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        let suffix = String((0..<5).map { _ in chars[Int.random(in: 0..<chars.count)] })
        return "旅行者\(suffix)"
    }

    static func currentCalendarMonth() -> String {
        let calendar = Calendar(identifier: .gregorian)
        let comps = calendar.dateComponents([.year, .month], from: .now)
        return String(format: "%04d-%02d", comps.year ?? 2026, comps.month ?? 1)
    }
}

// MARK: - Account & Device Models

enum AuthProviderKind: String, Codable, CaseIterable, Sendable {
    case apple
    case account

    var title: String {
        switch self {
        case .apple: L("Apple ID", "Apple ID")
        case .account: L("Vouser 账号", "Vouser Account")
        }
    }

    var icon: String {
        switch self {
        case .apple: "apple.logo"
        case .account: "person.crop.circle.fill"
        }
    }
}

struct LoggedInDevice: Codable, Identifiable, Equatable, Sendable {
    let deviceID: String
    let deviceName: String
    let deviceModel: String
    let osVersion: String
    let createdAt: String
    let lastActiveAt: String
    let isCurrent: Bool

    var id: String { deviceID }

    enum CodingKeys: String, CodingKey {
        case deviceID = "device_id"
        case deviceName = "device_name"
        case deviceModel = "device_model"
        case osVersion = "os_version"
        case createdAt = "created_at"
        case lastActiveAt = "last_active_at"
        case isCurrent = "is_current"
    }
}

struct VouserUserAccount: Codable, Equatable, Sendable {
    var uid: String
    var provider: String
    var username: String
    var bio: String
    var lastUsernameChangeMonth: String?
    var currentMonth: String
    var isMember: Bool
    var trialUsed: Bool
    var membershipExpiresAt: String?
    var maxDevices: Int
    var devices: [LoggedInDevice]

    var providerKind: AuthProviderKind {
        AuthProviderKind(rawValue: provider.lowercased()) ?? .account
    }

    var canEditUsernameThisMonth: Bool {
        let month = currentMonth.isEmpty ? UsernameValidator.currentCalendarMonth() : currentMonth
        return lastUsernameChangeMonth != month
    }

    enum CodingKeys: String, CodingKey {
        case uid, provider, username, bio, devices
        case lastUsernameChangeMonth = "last_username_change_month"
        case currentMonth = "current_month"
        case isMember = "is_member"
        case trialUsed = "trial_used"
        case membershipExpiresAt = "membership_expires_at"
        case maxDevices = "max_devices"
    }
}

struct DeviceLimitChallenge: Identifiable, Equatable {
    let id = UUID()
    let uid: String
    let maxDevices: Int
    let devices: [LoggedInDevice]
    let provider: String
    let providerUserID: String
    let account: String
    let password: String
    let identityToken: String
    let demoFallback: Bool
    let message: String
}

struct AuthServerCapabilities: Equatable, Sendable {
    var appleStrictVerify = false
}

enum AppleAuthOutcome: Equatable {
    case signedIn
    case canceled
    case needsDemoFallback(String)
    case failed(String)
}

// MARK: - Persistent Account, Device & Membership Store

@MainActor
@Observable
final class VouserAccountStore {
    static let shared = VouserAccountStore()

    private static let keychainService = "com.albertmc.vouser.auth.v1"
    private static let deviceIDAccount = "deviceID"
    private static let sessionTokenAccount = "sessionToken"
    private static let appleUserIDAccount = "appleRealUserID"
    private static let userDefaultsKey = "vouserCurrentUserV1"
    private static let initialLoginDoneKey = "vouserHasCompletedInitialLoginV1"
    private static let localRegistryKey = "vouserLocalAccountRegistryV1"

    private(set) var deviceID: String
    private(set) var sessionToken: String
    private(set) var appleRealUserID: String
    private(set) var currentUser: VouserUserAccount?
    private(set) var hasCompletedInitialLogin: Bool
    private(set) var serverCapabilities = AuthServerCapabilities()
    private(set) var isBusy = false
    private(set) var usingOfflineFallback = false

    var authError: String?
    var pendingDeviceLimit: DeviceLimitChallenge?
    var showingMembershipPromo = false
    var showingAuthSheet = false
    var membershipGateReason: String?

    var isAuthenticated: Bool { currentUser != nil && !sessionToken.isEmpty }
    var isMember: Bool { currentUser?.isMember == true }
    var uid: String { currentUser?.uid ?? "" }

    private let urlSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 10
        cfg.httpShouldSetCookies = false
        return URLSession(configuration: cfg)
    }()

    private init() {
        let savedDevice = Self.readKeychain(Self.deviceIDAccount)
        if savedDevice.isEmpty {
            let generated = UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
            _ = Self.writeKeychain(generated, account: Self.deviceIDAccount)
            deviceID = generated
        } else {
            deviceID = savedDevice
        }
        sessionToken = Self.readKeychain(Self.sessionTokenAccount)
        appleRealUserID = Self.readKeychain(Self.appleUserIDAccount)
        hasCompletedInitialLogin = UserDefaults.standard.bool(forKey: Self.initialLoginDoneKey)
        if let data = UserDefaults.standard.data(forKey: Self.userDefaultsKey),
           let decoded = try? JSONDecoder().decode(VouserUserAccount.self, from: data) {
            currentUser = decoded
        }
        syncProfileDefaults()
    }

    // MARK: Membership Feature Gates

    func canCreateTrip(currentTotalCount: Int) -> Bool {
        isMember || currentTotalCount < 2
    }

    func canCreateLedgerBook(currentTotalCount: Int) -> Bool {
        isMember || currentTotalCount < 1
    }

    func canUseTheme(_ theme: AppTheme) -> Bool {
        isMember || theme == .indigo
    }

    func canUseAppIcon(_ iconName: String) -> Bool {
        isMember || iconName == "AppIcon"
    }

    var canUseVouserMapConfig: Bool { isMember }
    var canUseICloudSync: Bool { isMember }

    func presentMembershipGate(_ reason: String? = nil) {
        membershipGateReason = reason
        showingMembershipPromo = true
    }

    func enforceNonMemberDefaults() {
        guard !isMember else { return }
        if ThemeManager.shared.current != .indigo {
            ThemeManager.shared.select(.indigo)
        }
        MapProviderSettings.shared.enforceAppleOnlyForNonMember()
        if ICloudSyncManager.shared.isAutoSyncEnabled {
            ICloudSyncManager.shared.setAutoSyncEnabled(false)
        }
    }

    // MARK: Auth Flows (Native Apple ID Sign In / Account Login / Register)

    func loadAuthConfig() async {
        do {
            let (status, json) = try await get(path: "/api/v1/auth/config", auth: false)
            guard status == 200 else { return }
            serverCapabilities = AuthServerCapabilities(
                appleStrictVerify: (json["apple_strict_verify"] as? Bool) ?? false
            )
        } catch {
            // Keep default capabilities when offline
        }
    }

    func generateAppleNonce() -> (raw: String, sha256: String) {
        let raw = UUID().uuidString.replacingOccurrences(of: "-", with: "") + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let digest = SHA256.hash(data: Data(raw.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return (raw, hex)
    }

    func handleAppleAuthorization(_ result: Result<ASAuthorization, Error>) async -> AppleAuthOutcome {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                return .failed(L("未能读取 Apple 授权凭据。", "Couldn't read Apple ID credential."))
            }
            let appleID = credential.user.trimmed
            guard !appleID.isEmpty else {
                return .failed(L("Apple 用户标识为空。", "Apple user ID is empty."))
            }
            let jwt = credential.identityToken.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            appleRealUserID = appleID
            _ = Self.writeKeychain(appleID, account: Self.appleUserIDAccount)
            let ok = await signIn(
                provider: "apple",
                providerUserID: appleID,
                identityToken: jwt,
                demoFallback: false
            )
            if ok { return .signedIn }
            if pendingDeviceLimit != nil { return .canceled }
            return .failed(authError ?? L("Apple 登录失败，请重试。", "Apple Sign In failed."))

        case .failure(let error):
            if let asError = error as? ASAuthorizationError {
                switch asError.code {
                case .canceled:
                    return .canceled
                case .unknown, .failed, .invalidResponse, .notInteractive, .notHandled:
                    return .needsDemoFallback(
                        L("当前安装包未附带有效的 Sign in with Apple 签名权限（未签名 IPA 常见现象）。你可以改用已开启 Apple 登录能力的证书重签，或点击下方使用演示 Apple 登录体验完整功能。",
                          "Real Sign in with Apple requires signing this IPA with an Apple Sign In provisioning profile. You can continue with Demo Apple Sign In for previewing.")
                    )
                default:
                    return .failed(asError.localizedDescription)
                }
            }
            return .failed(error.localizedDescription)
        }
    }

    func signIn(provider: String, account: String = "", password: String = "",
                providerUserID: String = "", identityToken: String = "",
                demoFallback: Bool = false, kickDeviceID: String? = nil) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        authError = nil
        defer { isBusy = false }

        let trimmedAccount = account.trimmed
        let trimmedPassword = password.trimmed
        if (provider == "account" || provider == "register") && trimmedAccount.isEmpty {
            authError = L("请输入账号或邮箱。", "Please enter an account or email.")
            return false
        }
        if provider == "register" && trimmedPassword.count < 4 {
            authError = L("请设置至少 4 位登录密码。", "Please choose a password of at least 4 characters.")
            return false
        }

        let resolvedProviderUserID: String = {
            if !providerUserID.trimmed.isEmpty { return providerUserID.trimmed }
            if provider == "apple" { return "apple-\(deviceID.prefix(8))" }
            return trimmedAccount.lowercased()
        }()

        var payload: [String: Any] = [
            "provider": provider,
            "provider_user_id": resolvedProviderUserID,
            "account": trimmedAccount,
            "password": trimmedPassword,
            "demo_fallback": demoFallback,
            "device_id": deviceID,
            "device_name": UIDevice.current.name,
            "device_model": UIDevice.current.model,
            "os_version": "iOS \(UIDevice.current.systemVersion)"
        ]
        if !identityToken.isEmpty {
            payload["identity_token"] = identityToken
        }
        if let kickDeviceID, !kickDeviceID.isEmpty {
            payload["kick_device_id"] = kickDeviceID
        }

        do {
            let (status, json) = try await post(path: "/api/v1/auth/login", body: payload, auth: false)
            usingOfflineFallback = false
            return handleAuthResponse(
                status: status,
                json: json,
                provider: provider,
                providerUserID: resolvedProviderUserID,
                account: trimmedAccount,
                password: trimmedPassword,
                identityToken: identityToken,
                demoFallback: demoFallback
            )
        } catch {
            // Server unreachable -> seamless local fallback so UID, 3-device limit & unique usernames remain functional
            usingOfflineFallback = true
            DeveloperLog.shared.record("账户", "服务器暂不可达，已切换本机离线账户引擎")
            return localSignInFallback(
                provider: provider,
                providerUserID: resolvedProviderUserID,
                account: trimmedAccount,
                password: trimmedPassword,
                kickDeviceID: kickDeviceID
            )
        }
    }

    func refreshSession() async {
        guard isAuthenticated else { return }
        if currentUser?.providerKind == .apple, !appleRealUserID.isEmpty {
            let state = await withCheckedContinuation { continuation in
                ASAuthorizationAppleIDProvider().getCredentialState(forUserID: appleRealUserID) { state, _ in
                    continuation.resume(returning: state)
                }
            }
            if state == .revoked {
                signOutLocal(clearInitialGate: false)
                authError = L("你已在系统设置中撤销 Apple 登录授权，请重新登录。", "Apple Sign In was revoked in iOS Settings. Please sign in again.")
                DeveloperLog.shared.record("账户", "检测到系统已撤销 Apple ID 授权")
                return
            }
        }
        do {
            let (status, json) = try await get(path: "/api/v1/user/me", auth: true)
            usingOfflineFallback = false
            if status == 401 {
                signOutLocal(clearInitialGate: false)
                authError = L("当前设备已被其他设备踢出，请重新登录。", "This device was signed out remotely. Please sign in again.")
                DeveloperLog.shared.record("账户", "当前设备会话已被远端踢出")
                return
            }
            if status == 200, let user = decodeUser(from: json["user"]) {
                applyUser(user, token: sessionToken)
                enforceNonMemberDefaults()
            }
        } catch {
            // Offline: keep cached session cleanly
        }
    }

    func updateProfile(username: String, bio: String) async -> String? {
        guard let current = currentUser, isAuthenticated else {
            return L("未登录无法修改个人资料。", "Sign in to edit your profile.")
        }
        let cleanName = username.trimmed
        let cleanBio = bio.trimmed
        if cleanName != current.username {
            if let validationError = UsernameValidator.validate(cleanName) {
                return validationError
            }
            if !current.canEditUsernameThisMonth {
                return L("用户名每个自然月仅可修改一次，请下个月再试。", "Username can only be changed once per calendar month.")
            }
        }

        isBusy = true
        defer { isBusy = false }

        do {
            let (status, json) = try await post(
                path: "/api/v1/user/profile",
                body: ["username": cleanName, "bio": cleanBio],
                auth: true
            )
            usingOfflineFallback = false
            if status == 200, let updated = decodeUser(from: json["user"]) {
                applyUser(updated, token: sessionToken)
                DeveloperLog.shared.record("账户", "个人资料已同步保存")
                return nil
            }
            return (json["message"] as? String) ?? L("未能保存个人资料，请重试。", "Couldn't save profile.")
        } catch {
            usingOfflineFallback = true
            return localUpdateProfileFallback(username: cleanName, bio: cleanBio)
        }
    }

    func kickDevice(_ targetDeviceID: String) async -> String? {
        guard isAuthenticated else { return L("请先登录。", "Please sign in first.") }
        isBusy = true
        defer { isBusy = false }

        do {
            let (status, json) = try await post(
                path: "/api/v1/user/devices/kick",
                body: ["device_id": targetDeviceID],
                auth: true
            )
            usingOfflineFallback = false
            if status == 200, let updated = decodeUser(from: json["user"]) {
                if targetDeviceID == deviceID {
                    signOutLocal(clearInitialGate: false)
                } else {
                    applyUser(updated, token: sessionToken)
                }
                DeveloperLog.shared.record("账户", "已踢出设备 \(targetDeviceID.prefix(8))")
                return nil
            }
            return (json["message"] as? String) ?? L("踢出设备失败。", "Couldn't remove device.")
        } catch {
            usingOfflineFallback = true
            return localKickDeviceFallback(targetDeviceID)
        }
    }

    func activateMembership(days: Int = 3) async {
        guard isAuthenticated else {
            showingAuthSheet = true
            return
        }
        isBusy = true
        defer { isBusy = false }

        do {
            let (status, json) = try await post(
                path: "/api/v1/user/membership/activate",
                body: ["days": days],
                auth: true
            )
            usingOfflineFallback = false
            if status == 200, let updated = decodeUser(from: json["user"]) {
                applyUser(updated, token: sessionToken)
                showingMembershipPromo = false
                membershipGateReason = nil
                DeveloperLog.shared.record("会员", "Vouser Pro 会员已激活（试用 \(days) 天）")
                return
            }
        } catch {
            usingOfflineFallback = true
        }
        localActivateMembershipFallback(days: days)
        showingMembershipPromo = false
        membershipGateReason = nil
    }

    func signOut() async {
        if isAuthenticated {
            _ = try? await post(path: "/api/v1/auth/logout", body: [:], auth: true)
        }
        localLogoutFallback()
        signOutLocal(clearInitialGate: false)
        DeveloperLog.shared.record("账户", "已退出当前账号，切换至游客态")
    }

    private func signOutLocal(clearInitialGate: Bool) {
        currentUser = nil
        sessionToken = ""
        appleRealUserID = ""
        _ = Self.writeKeychain("", account: Self.sessionTokenAccount)
        _ = Self.writeKeychain("", account: Self.appleUserIDAccount)
        UserDefaults.standard.removeObject(forKey: Self.userDefaultsKey)
        if clearInitialGate {
            hasCompletedInitialLogin = false
            UserDefaults.standard.set(false, forKey: Self.initialLoginDoneKey)
        }
        enforceNonMemberDefaults()
    }

    // MARK: Network Helpers

    private func get(path: String, auth: Bool) async throws -> (Int, [String: Any]) {
        var req = URLRequest(url: VouserServerConfig.baseURL.appendingPathComponent(path))
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if auth && !sessionToken.isEmpty {
            req.setValue("Bearer \(sessionToken)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await urlSession.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return (code, obj)
    }

    private func post(path: String, body: [String: Any], auth: Bool) async throws -> (Int, [String: Any]) {
        var req = URLRequest(url: VouserServerConfig.baseURL.appendingPathComponent(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if auth && !sessionToken.isEmpty {
            req.setValue("Bearer \(sessionToken)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await urlSession.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return (code, obj)
    }

    private func decodeUser(from raw: Any?) -> VouserUserAccount? {
        guard let raw, JSONSerialization.isValidJSONObject(raw),
              let data = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
        return try? JSONDecoder().decode(VouserUserAccount.self, from: data)
    }

    private func decodeDevices(from raw: Any?) -> [LoggedInDevice] {
        guard let raw, JSONSerialization.isValidJSONObject(raw),
              let data = try? JSONSerialization.data(withJSONObject: raw) else { return [] }
        return (try? JSONDecoder().decode([LoggedInDevice].self, from: data)) ?? []
    }

    private func handleAuthResponse(status: Int, json: [String: Any], provider: String,
                                    providerUserID: String, account: String, password: String,
                                    identityToken: String = "", demoFallback: Bool = false) -> Bool {
        if status == 409 && (json["error"] as? String) == "device_limit_reached" {
            let devices = decodeDevices(from: json["devices"])
            pendingDeviceLimit = DeviceLimitChallenge(
                uid: (json["uid"] as? String) ?? "",
                maxDevices: (json["max_devices"] as? Int) ?? VouserServerConfig.maxDevicesPerUID,
                devices: devices,
                provider: provider,
                providerUserID: providerUserID,
                account: account,
                password: password,
                identityToken: identityToken,
                demoFallback: demoFallback,
                message: (json["message"] as? String) ?? L("已达到 3 台设备上限，请选择踢出一部设备。", "Device limit reached (3). Select a device to remove.")
            )
            return false
        }

        guard status == 200, let token = json["token"] as? String,
              let user = decodeUser(from: json["user"]) else {
            authError = (json["message"] as? String) ?? L("登录失败，请重试。", "Sign-in failed. Please try again.")
            return false
        }

        completeLogin(user: user, token: token)
        return true
    }

    private func completeLogin(user: VouserUserAccount, token: String) {
        pendingDeviceLimit = nil
        showingAuthSheet = false
        applyUser(user, token: token)
        hasCompletedInitialLogin = true
        UserDefaults.standard.set(true, forKey: Self.initialLoginDoneKey)
        enforceNonMemberDefaults()
        if !user.isMember {
            membershipGateReason = nil
            showingMembershipPromo = true
        }
        DeveloperLog.shared.record("账户", "登录成功 UID \(user.uid) · \(user.providerKind.title)")
    }

    private func applyUser(_ user: VouserUserAccount, token: String) {
        currentUser = user
        sessionToken = token
        _ = Self.writeKeychain(token, account: Self.sessionTokenAccount)
        if let data = try? JSONEncoder().encode(user) {
            UserDefaults.standard.set(data, forKey: Self.userDefaultsKey)
        }
        syncProfileDefaults()
    }

    private func syncProfileDefaults() {
        guard let user = currentUser else { return }
        UserDefaults.standard.set(user.username, forKey: "profileName")
        UserDefaults.standard.set(user.bio, forKey: "profileBio")
    }

    // MARK: Offline Fallback Registry (enforces UID, unique username, 1x/month & 3-device rules locally too)

    private struct LocalRegistry: Codable {
        var usersByKey: [String: VouserUserAccount] = [:]
        var passwordsByKey: [String: String] = [:]
    }

    private func loadLocalRegistry() -> LocalRegistry {
        guard let data = UserDefaults.standard.data(forKey: Self.localRegistryKey),
              let reg = try? JSONDecoder().decode(LocalRegistry.self, from: data) else {
            return LocalRegistry()
        }
        return reg
    }

    private func saveLocalRegistry(_ reg: LocalRegistry) {
        if let data = try? JSONEncoder().encode(reg) {
            UserDefaults.standard.set(data, forKey: Self.localRegistryKey)
        }
    }

    private func localSignInFallback(provider: String, providerUserID: String,
                                     account: String, password: String, kickDeviceID: String?) -> Bool {
        var reg = loadLocalRegistry()
        let key = (provider == "apple")
            ? "apple:\(providerUserID)"
            : "account:\(account.lowercased())"

        let nowISO = ISO8601DateFormatter().string(from: .now)
        var user: VouserUserAccount

        if provider == "register", reg.usersByKey[key] != nil {
            authError = L("该账号已注册，请直接登录。", "This account already exists. Please sign in.")
            return false
        }

        if let existing = reg.usersByKey[key] {
            if provider == "account", let expectedPW = reg.passwordsByKey[key], !expectedPW.isEmpty,
               !password.isEmpty, expectedPW != password {
                authError = L("账号或密码不正确。", "Incorrect account or password.")
                return false
            }
            user = existing
        } else {
            let existingUIDs = Set(reg.usersByKey.values.map(\.uid))
            var newUID = String(Int.random(in: 10_000_000...99_999_999))
            while existingUIDs.contains(newUID) {
                newUID = String(Int.random(in: 10_000_000...99_999_999))
            }
            let existingNames = Set(reg.usersByKey.values.map { $0.username.lowercased() })
            var newName = UsernameValidator.randomDefaultUsername()
            while existingNames.contains(newName.lowercased()) {
                newName = UsernameValidator.randomDefaultUsername()
            }
            user = VouserUserAccount(
                uid: newUID,
                provider: provider == "register" ? "account" : provider,
                username: newName,
                bio: "",
                lastUsernameChangeMonth: nil,
                currentMonth: UsernameValidator.currentCalendarMonth(),
                isMember: false,
                trialUsed: false,
                membershipExpiresAt: nil,
                maxDevices: VouserServerConfig.maxDevicesPerUID,
                devices: []
            )
            if !password.isEmpty { reg.passwordsByKey[key] = password }
        }

        var devices = user.devices.map {
            LoggedInDevice(deviceID: $0.deviceID, deviceName: $0.deviceName, deviceModel: $0.deviceModel,
                           osVersion: $0.osVersion, createdAt: $0.createdAt, lastActiveAt: $0.lastActiveAt,
                           isCurrent: $0.deviceID == deviceID)
        }

        if !devices.contains(where: { $0.deviceID == deviceID }) {
            if devices.count >= VouserServerConfig.maxDevicesPerUID {
                if let kickDeviceID {
                    devices.removeAll { $0.deviceID == kickDeviceID }
                } else {
                    pendingDeviceLimit = DeviceLimitChallenge(
                        uid: user.uid,
                        maxDevices: VouserServerConfig.maxDevicesPerUID,
                        devices: devices,
                        provider: provider,
                        providerUserID: providerUserID,
                        account: account,
                        password: password,
                        identityToken: "",
                        demoFallback: true,
                        message: L("同一 UID 最多同时登录 3 台设备，请先踢出一部已登录设备。",
                                   "Max 3 devices per UID. Remove one device to continue.")
                    )
                    return false
                }
            }
            devices.insert(
                LoggedInDevice(
                    deviceID: deviceID,
                    deviceName: UIDevice.current.name,
                    deviceModel: UIDevice.current.model,
                    osVersion: "iOS \(UIDevice.current.systemVersion)",
                    createdAt: nowISO,
                    lastActiveAt: nowISO,
                    isCurrent: true
                ),
                at: 0
            )
        }
        user.devices = devices
        user.currentMonth = UsernameValidator.currentCalendarMonth()
        reg.usersByKey[key] = user
        saveLocalRegistry(reg)

        let localToken = "local-\(user.uid)-\(deviceID.prefix(8))"
        completeLogin(user: user, token: localToken)
        return true
    }

    private func localUpdateProfileFallback(username: String, bio: String) -> String? {
        guard var user = currentUser else { return L("请先登录。", "Please sign in.") }
        var reg = loadLocalRegistry()
        let month = UsernameValidator.currentCalendarMonth()
        if username != user.username {
            if user.lastUsernameChangeMonth == month {
                return L("用户名每个自然月仅可修改一次，请下个月再试。", "Username can only be changed once per calendar month.")
            }
            let clash = reg.usersByKey.values.contains { $0.uid != user.uid && $0.username.caseInsensitiveCompare(username) == .orderedSame }
            if clash {
                return L("该用户名已被其他用户占用，请更换一个。", "That username is already taken.")
            }
            user.username = username
            user.lastUsernameChangeMonth = month
        }
        user.bio = bio
        user.currentMonth = month
        for (k, v) in reg.usersByKey where v.uid == user.uid {
            reg.usersByKey[k] = user
        }
        saveLocalRegistry(reg)
        applyUser(user, token: sessionToken)
        return nil
    }

    private func localKickDeviceFallback(_ targetDeviceID: String) -> String? {
        guard var user = currentUser else { return L("请先登录。", "Please sign in.") }
        user.devices.removeAll { $0.deviceID == targetDeviceID }
        var reg = loadLocalRegistry()
        for (k, v) in reg.usersByKey where v.uid == user.uid {
            reg.usersByKey[k] = user
        }
        saveLocalRegistry(reg)
        if targetDeviceID == deviceID {
            signOutLocal(clearInitialGate: false)
        } else {
            applyUser(user, token: sessionToken)
        }
        return nil
    }

    private func localActivateMembershipFallback(days: Int) {
        guard var user = currentUser else { return }
        user.isMember = true
        user.trialUsed = true
        user.membershipExpiresAt = ISO8601DateFormatter().string(from: Date.now.addingTimeInterval(Double(days) * 86_400))
        var reg = loadLocalRegistry()
        for (k, v) in reg.usersByKey where v.uid == user.uid {
            reg.usersByKey[k] = user
        }
        saveLocalRegistry(reg)
        applyUser(user, token: sessionToken)
    }

    private func localLogoutFallback() {
        guard var user = currentUser else { return }
        user.devices.removeAll { $0.deviceID == deviceID }
        var reg = loadLocalRegistry()
        for (k, v) in reg.usersByKey where v.uid == user.uid {
            reg.usersByKey[k] = user
        }
        saveLocalRegistry(reg)
    }

    // MARK: Keychain

    private static func keychainQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
    }

    private static func readKeychain(_ account: String) -> String {
        var req = keychainQuery(account)
        req[kSecReturnData as String] = true
        req[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(req as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data,
              let str = String(data: data, encoding: .utf8) else { return "" }
        return str
    }

    private static func writeKeychain(_ value: String, account: String) -> Bool {
        let req = keychainQuery(account)
        if value.isEmpty {
            let status = SecItemDelete(req as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(value.utf8)
        let updated = SecItemUpdate(req as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }
        var item = req
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

// MARK: - Auth Gate (Login / Register / Native Apple ID + Device Limit Kick)

struct AuthGateView: View {
    var allowsDismiss: Bool = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var store = VouserAccountStore.shared
    @State private var isRegisterMode = false
    @State private var accountInput = ""
    @State private var passwordInput = ""
    @State private var confirmPasswordInput = ""
    @State private var localValidationError: String?
    @State private var appleFallbackMessage: String?

    var body: some View {
        let _ = LanguageManager.shared.current
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    heroHeader
                    modeToggle
                    accountFormCard
                    quickDivider
                    providerButtons
                }
                .padding(.horizontal, 22)
                .padding(.top, allowsDismiss ? 10 : 28)
                .padding(.bottom, 34)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
            .background { TravelBackground() }
            .task { await store.loadAuthConfig() }
            .toolbar {
                if allowsDismiss {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                    }
                }
            }
            .alert("Apple 登录需要签名能力", isPresented: Binding(
                get: { appleFallbackMessage != nil },
                set: { if !$0 { appleFallbackMessage = nil } }
            )) {
                Button("取消", role: .cancel) { appleFallbackMessage = nil }
                Button("使用演示 Apple 登录") {
                    appleFallbackMessage = nil
                    Task {
                        let ok = await store.signIn(provider: "apple", demoFallback: true)
                        if ok && allowsDismiss { dismiss() }
                    }
                }
            } message: {
                Text(appleFallbackMessage ?? "")
            }
            .sheet(item: $store.pendingDeviceLimit) { challenge in
                DeviceLimitKickSheet(challenge: challenge) { kickedDeviceID in
                    Task {
                        let ok = await store.signIn(
                            provider: challenge.provider,
                            account: challenge.account,
                            password: challenge.password,
                            providerUserID: challenge.providerUserID,
                            identityToken: challenge.identityToken,
                            demoFallback: challenge.demoFallback,
                            kickDeviceID: kickedDeviceID
                        )
                        if ok && allowsDismiss { dismiss() }
                    }
                }
            }
        }
    }

    private var heroHeader: some View {
        VStack(spacing: 10) {
            Image("VouserBrand")
                .resizable()
                .scaledToFit()
                .frame(width: 68, height: 68)
                .clipShape(.rect(cornerRadius: 18, style: .continuous))
                .accessibilityHidden(true)
            Text(isRegisterMode ? L("创建 Vouser 账号", "Create Vouser Account") : L("欢迎来到 Vouser", "Welcome to Vouser"))
                .font(.title.bold())
                .foregroundStyle(Palette.ink)
        }
        .padding(.top, 8)
    }

    private var modeToggle: some View {
        HStack(spacing: 4) {
            modePill(title: L("登录", "Sign In"), active: !isRegisterMode) {
                withAnimation(.snappy(duration: 0.22)) {
                    isRegisterMode = false
                    localValidationError = nil
                    store.authError = nil
                }
            }
            modePill(title: L("注册新账号", "Register"), active: isRegisterMode) {
                withAnimation(.snappy(duration: 0.22)) {
                    isRegisterMode = true
                    localValidationError = nil
                    store.authError = nil
                }
            }
        }
        .padding(4)
        .glassEffect(.regular, in: .capsule)
    }

    private func modePill(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(active ? .white : Palette.muted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(active ? Palette.buttonFill : Color.clear, in: .capsule)
        }
        .buttonStyle(.plain)
    }

    private var accountFormCard: some View {
        VStack(spacing: 12) {
            FloatingLabelField(
                title: L("邮箱或账号", "Email or Account"),
                text: $accountInput,
                keyboard: .emailAddress,
                autocapitalization: .never,
                disableAutocorrection: true,
                submitLabel: .next
            )
            FloatingLabelField(
                title: L("密码", "Password"),
                text: $passwordInput,
                isSecure: true,
                autocapitalization: .never,
                disableAutocorrection: true,
                submitLabel: isRegisterMode ? .next : .go,
                onSubmit: { if !isRegisterMode { submitAccountAuth() } }
            )
            if isRegisterMode {
                FloatingLabelField(
                    title: L("确认密码", "Confirm Password"),
                    text: $confirmPasswordInput,
                    isSecure: true,
                    autocapitalization: .never,
                    disableAutocorrection: true,
                    submitLabel: .go,
                    onSubmit: submitAccountAuth
                )
            }

            if let message = localValidationError ?? store.authError {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Palette.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }

            Button {
                submitAccountAuth()
            } label: {
                HStack(spacing: 8) {
                    if store.isBusy { ProgressView().tint(.white) }
                    Text(isRegisterMode ? L("注册并登录", "Register & Sign In") : L("登录并继续", "Sign In"))
                        .font(.headline)
                        .foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
            }
            .buttonStyle(.glassProminent)
            .tint(Palette.buttonFill)
            .disabled(store.isBusy)
        }
        .padding(16)
        .travelPanel(radius: 24)
    }

    private var quickDivider: some View {
        HStack(spacing: 12) {
            Rectangle().fill(Palette.edge).frame(height: 0.7)
            Text("快捷登录")
                .font(.caption.weight(.medium))
                .foregroundStyle(Palette.muted)
            Rectangle().fill(Palette.edge).frame(height: 0.7)
        }
        .padding(.horizontal, 6)
    }

    private var providerButtons: some View {
        SignInWithAppleButton(.signIn) { request in
            let nonce = store.generateAppleNonce()
            request.requestedScopes = [.fullName, .email]
            request.nonce = nonce.sha256
        } onCompletion: { result in
            Task { @MainActor in
                let outcome = await store.handleAppleAuthorization(result)
                switch outcome {
                case .signedIn:
                    if allowsDismiss { dismiss() }
                case .canceled:
                    break
                case .needsDemoFallback(let msg):
                    appleFallbackMessage = msg
                case .failed(let msg):
                    localValidationError = msg
                }
            }
        }
        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
        .frame(height: 50)
        .clipShape(.capsule)
        .disabled(store.isBusy)
    }

    private func submitAccountAuth() {
        localValidationError = nil
        if isRegisterMode {
            guard !accountInput.trimmed.isEmpty else {
                localValidationError = L("请输入注册账号或邮箱。", "Enter an account or email to register.")
                return
            }
            guard passwordInput.trimmed.count >= 4 else {
                localValidationError = L("密码至少需要 4 位。", "Password must be at least 4 characters.")
                return
            }
            guard passwordInput == confirmPasswordInput else {
                localValidationError = L("两次输入的密码不一致。", "Passwords do not match.")
                return
            }
        }
        Task {
            let ok = await store.signIn(
                provider: isRegisterMode ? "register" : "account",
                account: accountInput,
                password: passwordInput
            )
            if ok && allowsDismiss { dismiss() }
        }
    }
}

// MARK: - 3-Device Limit Kick Sheet

private struct DeviceLimitKickSheet: View {
    let challenge: DeviceLimitChallenge
    var onKickAndContinue: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("已达 3 台设备上限", systemImage: "iphone.gen3.radiowaves.left.and.right")
                            .font(.headline)
                            .foregroundStyle(Palette.amber)
                        Text(challenge.message)
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                    }
                    .padding(.vertical, 4)
                }
                Section("选择要踢出的设备（UID \(challenge.uid)）") {
                    ForEach(challenge.devices) { device in
                        HStack(spacing: 12) {
                            Image(systemName: device.deviceModel.lowercased().contains("ipad") ? "ipad" : "iphone")
                                .font(.title3)
                                .foregroundStyle(Palette.accent)
                                .frame(width: 34, height: 34)
                                .background(Palette.accent.opacity(0.12), in: .rect(cornerRadius: 10))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(device.deviceName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Palette.ink)
                                Text("\(device.deviceModel) · \(device.osVersion)")
                                    .font(.caption)
                                    .foregroundStyle(Palette.muted)
                            }
                            Spacer()
                            Button("踢出并登录", role: .destructive) {
                                onKickAndContinue(device.deviceID)
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.glass)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { TravelBackground() }
            .navigationTitle("设备数量上限")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Vouser Pro Membership Promo Sheet

struct MembershipPromoSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var account = VouserAccountStore.shared

    private let benefits: [(icon: String, color: Color, title: String, subtitle: String)] = [
        ("map.fill", Palette.accent,
         "Vouser 专属地图配置",
         "解锁内置高德、TomTom 与 HERE 精准公交路线"),
        ("suitcase.rolling.fill", Palette.aqua,
         "无限旅行卡片与账本",
         "解除 2 张旅行卡片与 1 本账本限制，含未来账本协作"),
        ("icloud.and.arrow.up.fill", Palette.success,
         "iCloud 自动同步与恢复",
         "每次启动自动同步旅程与账本，随时云端恢复"),
        ("paintbrush.fill", Palette.violet,
         "全部主题色与 App 图标",
         "解锁全部 6 套主题配色与深夜、石墨 App 图标")
    ]

    var body: some View {
        let _ = LanguageManager.shared.current
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "crown.fill")
                            Text("三天免费试用")
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Palette.amber)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Palette.amber.opacity(0.14), in: .capsule)

                        Text("升级 Vouser Pro")
                            .font(.title.bold())
                            .foregroundStyle(Palette.ink)

                        if let reason = account.membershipGateReason, !reason.isEmpty {
                            Text(reason)
                                .font(.subheadline)
                                .foregroundStyle(Palette.accent)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(.top, 8)

                    VStack(spacing: 14) {
                        ForEach(Array(benefits.enumerated()), id: \.offset) { _, perk in
                            HStack(spacing: 13) {
                                Image(systemName: perk.icon)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(perk.color)
                                    .frame(width: 38, height: 38)
                                    .background(perk.color.opacity(0.14), in: .rect(cornerRadius: 12))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(LocalizedStringKey(perk.title))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Palette.ink)
                                    Text(LocalizedStringKey(perk.subtitle))
                                        .font(.caption)
                                        .foregroundStyle(Palette.muted)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(18)
                    .travelPanel(radius: 24)

                    VStack(spacing: 10) {
                        Button {
                            Task { await account.activateMembership(days: 3) }
                        } label: {
                            HStack(spacing: 8) {
                                if account.isBusy { ProgressView().tint(.white) }
                                Text(account.isMember ? L("已是 Vouser Pro 会员", "Vouser Pro Active") : L("开启 3 天免费试用", "Start 3-Day Free Trial"))
                                    .font(.headline)
                                    .foregroundStyle(.white)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(Palette.buttonFill)
                        .disabled(account.isBusy || account.isMember)

                        Button("暂不开通") {
                            account.membershipGateReason = nil
                            dismiss()
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Palette.muted)
                        .padding(.vertical, 6)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .background { TravelBackground() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") {
                        account.membershipGateReason = nil
                        dismiss()
                    }
                    .labelStyle(.iconOnly)
                }
            }
        }
    }
}

// MARK: - iCloud Data Sync & Recovery (Members-Only)

struct VouserCloudSnapshot: Codable {
    var version: Int = 1
    var updatedAt: Date
    var uid: String
    var trips: [Trip]
    var ledgerBooks: [TravelLedgerBook]
    var profileName: String
    var profileBio: String
}

@MainActor
@Observable
final class ICloudSyncManager {
    static let shared = ICloudSyncManager()

    private static let enabledKey = "vouserICloudAutoSyncEnabledV1"
    private static let lastSyncedKey = "vouserICloudLastSyncedAtV1"
    private static let snapshotFileName = "vouser-icloud-snapshot-v1.json"

    private(set) var isAutoSyncEnabled: Bool
    private(set) var lastSyncedAt: Date?
    private(set) var isSyncing = false
    private(set) var statusMessage: String?
    private(set) var hasActiveICloudContainer = false

    private init() {
        isAutoSyncEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        lastSyncedAt = UserDefaults.standard.object(forKey: Self.lastSyncedKey) as? Date
        hasActiveICloudContainer = FileManager.default.ubiquityIdentityToken != nil
    }

    func setAutoSyncEnabled(_ enabled: Bool) {
        if enabled && !VouserAccountStore.shared.isMember {
            VouserAccountStore.shared.presentMembershipGate(L("iCloud 自动同步为会员专属功能。", "iCloud Auto-Sync requires Vouser Pro."))
            return
        }
        isAutoSyncEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        DeveloperLog.shared.record("同步", enabled ? "已开启 iCloud 启动自动同步" : "已关闭 iCloud 自动同步")
    }

    func syncOnLaunchIfEnabled(tripStore: TripStore) async {
        guard VouserAccountStore.shared.isMember, isAutoSyncEnabled else { return }
        await syncNow(tripStore: tripStore)
    }

    func syncNow(tripStore: TripStore) async {
        guard VouserAccountStore.shared.isMember else {
            VouserAccountStore.shared.presentMembershipGate(L("iCloud 数据同步为会员专属功能。", "iCloud Sync requires Vouser Pro."))
            return
        }
        guard !isSyncing else { return }
        isSyncing = true
        statusMessage = nil
        defer { isSyncing = false }

        let snapshot = VouserCloudSnapshot(
            updatedAt: .now,
            uid: VouserAccountStore.shared.uid,
            trips: tripStore.trips,
            ledgerBooks: TravelLedgerStore.shared.books,
            profileName: UserDefaults.standard.string(forKey: "profileName") ?? "",
            profileBio: UserDefaults.standard.string(forKey: "profileBio") ?? ""
        )

        do {
            let encoder = JSONEncoder()
            let data = try encoder.encode(snapshot)
            let cloudURL = resolvedSnapshotURL()
            try FileManager.default.createDirectory(at: cloudURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: cloudURL, options: .atomic)

            // Also record lightweight metadata in NSUbiquitousKeyValueStore
            let kvs = NSUbiquitousKeyValueStore.default
            kvs.set(snapshot.updatedAt.timeIntervalSince1970, forKey: "vouserLastSyncTimestamp")
            kvs.set(snapshot.trips.count, forKey: "vouserLastSyncTripCount")
            kvs.synchronize()

            lastSyncedAt = snapshot.updatedAt
            UserDefaults.standard.set(snapshot.updatedAt, forKey: Self.lastSyncedKey)
            hasActiveICloudContainer = (FileManager.default.url(forUbiquityContainerIdentifier: nil) != nil)
            statusMessage = hasActiveICloudContainer
                ? L("已同步至 iCloud。", "Synced to iCloud.")
                : L("已保存云同步快照（当前签名未启用 iCloud 容器，已同步至本机恢复区）。", "Snapshot saved (iCloud container unavailable under current signing; stored in local recovery vault).")
            DeveloperLog.shared.record("同步", "同步完成（\(snapshot.trips.count) 趟旅行，\(snapshot.ledgerBooks.count) 本账本）")
        } catch {
            statusMessage = L("同步失败，请稍后重试。", "Sync failed. Please try again.")
            DeveloperLog.shared.failure("同步", "iCloud 同步失败", error)
        }
    }

    func restoreFromICloud(tripStore: TripStore) async -> Bool {
        guard VouserAccountStore.shared.isMember else {
            VouserAccountStore.shared.presentMembershipGate(L("从 iCloud 恢复数据为会员专属功能。", "iCloud Restore requires Vouser Pro."))
            return false
        }
        guard !isSyncing else { return false }
        isSyncing = true
        statusMessage = nil
        defer { isSyncing = false }

        do {
            let url = resolvedSnapshotURL()
            guard FileManager.default.fileExists(atPath: url.path) else {
                statusMessage = L("未找到可恢复的 iCloud 备份。", "No iCloud backup found.")
                return false
            }
            let data = try Data(contentsOf: url)
            let snapshot = try JSONDecoder().decode(VouserCloudSnapshot.self, from: data)
            for trip in snapshot.trips {
                _ = tripStore.save(trip)
            }
            for book in snapshot.ledgerBooks {
                TravelLedgerStore.shared.saveBook(book)
            }
            lastSyncedAt = snapshot.updatedAt
            UserDefaults.standard.set(snapshot.updatedAt, forKey: Self.lastSyncedKey)
            statusMessage = L("已恢复 \(snapshot.trips.count) 趟旅行与 \(snapshot.ledgerBooks.count) 本账本。",
                              "Restored \(snapshot.trips.count) trips and \(snapshot.ledgerBooks.count) ledgers.")
            DeveloperLog.shared.record("同步", "已从备份恢复数据")
            return true
        } catch {
            statusMessage = L("恢复失败，请检查 iCloud 状态。", "Restore failed.")
            DeveloperLog.shared.failure("同步", "iCloud 恢复失败", error)
            return false
        }
    }

    private func resolvedSnapshotURL() -> URL {
        if let container = FileManager.default.url(forUbiquityContainerIdentifier: nil) {
            return container
                .appendingPathComponent("Documents", isDirectory: true)
                .appendingPathComponent(Self.snapshotFileName)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support
            .appendingPathComponent("Vouser/iCloudBackup", isDirectory: true)
            .appendingPathComponent(Self.snapshotFileName)
    }
}

struct DataSyncSettingsPage: View {
    @Environment(TripStore.self) private var tripStore
    @State private var account = VouserAccountStore.shared
    @State private var sync = ICloudSyncManager.shared
    @State private var confirmingRestore = false

    var body: some View {
        let _ = LanguageManager.shared.current
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { account.isMember && sync.isAutoSyncEnabled },
                    set: { sync.setAutoSyncEnabled($0) }
                )) {
                    HStack(spacing: 8) {
                        Label("iCloud 启动自动同步", systemImage: "icloud.fill")
                        if !account.isMember {
                            Text("Pro")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Palette.amber)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Palette.amber.opacity(0.14), in: .capsule)
                        }
                    }
                }
            }

            Section("同步操作") {
                Button {
                    Task { await sync.syncNow(tripStore: tripStore) }
                } label: {
                    HStack {
                        Label("立即同步至 iCloud", systemImage: "icloud.and.arrow.up")
                        Spacer()
                        if sync.isSyncing { ProgressView() }
                    }
                }
                .disabled(sync.isSyncing)

                Button {
                    if account.isMember {
                        confirmingRestore = true
                    } else {
                        account.presentMembershipGate(L("从 iCloud 恢复数据为会员专属功能。", "iCloud Restore requires Vouser Pro."))
                    }
                } label: {
                    Label("从 iCloud 恢复数据", systemImage: "icloud.and.arrow.down")
                }
                .disabled(sync.isSyncing)
            }

            Section("同步状态") {
                LabeledContent("会员权限") {
                    Text(account.isMember ? L("已解锁", "Unlocked") : L("需开通会员", "Pro Required"))
                        .foregroundStyle(account.isMember ? Palette.success : Palette.amber)
                }
                LabeledContent("上次同步") {
                    if let date = sync.lastSyncedAt {
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(Palette.muted)
                    } else {
                        Text("尚未同步").foregroundStyle(Palette.muted)
                    }
                }
                if let msg = sync.statusMessage {
                    Text(msg)
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }
            }
        }
        .settingsPage("数据同步与恢复")
        .alert("从 iCloud 恢复数据？", isPresented: $confirmingRestore) {
            Button("取消", role: .cancel) {}
            Button("恢复") {
                Task { _ = await sync.restoreFromICloud(tripStore: tripStore) }
            }
        } message: {
            Text("将从最近的 iCloud 备份合并恢复旅行行程与账本数据。")
        }
    }
}
