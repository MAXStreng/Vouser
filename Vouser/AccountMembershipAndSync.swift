import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import Security
import SwiftUI
import UIKit

// MARK: - Server Config & Username Validation

enum VouserServerConfig {
    static let baseURL: URL = {
        if let configured = Bundle.main.object(forInfoDictionaryKey: "VouserServerURL") as? String,
           let url = URL(string: configured), url.scheme == "https", url.host != nil,
           url.user == nil, url.password == nil, url.query == nil, url.fragment == nil {
            return url
        }
        return URL(string: "https://albertmc.top/vouser-admin")!
    }()
    static let maxDevicesPerUID = 3

    static var currentBuild: Int {
        Int((Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "0") ?? 0
    }

    static var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
    }
}

enum EmailValidator {
    private static let pattern = #"^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#

    static func validate(_ raw: String) -> String? {
        let clean = raw.trimmed.lowercased()
        guard !clean.isEmpty else {
            return L("请输入邮箱地址。", "Please enter your email address.")
        }
        guard clean.count <= 120,
              clean.range(of: pattern, options: .regularExpression) != nil else {
            return L("请输入有效的邮箱地址（例如 name@example.com）。", "Please enter a valid email address.")
        }
        return nil
    }
}

enum PasswordValidator {
    static let minLength = 6

    static func validateNew(_ raw: String) -> String? {
        let clean = raw.trimmed
        guard !clean.isEmpty else { return L("请输入密码。", "Please enter a password.") }
        guard clean.count >= minLength else {
            return L("密码长度至少需要 6 位。", "Password must be at least 6 characters.")
        }
        guard clean.count <= 128 else {
            return L("密码长度不能超过 128 位。", "Password must be 128 characters or fewer.")
        }
        return nil
    }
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

enum MembershipPlanKind: String, CaseIterable, Identifiable, Sendable {
    case monthly
    case yearly
    case lifetime

    var id: String { rawValue }

    var title: String {
        switch self {
        case .monthly: L("一个月", "1 Month")
        case .yearly: L("一年", "1 Year")
        case .lifetime: L("终身", "Lifetime")
        }
    }

    var priceText: String {
        switch self {
        case .monthly: "¥9"
        case .yearly: "¥45"
        case .lifetime: "¥90"
        }
    }

    var unitText: String {
        switch self {
        case .monthly: L("30 天", "30 days")
        case .yearly: L("365 天", "365 days")
        case .lifetime: L("终身有效", "Forever")
        }
    }

    var badge: String? {
        switch self {
        case .monthly: nil
        case .yearly: L("省 58%", "Save 58%")
        case .lifetime: L("永久", "Lifetime")
        }
    }

    func actionTitle(isExistingMember: Bool) -> String {
        switch self {
        case .monthly:
            isExistingMember ? L("续费一个月 · ¥9", "Extend 1 Month · ¥9") : L("开通一个月 · ¥9", "Subscribe 1 Month · ¥9")
        case .yearly:
            isExistingMember ? L("续费一年 · ¥45", "Extend 1 Year · ¥45") : L("开通一年 · ¥45", "Subscribe 1 Year · ¥45")
        case .lifetime:
            isExistingMember ? L("升级终身会员 · ¥90", "Upgrade Lifetime · ¥90") : L("开通终身会员 · ¥90", "Get Lifetime · ¥90")
        }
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
    var membershipPlan: String? = nil
    var isLifetime: Bool? = nil
    var trialUsed: Bool
    var membershipExpiresAt: String?
    var maxDevices: Int
    var devices: [LoggedInDevice]

    var providerKind: AuthProviderKind {
        AuthProviderKind(rawValue: provider.lowercased()) ?? .account
    }

    var isLifetimeMember: Bool {
        isMember && (isLifetime == true || membershipPlan?.lowercased() == "lifetime")
    }

    var canEditUsernameThisMonth: Bool {
        let month = currentMonth.isEmpty ? UsernameValidator.currentCalendarMonth() : currentMonth
        return lastUsernameChangeMonth != month
    }

    var membershipExpiresDate: Date? {
        guard let raw = membershipExpiresAt?.trimmed, !raw.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let parsed = iso.date(from: raw) { return parsed }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return iso.date(from: raw)
    }

    var membershipRemainingText: String? {
        guard isMember else { return nil }
        if isLifetimeMember {
            return L("终身有效", "Lifetime")
        }
        guard let exp = membershipExpiresDate else {
            return L("会员生效中", "Active")
        }
        let remaining = exp.timeIntervalSinceNow
        if remaining <= 0 {
            return L("即将到期", "Expiring soon")
        }
        let totalHours = Int(ceil(remaining / 3600))
        if totalHours >= 24 {
            let days = Int(ceil(remaining / 86_400))
            return L("剩余 \(days) 天", "\(days) days left")
        }
        if totalHours >= 1 {
            return L("剩余 \(totalHours) 小时", "\(totalHours) hr left")
        }
        let mins = max(1, Int(ceil(remaining / 60)))
        return L("剩余 \(mins) 分钟", "\(mins) min left")
    }

    enum CodingKeys: String, CodingKey {
        case uid, provider, username, bio, devices
        case lastUsernameChangeMonth = "last_username_change_month"
        case currentMonth = "current_month"
        case isMember = "is_member"
        case membershipPlan = "membership_plan"
        case isLifetime = "is_lifetime"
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
    private static let tokenFallbackKey = "vouserSessionTokenFallbackV1"
    private static let initialLoginDoneKey = "vouserHasCompletedInitialLoginV1"
    private static let localRegistryKey = "vouserLocalAccountRegistryV1"
    private static let minBuildKey = "vouserMinRequiredBuildV1"
    private static let minVersionKey = "vouserMinRequiredVersionV1"
    private static let updateMessageKey = "vouserForceUpdateMessageV1"
    private static let updateURLKey = "vouserForceUpdateURLV1"

    private(set) var deviceID: String
    private(set) var sessionToken: String
    private(set) var appleRealUserID: String
    private(set) var currentUser: VouserUserAccount?
    private(set) var hasCompletedInitialLogin: Bool
    private(set) var serverCapabilities = AuthServerCapabilities()
    private(set) var isBusy = false
    private(set) var usingOfflineFallback = false
    private(set) var minRequiredBuild: Int
    private(set) var minRequiredVersion: String
    private(set) var forceUpdateMessage: String
    private(set) var forceUpdateURL: String

    var authError: String?
    var kickedOutNotice: String?
    var pendingDeviceLimit: DeviceLimitChallenge?
    var showingMembershipPromo = false
    var showingAuthSheet = false
    var membershipGateReason: String?

    private var isRefreshingSession = false
    private var heartbeatTask: Task<Void, Never>?

    var requiresForceUpdate: Bool {
        minRequiredBuild > 0 && VouserServerConfig.currentBuild > 0 && minRequiredBuild > VouserServerConfig.currentBuild
    }
    var isAuthenticated: Bool { currentUser != nil && !sessionToken.isEmpty }
    var isMember: Bool { currentUser?.isMember == true }
    var uid: String { currentUser?.uid ?? "" }

    private let urlSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 20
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
        let kcToken = Self.readKeychain(Self.sessionTokenAccount)
        if !kcToken.isEmpty {
            sessionToken = kcToken
        } else {
            let fallback = UserDefaults.standard.string(forKey: Self.tokenFallbackKey) ?? ""
            sessionToken = fallback
            if !fallback.isEmpty {
                _ = Self.writeKeychain(fallback, account: Self.sessionTokenAccount)
            }
        }
        appleRealUserID = Self.readKeychain(Self.appleUserIDAccount)
        hasCompletedInitialLogin = UserDefaults.standard.bool(forKey: Self.initialLoginDoneKey)
        minRequiredBuild = UserDefaults.standard.integer(forKey: Self.minBuildKey)
        minRequiredVersion = UserDefaults.standard.string(forKey: Self.minVersionKey) ?? ""
        forceUpdateMessage = UserDefaults.standard.string(forKey: Self.updateMessageKey) ?? ""
        forceUpdateURL = UserDefaults.standard.string(forKey: Self.updateURLKey) ?? ""
        if let data = UserDefaults.standard.data(forKey: Self.userDefaultsKey),
           let decoded = try? JSONDecoder().decode(VouserUserAccount.self, from: data) {
            currentUser = decoded
        }
        syncProfileDefaults()
        if currentUser?.isMember == true {
            Task { @MainActor [weak self] in
                self?.applyMemberDefaultsIfNotOptedOut()
            }
        }
    }

    func startSessionHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self else { break }
                if self.isAuthenticated {
                    await self.refreshSession()
                }
            }
        }
    }

    func stopSessionHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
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
        UserDefaults.standard.set(false, forKey: "vouserAIUseMember")
        if ICloudSyncManager.shared.isAutoSyncEnabled {
            ICloudSyncManager.shared.setAutoSyncEnabled(false)
        }
    }

    func applyMemberDefaultsIfNotOptedOut() {
        guard isMember else { return }
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "vouserAIUseMemberUserDisabled") && !defaults.bool(forKey: "vouserAIUseMember") {
            defaults.set(true, forKey: "vouserAIUseMember")
        }
        if !defaults.bool(forKey: "vouserMapUserDisabled") {
            let current = MapProviderSettings.shared.sources
            if !current.vouserMainlandRoute || !current.vouserGlobalRoute {
                MapProviderSettings.shared.applyVouserProDefaults()
            }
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
            applyVersionPolicy(from: json)
        } catch {
            // Keep persisted version policy & capabilities when offline
        }
    }

    private func applyVersionPolicy(from json: [String: Any]) {
        guard let serverMin = json["min_build"] as? Int, serverMin > 0 else { return }
        let serverVersion = (json["min_version"] as? String)?.trimmed ?? ""
        let message = (json["update_message"] as? String)?.trimmed
            ?? (json["message"] as? String)?.trimmed
            ?? ""
        let url = (json["update_url"] as? String)?.trimmed ?? ""

        minRequiredBuild = serverMin
        minRequiredVersion = serverVersion
        if !message.isEmpty { forceUpdateMessage = message }
        forceUpdateURL = url

        UserDefaults.standard.set(serverMin, forKey: Self.minBuildKey)
        UserDefaults.standard.set(serverVersion, forKey: Self.minVersionKey)
        UserDefaults.standard.set(forceUpdateMessage, forKey: Self.updateMessageKey)
        UserDefaults.standard.set(url, forKey: Self.updateURLKey)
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
            DeveloperLog.shared.record("Apple登录", "系统授权成功 user=\(appleID.prefix(8)) jwtLen=\(jwt.count)")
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
            let ns = error as NSError
            let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError
            let underlyingText = underlying.map { " / \($0.domain)(\($0.code))" } ?? ""
            let diag = AppleSignInDiagnostics.inspectProvisioning()
            DeveloperLog.shared.record("Apple登录", "授权失败 \(ns.domain)(\(ns.code))\(underlyingText) | \(diag.logLine)")

            if let asError = error as? ASAuthorizationError, asError.code == .canceled {
                return .canceled
            }

            let reasonHint: String
            if diag.isWildcardAppID {
                reasonHint = L(
                    "检测到当前签名描述文件为通配符 App ID（\(diag.appIdentifier)），Apple 不允许通配符描述文件使用「通过 Apple 登录」，即使证书本身支持也需要为该 Bundle ID 创建显式 App ID 并勾选 Sign in with Apple。",
                    "Detected wildcard App ID (\(diag.appIdentifier)) in embedded.mobileprovision. Apple forbids Sign in with Apple on wildcard profiles—use an explicit App ID with Sign in with Apple enabled."
                )
            } else if diag.hasProvisioningProfile && !diag.hasAppleSignInEntitlement {
                reasonHint = L(
                    "检测到当前签名描述文件（\(diag.appIdentifier)）中未包含 com.apple.developer.applesignin 权限，请在证书签名工具中启用该权限或更换带 Sign in with Apple 的描述文件。",
                    "The embedded.mobileprovision (\(diag.appIdentifier)) does not include com.apple.developer.applesignin."
                )
            } else {
                reasonHint = L(
                    "系统返回错误：\(ns.domain) (\(ns.code))\(underlyingText)。请确认：① 重签工具已将 com.apple.developer.applesignin 写入二进制签名；② 本机「设置」已登录开启双重认证的 Apple ID；③ Bundle ID 与描述文件完全一致（当前：\(diag.bundleID)）。",
                    "System returned \(ns.domain) (\(ns.code))\(underlyingText). Ensure re-signing injected com.apple.developer.applesignin into the binary, an Apple ID with 2FA is signed in on this iPhone, and Bundle ID (\(diag.bundleID)) matches the provisioning profile."
                )
            }
            return .needsDemoFallback(reasonHint)
        }
    }

    func signIn(provider: String, account: String = "", password: String = "",
                verificationCode: String = "",
                providerUserID: String = "", identityToken: String = "",
                demoFallback: Bool = false, kickDeviceID: String? = nil) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        authError = nil
        defer { isBusy = false }

        let trimmedAccount = account.trimmed.lowercased()
        let trimmedPassword = password.trimmed
        let trimmedCode = verificationCode.trimmed
        if provider == "account" || provider == "register" {
            if let emailErr = EmailValidator.validate(trimmedAccount) {
                authError = emailErr
                return false
            }
            if trimmedPassword.isEmpty {
                authError = L("请输入登录密码。", "Please enter your password.")
                return false
            }
            if provider == "register" {
                if let pwErr = PasswordValidator.validateNew(trimmedPassword) {
                    authError = pwErr
                    return false
                }
                guard trimmedCode.count == 6, trimmedCode.allSatisfy(\.isNumber) else {
                    authError = L("请输入 6 位邮箱验证码。", "Please enter the 6-digit verification code.")
                    return false
                }
            }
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
            "bundle_id": Bundle.main.bundleIdentifier ?? "",
            "device_id": deviceID,
            "device_name": UIDevice.current.name,
            "device_model": UIDevice.current.model,
            "os_version": "iOS \(UIDevice.current.systemVersion)"
        ]
        if !trimmedCode.isEmpty {
            payload["code"] = trimmedCode
        }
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
            usingOfflineFallback = false
            authError = L("无法连接服务器，请检查网络后重试。", "Couldn't reach server. Please check your connection and try again.")
            DeveloperLog.shared.failure("账户", "登录请求失败", error)
            return false
        }
    }

    func refreshSession() async {
        guard isAuthenticated, !isRefreshingSession else { return }
        isRefreshingSession = true
        defer { isRefreshingSession = false }

        if currentUser?.providerKind == .apple, !appleRealUserID.isEmpty {
            let state = await withCheckedContinuation { continuation in
                ASAuthorizationAppleIDProvider().getCredentialState(forUserID: appleRealUserID) { state, _ in
                    continuation.resume(returning: state)
                }
            }
            if state == .revoked {
                forceRemoteSignOut(reason: L("你已在系统设置中撤销 Apple 登录授权，请重新登录。", "Apple Sign In was revoked in iOS Settings. Please sign in again."))
                DeveloperLog.shared.record("账户", "检测到系统已撤销 Apple ID 授权")
                return
            }
        }
        do {
            let (status, json) = try await get(path: "/api/v1/user/me", auth: true)
            usingOfflineFallback = false
            if status == 401 {
                let reason = (json["message"] as? String)
                    ?? L("当前设备已被移除登录或密码已更改，请重新登录。", "This device was signed out. Please sign in again.")
                forceRemoteSignOut(reason: reason)
                DeveloperLog.shared.record("账户", "当前设备会话已被远端失效/踢出")
                return
            }
            if status == 200, let user = decodeUser(from: json["user"]) {
                applyUser(user, token: sessionToken)
                enforceNonMemberDefaults()
            }
        } catch {
            // Network timeout or transient outage: keep cached user & membership intact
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
            if status == 401 {
                let reason = (json["message"] as? String) ?? L("登录状态已失效，请重新登录。", "Session expired. Please sign in again.")
                forceRemoteSignOut(reason: reason)
                return reason
            }
            if status == 200, let updated = decodeUser(from: json["user"]) {
                if targetDeviceID == deviceID {
                    forceRemoteSignOut(reason: L("当前设备已下线，请重新登录。", "This device has been signed out."))
                } else {
                    applyUser(updated, token: sessionToken)
                }
                DeveloperLog.shared.record("账户", "已踢出设备 \(targetDeviceID.prefix(8))")
                return nil
            }
            return (json["message"] as? String) ?? L("踢出设备失败。", "Couldn't remove device.")
        } catch {
            return L("无法连接服务器，未能踢出设备。", "Couldn't reach server to remove device.")
        }
    }

    func activateMembership(plan: String = "trial") async -> String? {
        guard isAuthenticated else {
            showingAuthSheet = true
            return L("请先登录。", "Please sign in first.")
        }
        isBusy = true
        defer { isBusy = false }

        do {
            let (status, json) = try await post(
                path: "/api/v1/user/membership/activate",
                body: ["plan": plan],
                auth: true
            )
            usingOfflineFallback = false
            if status == 401 {
                let reason = (json["message"] as? String) ?? L("登录状态已失效，请重新登录。", "Session expired. Please sign in again.")
                forceRemoteSignOut(reason: reason)
                return reason
            }
            if status == 200, let updated = decodeUser(from: json["user"]) {
                applyUser(updated, token: sessionToken)
                MapProviderSettings.shared.applyVouserProDefaults()
                showingMembershipPromo = false
                membershipGateReason = nil
                DeveloperLog.shared.record("会员", "Vouser Pro 会员已激活（计划：\(plan)），地图已切换为 Vouser 配置")
                return nil
            }
            return (json["message"] as? String) ?? L("开通会员失败，请稍后重试。", "Couldn't activate membership.")
        } catch {
            return L("无法连接服务器，请检查网络后重试。", "Couldn't reach server. Please try again.")
        }
    }

    func changePassword(currentPassword: String, newPassword: String) async -> String? {
        guard let user = currentUser, isAuthenticated else {
            return L("请先登录。", "Please sign in first.")
        }
        guard user.providerKind == .account else {
            return L("Apple ID 登录账号无需在此修改密码。", "Apple ID accounts do not use a local password.")
        }
        let cleanCurrent = currentPassword.trimmed
        let cleanNew = newPassword.trimmed
        guard !cleanCurrent.isEmpty else {
            return L("请输入当前密码。", "Please enter your current password.")
        }
        if let err = PasswordValidator.validateNew(cleanNew) {
            return err
        }

        isBusy = true
        defer { isBusy = false }

        do {
            let (status, json) = try await post(
                path: "/api/v1/user/password",
                body: ["current_password": cleanCurrent, "new_password": cleanNew],
                auth: true
            )
            usingOfflineFallback = false
            if status == 200 {
                let notice = (json["message"] as? String)
                    ?? L("密码已修改，所有设备已安全登出，请使用新密码重新登录。", "Password updated. All devices were signed out. Please sign in again.")
                DeveloperLog.shared.record("账户", "账号密码已修改，强制登出所有设备")
                forceRemoteSignOut(reason: notice)
                return nil
            }
            if status == 401 && (json["error"] as? String) == "session_revoked" {
                let reason = (json["message"] as? String) ?? L("登录状态已失效，请重新登录。", "Session expired. Please sign in again.")
                forceRemoteSignOut(reason: reason)
                return reason
            }
            return (json["message"] as? String) ?? L("修改密码失败，请重试。", "Couldn't update password.")
        } catch {
            return L("无法连接服务器，未能修改密码。", "Couldn't reach server to update password.")
        }
    }

    func sendEmailCode(email: String, purpose: String = "reset") async -> (Bool, String) {
        let cleanEmail = email.trimmed.lowercased()
        if let err = EmailValidator.validate(cleanEmail) {
            return (false, err)
        }
        do {
            let (status, json) = try await post(
                path: "/api/v1/auth/email/send-code",
                body: ["email": cleanEmail, "purpose": purpose],
                auth: false
            )
            let message = (json["message"] as? String)
                ?? (status == 200 ? L("验证码已发送至邮箱。", "Verification code sent.") : L("发送验证码失败。", "Failed to send verification code."))
            return (status == 200, message)
        } catch {
            return (false, L("无法连接服务器发送验证码，请检查服务器状态。", "Couldn't reach server to send verification code."))
        }
    }

    func verifyEmailCode(email: String, code: String, purpose: String = "reset") async -> (Bool, String) {
        let cleanEmail = email.trimmed.lowercased()
        let cleanCode = code.trimmed
        if let err = EmailValidator.validate(cleanEmail) {
            return (false, err)
        }
        guard cleanCode.count == 6, cleanCode.allSatisfy(\.isNumber) else {
            return (false, L("请输入 6 位邮箱验证码。", "Please enter the 6-digit verification code."))
        }
        do {
            let (status, json) = try await post(
                path: "/api/v1/auth/email/verify-code",
                body: ["email": cleanEmail, "code": cleanCode, "purpose": purpose],
                auth: false
            )
            let message = (json["message"] as? String)
                ?? (status == 200 ? L("验证码验证通过。", "Code verified.") : L("验证码错误或已过期。", "Invalid or expired code."))
            return (status == 200, message)
        } catch {
            return (false, L("无法连接服务器校验验证码。", "Couldn't reach server to verify code."))
        }
    }

    func resetPassword(email: String, code: String, newPassword: String) async -> (Bool, String) {
        let cleanEmail = email.trimmed.lowercased()
        let cleanCode = code.trimmed
        let cleanNew = newPassword.trimmed
        if let err = EmailValidator.validate(cleanEmail) {
            return (false, err)
        }
        guard cleanCode.count == 6, cleanCode.allSatisfy(\.isNumber) else {
            return (false, L("请输入 6 位邮箱验证码。", "Please enter the 6-digit verification code."))
        }
        if let err = PasswordValidator.validateNew(cleanNew) {
            return (false, err)
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let (status, json) = try await post(
                path: "/api/v1/auth/password/reset",
                body: ["email": cleanEmail, "code": cleanCode, "new_password": cleanNew],
                auth: false
            )
            let message = (json["message"] as? String)
                ?? (status == 200 ? L("密码已重置，请使用新密码登录。", "Password reset. Sign in with your new password.") : L("重置密码失败。", "Password reset failed."))
            return (status == 200, message)
        } catch {
            return (false, L("无法连接服务器重置密码，请稍后重试。", "Couldn't reach server to reset password."))
        }
    }

    func signOut() async {
        if isAuthenticated {
            _ = try? await post(path: "/api/v1/auth/logout", body: [:], auth: true)
        }
        localLogoutFallback()
        signOutLocal(clearInitialGate: false)
        DeveloperLog.shared.record("账户", "已退出当前账号，切换至游客态")
    }

    private func forceRemoteSignOut(reason: String) {
        signOutLocal(clearInitialGate: true)
        showingMembershipPromo = false
        showingAuthSheet = false
        kickedOutNotice = reason
    }

    private func signOutLocal(clearInitialGate: Bool) {
        currentUser = nil
        sessionToken = ""
        appleRealUserID = ""
        _ = Self.writeKeychain("", account: Self.sessionTokenAccount)
        _ = Self.writeKeychain("", account: Self.appleUserIDAccount)
        UserDefaults.standard.removeObject(forKey: Self.tokenFallbackKey)
        UserDefaults.standard.removeObject(forKey: Self.userDefaultsKey)
        if clearInitialGate {
            hasCompletedInitialLogin = false
            UserDefaults.standard.set(false, forKey: Self.initialLoginDoneKey)
        }
        enforceNonMemberDefaults()
    }

    // MARK: Network Helpers

    private func get(path: String, auth: Bool) async throws -> (Int, [String: Any]) {
        var req = URLRequest(url: VouserServerConfig.baseURL.appending(path: String(path.drop(while: { $0 == "/" }))))
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(String(VouserServerConfig.currentBuild), forHTTPHeaderField: "X-Vouser-Build")
        req.setValue(VouserServerConfig.currentVersion, forHTTPHeaderField: "X-Vouser-Version")
        if auth && !sessionToken.isEmpty {
            req.setValue("Bearer \(sessionToken)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await urlSession.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if code == 426 || (obj["error"] as? String) == "version_unsupported" {
            applyVersionPolicy(from: obj)
        }
        return (code, obj)
    }

    private func post(path: String, body: [String: Any], auth: Bool) async throws -> (Int, [String: Any]) {
        var req = URLRequest(url: VouserServerConfig.baseURL.appending(path: String(path.drop(while: { $0 == "/" }))))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(String(VouserServerConfig.currentBuild), forHTTPHeaderField: "X-Vouser-Build")
        req.setValue(VouserServerConfig.currentVersion, forHTTPHeaderField: "X-Vouser-Version")
        if auth && !sessionToken.isEmpty {
            req.setValue("Bearer \(sessionToken)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await urlSession.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if code == 426 || (obj["error"] as? String) == "version_unsupported" {
            applyVersionPolicy(from: obj)
        }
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
        UserDefaults.standard.set(token, forKey: Self.tokenFallbackKey)
        if let data = try? JSONEncoder().encode(user) {
            UserDefaults.standard.set(data, forKey: Self.userDefaultsKey)
        }
        if user.isMember {
            applyMemberDefaultsIfNotOptedOut()
        } else {
            enforceNonMemberDefaults()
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
            authError = L("该邮箱已注册，请直接登录。", "This email is already registered. Please sign in.")
            return false
        }

        if provider == "account" {
            guard let existing = reg.usersByKey[key] else {
                authError = L("该邮箱尚未注册，请先注册新账号。", "This email isn't registered yet. Please register first.")
                return false
            }
            guard let expectedPW = reg.passwordsByKey[key], !expectedPW.isEmpty, expectedPW == password else {
                authError = L("邮箱或密码不正确。", "Incorrect email or password.")
                return false
            }
            user = existing
        } else if let existing = reg.usersByKey[key] {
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
        let updated = SecItemUpdate(
            req as CFDictionary,
            [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            ] as CFDictionary
        )
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }
        var item = req
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

// MARK: - Explicit ASAuthorizationController Coordinator & Provisioning Diagnostics

struct AppleSignInDiagnostics {
    let bundleID: String
    let hasProvisioningProfile: Bool
    let appIdentifier: String
    let isWildcardAppID: Bool
    let hasAppleSignInEntitlement: Bool

    var logLine: String {
        "bundle=\(bundleID) profile=\(hasProvisioningProfile) appID=\(appIdentifier) wildcard=\(isWildcardAppID) appleSignIn=\(hasAppleSignInEntitlement)"
    }

    static func inspectProvisioning() -> AppleSignInDiagnostics {
        let bundleID = Bundle.main.bundleIdentifier ?? "unknown"
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let raw = try? Data(contentsOf: url),
              let startRange = raw.range(of: Data("<plist".utf8)),
              let endRange = raw.range(of: Data("</plist>".utf8), in: startRange.lowerBound..<raw.endIndex) else {
            return AppleSignInDiagnostics(
                bundleID: bundleID,
                hasProvisioningProfile: false,
                appIdentifier: "none",
                isWildcardAppID: false,
                hasAppleSignInEntitlement: false
            )
        }
        let plistData = raw.subdata(in: startRange.lowerBound..<endRange.upperBound)
        let dict = (try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)) as? [String: Any]
        let entitlements = dict?["Entitlements"] as? [String: Any]
        let appID = (entitlements?["application-identifier"] as? String) ?? "unknown"
        let hasApple = entitlements?["com.apple.developer.applesignin"] != nil
        return AppleSignInDiagnostics(
            bundleID: bundleID,
            hasProvisioningProfile: true,
            appIdentifier: appID,
            isWildcardAppID: appID.hasSuffix(".*") || appID == "*",
            hasAppleSignInEntitlement: hasApple
        )
    }
}

@MainActor
final class AppleSignInCoordinator: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    static let shared = AppleSignInCoordinator()

    private var continuation: CheckedContinuation<Result<ASAuthorization, Error>, Never>?
    private var activeController: ASAuthorizationController?

    func authorize() async -> Result<ASAuthorization, Error> {
        let provider = ASAuthorizationAppleIDProvider()
        let request = provider.createRequest()
        request.requestedScopes = [.fullName, .email]

        return await withCheckedContinuation { cont in
            self.continuation = cont
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            self.activeController = controller
            controller.performRequests()
        }
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        if let keyWindow = activeScene?.windows.first(where: \.isKeyWindow) ?? activeScene?.windows.first {
            return keyWindow
        }
        return ASPresentationAnchor()
    }

    nonisolated func authorizationController(controller: ASAuthorizationController,
                                             didCompleteWithAuthorization authorization: ASAuthorization) {
        Task { @MainActor in
            self.activeController = nil
            self.continuation?.resume(returning: .success(authorization))
            self.continuation = nil
        }
    }

    nonisolated func authorizationController(controller: ASAuthorizationController,
                                             didCompleteWithError error: Error) {
        Task { @MainActor in
            self.activeController = nil
            self.continuation?.resume(returning: .failure(error))
            self.continuation = nil
        }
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
    @State private var registerCode = ""
    @State private var registerOtpState: VerificationCodeState = .idle
    @State private var registerCooldown = 0
    @State private var sendingRegisterCode = false
    @State private var registerFeedback: String?
    @State private var registerFeedbackIsError = false
    @State private var localValidationError: String?
    @State private var appleFallbackMessage: String?
    @State private var showingForgotPassword = false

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
            .alert("账号安全提示", isPresented: Binding(
                get: { store.kickedOutNotice != nil },
                set: { if !$0 { store.kickedOutNotice = nil } }
            )) {
                Button("好", role: .cancel) { store.kickedOutNotice = nil }
            } message: {
                Text(store.kickedOutNotice ?? "")
            }
            .alert(
                (registerFeedback != nil && !registerFeedbackIsError) ? L("验证码已发送", "Code Sent") : L("提示", "Notice"),
                isPresented: Binding(
                    get: { (localValidationError ?? store.authError ?? registerFeedback) != nil },
                    set: {
                        if !$0 {
                            localValidationError = nil
                            store.authError = nil
                            registerFeedback = nil
                        }
                    }
                )
            ) {
                Button("好", role: .cancel) {
                    localValidationError = nil
                    store.authError = nil
                    registerFeedback = nil
                }
            } message: {
                Text(localValidationError ?? store.authError ?? registerFeedback ?? "")
            }
            .sheet(isPresented: $showingForgotPassword) {
                ForgotPasswordSheet(initialEmail: accountInput)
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
                title: L("邮箱", "Email"),
                text: $accountInput,
                keyboard: .emailAddress,
                autocapitalization: .never,
                disableAutocorrection: true,
                submitLabel: .next
            )
            .onChange(of: accountInput) { _, _ in
                if isRegisterMode && (registerOtpState != .idle || !registerCode.isEmpty) {
                    registerOtpState = .idle
                    registerCode = ""
                }
            }

            if isRegisterMode {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("邮箱验证码")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Palette.muted)
                        if registerOtpState == .verifying {
                            HStack(spacing: 4) {
                                ProgressView().controlSize(.mini)
                                Text("校验中…")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(Palette.amber)
                            }
                        } else if registerOtpState == .success {
                            Text("验证成功")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Palette.success)
                        }
                        Spacer(minLength: 4)
                        let sendDisabled = sendingRegisterCode || registerCooldown > 0 || accountInput.trimmed.isEmpty
                        Button {
                            Task { await sendRegisterCode() }
                        } label: {
                            Text(registerCooldown > 0 ? "\(registerCooldown)s" : L("获取验证码", "Send Code"))
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(sendDisabled ? Palette.muted : Palette.accent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    (sendDisabled ? Palette.surface.opacity(0.6) : Palette.accent.opacity(0.14)),
                                    in: .capsule
                                )
                                .overlay {
                                    Capsule().strokeBorder(
                                        sendDisabled ? Palette.edge : Palette.accent.opacity(0.35),
                                        lineWidth: 0.8
                                    )
                                }
                        }
                        .buttonStyle(.plain)
                        .disabled(sendDisabled)
                    }
                    .padding(.horizontal, 2)

                    VerificationCodeBoxesView(code: $registerCode, state: $registerOtpState) { entered in
                        Task { await verifyRegisterCode(entered) }
                    }
                }
                .padding(.vertical, 2)
            }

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
            } else {
                HStack {
                    Spacer()
                    Button("忘记密码？") {
                        showingForgotPassword = true
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Palette.accent)
                }
                .padding(.horizontal, 2)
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
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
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
        Button {
            Task { @MainActor in
                let result = await AppleSignInCoordinator.shared.authorize()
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
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "apple.logo")
                    .font(.title3.weight(.semibold))
                Text("通过 Apple 登录")
                    .font(.headline.weight(.semibold))
            }
            .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(colorScheme == .dark ? Color.white : Color.black, in: .capsule)
        }
        .buttonStyle(.plain)
        .disabled(store.isBusy)
    }

    private func sendRegisterCode() async {
        sendingRegisterCode = true
        registerFeedback = nil
        localValidationError = nil
        store.authError = nil
        registerOtpState = .idle
        registerCode = ""
        let (ok, msg) = await store.sendEmailCode(email: accountInput, purpose: "register")
        sendingRegisterCode = false
        registerFeedbackIsError = !ok
        registerFeedback = msg
        if ok {
            registerCooldown = 60
            Task { @MainActor in
                while registerCooldown > 0 {
                    try? await Task.sleep(for: .seconds(1))
                    registerCooldown -= 1
                }
            }
        }
    }

    private func verifyRegisterCode(_ entered: String) async {
        guard entered.count == 6 else { return }
        registerFeedback = nil
        localValidationError = nil
        registerOtpState = .verifying
        let (ok, msg) = await store.verifyEmailCode(email: accountInput, code: entered, purpose: "register")
        registerOtpState = ok ? .success : .error
        if !ok {
            registerFeedbackIsError = true
            registerFeedback = msg
        }
    }

    private func submitAccountAuth() {
        localValidationError = nil
        if let emailErr = EmailValidator.validate(accountInput) {
            localValidationError = emailErr
            return
        }
        if isRegisterMode {
            guard registerCode.count == 6, registerCode.allSatisfy(\.isNumber) else {
                localValidationError = L("请先获取并输入 6 位邮箱验证码。", "Please enter the 6-digit email verification code.")
                return
            }
            if let pwErr = PasswordValidator.validateNew(passwordInput) {
                localValidationError = pwErr
                return
            }
            guard passwordInput == confirmPasswordInput else {
                localValidationError = L("两次输入的密码不一致。", "Passwords do not match.")
                return
            }
        } else if passwordInput.trimmed.isEmpty {
            localValidationError = L("请输入登录密码。", "Please enter your password.")
            return
        }
        Task {
            let ok = await store.signIn(
                provider: isRegisterMode ? "register" : "account",
                account: accountInput,
                password: passwordInput,
                verificationCode: isRegisterMode ? registerCode : ""
            )
            if ok {
                if allowsDismiss { dismiss() }
            } else if isRegisterMode, let err = store.authError, err.contains("验证码") || err.lowercased().contains("code") {
                registerOtpState = .error
            }
        }
    }
}

// MARK: - Forgot Password & Change Password Sheets

private struct ForgotPasswordSheet: View {
    var initialEmail: String = ""
    @Environment(\.dismiss) private var dismiss
    @State private var store = VouserAccountStore.shared
    @State private var email = ""
    @State private var code = ""
    @State private var otpState: VerificationCodeState = .idle
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var cooldown = 0
    @State private var sendingCode = false
    @State private var feedbackMessage: String?
    @State private var feedbackIsError = false
    @State private var resetSucceeded = false

    var body: some View {
        let _ = LanguageManager.shared.current
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    FloatingLabelField(
                        title: L("注册邮箱", "Registered Email"),
                        text: $email,
                        keyboard: .emailAddress,
                        autocapitalization: .never,
                        disableAutocorrection: true
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("邮箱验证码")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Palette.muted)
                            if otpState == .verifying {
                                HStack(spacing: 4) {
                                    ProgressView().controlSize(.mini)
                                    Text("校验中…")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(Palette.amber)
                                }
                            } else if otpState == .success {
                                Text("验证成功")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Palette.success)
                            }
                            Spacer(minLength: 4)
                            let sendDisabled = sendingCode || cooldown > 0 || email.trimmed.isEmpty
                            Button {
                                Task { await sendCode() }
                            } label: {
                                Text(cooldown > 0 ? "\(cooldown)s" : L("获取验证码", "Send Code"))
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(sendDisabled ? Palette.muted : Palette.accent)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        (sendDisabled ? Palette.surface.opacity(0.6) : Palette.accent.opacity(0.14)),
                                        in: .capsule
                                    )
                                    .overlay {
                                        Capsule().strokeBorder(
                                            sendDisabled ? Palette.edge : Palette.accent.opacity(0.35),
                                            lineWidth: 0.8
                                        )
                                    }
                            }
                            .buttonStyle(.plain)
                            .disabled(sendDisabled)
                        }
                        .padding(.horizontal, 2)

                        VerificationCodeBoxesView(code: $code, state: $otpState) { entered in
                            Task { await verifyEnteredCode(entered) }
                        }
                    }
                    .padding(.vertical, 4)

                    FloatingLabelField(
                        title: L("新密码（至少 6 位）", "New Password (min 6)"),
                        text: $newPassword,
                        isSecure: true,
                        autocapitalization: .never,
                        disableAutocorrection: true
                    )

                    FloatingLabelField(
                        title: L("确认新密码", "Confirm New Password"),
                        text: $confirmPassword,
                        isSecure: true,
                        autocapitalization: .never,
                        disableAutocorrection: true
                    )

                    Button {
                        Task { await submitReset() }
                    } label: {
                        Text("重置密码")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Palette.buttonFill)
                    .disabled(store.isBusy)
                }
                .padding(20)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { TravelBackground() }
            .navigationTitle("找回密码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                if email.isEmpty { email = initialEmail.trimmed }
            }
            .alert(feedbackIsError ? L("提示", "Notice") : L("验证码已发送", "Code Sent"), isPresented: Binding(
                get: { feedbackMessage != nil },
                set: { if !$0 { feedbackMessage = nil } }
            )) {
                Button("好", role: .cancel) { feedbackMessage = nil }
            } message: {
                Text(feedbackMessage ?? "")
            }
            .alert("密码已重置", isPresented: $resetSucceeded) {
                Button("去登录") { dismiss() }
            } message: {
                Text("请使用新密码重新登录。")
            }
        }
    }

    private func sendCode() async {
        sendingCode = true
        feedbackMessage = nil
        otpState = .idle
        code = ""
        let (ok, msg) = await store.sendEmailCode(email: email, purpose: "reset")
        sendingCode = false
        feedbackIsError = !ok
        feedbackMessage = msg
        if ok {
            cooldown = 60
            Task { @MainActor in
                while cooldown > 0 {
                    try? await Task.sleep(for: .seconds(1))
                    cooldown -= 1
                }
            }
        }
    }

    private func verifyEnteredCode(_ entered: String) async {
        guard entered.count == 6 else { return }
        feedbackMessage = nil
        otpState = .verifying
        let (ok, msg) = await store.verifyEmailCode(email: email, code: entered, purpose: "reset")
        otpState = ok ? .success : .error
        if !ok {
            feedbackIsError = true
            feedbackMessage = msg
        }
    }

    private func submitReset() async {
        feedbackMessage = nil
        if let err = PasswordValidator.validateNew(newPassword) {
            feedbackIsError = true
            feedbackMessage = err
            return
        }
        guard newPassword == confirmPassword else {
            feedbackIsError = true
            feedbackMessage = L("两次输入的新密码不一致。", "Passwords do not match.")
            return
        }
        let (ok, msg) = await store.resetPassword(email: email, code: code, newPassword: newPassword)
        if ok {
            if otpState != .success { otpState = .success }
            try? await Task.sleep(for: .milliseconds(900))
            resetSucceeded = true
        } else {
            feedbackIsError = true
            feedbackMessage = msg
            if msg.contains("验证码") || msg.lowercased().contains("code") {
                otpState = .error
            }
        }
    }
}

struct ChangePasswordSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = VouserAccountStore.shared
    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var errorMessage: String?
    @State private var succeeded = false

    var body: some View {
        let _ = LanguageManager.shared.current
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    FloatingLabelField(
                        title: L("当前密码", "Current Password"),
                        text: $currentPassword,
                        isSecure: true,
                        autocapitalization: .never,
                        disableAutocorrection: true
                    )
                    FloatingLabelField(
                        title: L("新密码（至少 6 位）", "New Password (min 6)"),
                        text: $newPassword,
                        isSecure: true,
                        autocapitalization: .never,
                        disableAutocorrection: true
                    )
                    FloatingLabelField(
                        title: L("确认新密码", "Confirm New Password"),
                        text: $confirmPassword,
                        isSecure: true,
                        autocapitalization: .never,
                        disableAutocorrection: true
                    )

                    Button {
                        Task { await submit() }
                    } label: {
                        Text("保存新密码")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Palette.buttonFill)
                    .disabled(store.isBusy)
                }
                .padding(20)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { TravelBackground() }
            .navigationTitle("修改密码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .alert("提示", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
            .alert("密码已修改", isPresented: $succeeded) {
                Button("好") { dismiss() }
            }
        }
    }

    private func submit() async {
        errorMessage = nil
        guard !currentPassword.trimmed.isEmpty else {
            errorMessage = L("请输入当前密码。", "Please enter your current password.")
            return
        }
        if let err = PasswordValidator.validateNew(newPassword) {
            errorMessage = err
            return
        }
        guard newPassword == confirmPassword else {
            errorMessage = L("两次输入的新密码不一致。", "Passwords do not match.")
            return
        }
        if let err = await store.changePassword(currentPassword: currentPassword, newPassword: newPassword) {
            errorMessage = err
        } else {
            dismiss()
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
    @State private var selectedPlan: MembershipPlanKind = .yearly
    @State private var actionError: String?

    private let benefits: [(icon: String, color: Color, title: String)] = [
        ("map.fill", Palette.accent, "Vouser 专属地图配置"),
        ("suitcase.rolling.fill", Palette.aqua, "无限旅行卡片与账本"),
        ("icloud.and.arrow.up.fill", Palette.success, "iCloud 自动同步与恢复"),
        ("paintbrush.fill", Palette.violet, "全部主题色与 App 图标")
    ]

    private var isLifetime: Bool {
        account.currentUser?.isLifetimeMember == true
    }

    private var canStartTrial: Bool {
        !account.isMember && account.currentUser?.trialUsed != true
    }

    var body: some View {
        let _ = LanguageManager.shared.current
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "crown.fill")
                            Text(account.isMember
                                 ? (account.currentUser?.membershipRemainingText ?? L("会员生效中", "Active"))
                                 : (canStartTrial ? L("三天免费试用", "3-Day Free Trial") : L("Vouser Pro", "Vouser Pro")))
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Palette.amber)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Palette.amber.opacity(0.14), in: .capsule)

                        Text(account.isMember ? L("Vouser Pro 会员", "Vouser Pro") : L("升级 Vouser Pro", "Upgrade to Vouser Pro"))
                            .font(.title.bold())
                            .foregroundStyle(Palette.ink)

                        if let reason = account.membershipGateReason, !reason.isEmpty, !account.isMember {
                            Text(reason)
                                .font(.subheadline)
                                .foregroundStyle(Palette.accent)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(.top, 8)

                    VStack(spacing: 13) {
                        ForEach(Array(benefits.enumerated()), id: \.offset) { _, perk in
                            HStack(spacing: 13) {
                                Image(systemName: perk.icon)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(perk.color)
                                    .frame(width: 36, height: 36)
                                    .background(perk.color.opacity(0.14), in: .rect(cornerRadius: 11))
                                Text(LocalizedStringKey(perk.title))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Palette.ink)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(16)
                    .travelPanel(radius: 24)

                    if !isLifetime {
                        planSelectorGrid
                    }

                    VStack(spacing: 10) {
                        if isLifetime {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.seal.fill")
                                Text("已是 Vouser Pro 终身会员")
                                    .font(.headline)
                            }
                            .foregroundStyle(Palette.amber)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Palette.amber.opacity(0.14), in: .capsule)
                        } else {
                            Button {
                                Task {
                                    actionError = await account.activateMembership(plan: selectedPlan.rawValue)
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    if account.isBusy { ProgressView().tint(.white) }
                                    Text(selectedPlan.actionTitle(isExistingMember: account.isMember))
                                        .font(.headline)
                                        .foregroundStyle(.white)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                            }
                            .buttonStyle(.glassProminent)
                            .tint(Palette.buttonFill)
                            .disabled(account.isBusy)

                            if canStartTrial {
                                Button {
                                    Task {
                                        actionError = await account.activateMembership(plan: "trial")
                                    }
                                } label: {
                                    Text("开启 3 天免费试用")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Palette.accent)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                }
                                .buttonStyle(.glass)
                                .disabled(account.isBusy)
                            }
                        }

                        if !account.isMember {
                            Button("暂不开通") {
                                account.membershipGateReason = nil
                                dismiss()
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Palette.muted)
                            .padding(.vertical, 6)
                        }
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
            .alert("提示", isPresented: Binding(
                get: { actionError != nil },
                set: { if !$0 { actionError = nil } }
            )) {
                Button("好", role: .cancel) { actionError = nil }
            } message: {
                Text(actionError ?? "")
            }
        }
    }

    private var planSelectorGrid: some View {
        HStack(spacing: 10) {
            ForEach(MembershipPlanKind.allCases) { plan in
                let isSelected = selectedPlan == plan
                Button {
                    withAnimation(.snappy(duration: 0.22)) {
                        selectedPlan = plan
                    }
                } label: {
                    VStack(spacing: 6) {
                        if let badge = plan.badge {
                            Text(badge)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(isSelected ? .white : Palette.amber)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(isSelected ? Palette.accent : Palette.amber.opacity(0.16), in: .capsule)
                        } else {
                            Color.clear.frame(height: 18)
                        }

                        Text(plan.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.ink)

                        Text(plan.priceText)
                            .font(.title2.weight(.bold).monospacedDigit())
                            .foregroundStyle(isSelected ? Palette.accent : Palette.ink)

                        Text(plan.unitText)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Palette.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .padding(.horizontal, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(isSelected ? Palette.accent.opacity(0.12) : Palette.surface.opacity(0.72))
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(isSelected ? Palette.accent : Palette.edge, lineWidth: isSelected ? 1.8 : 0.8)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Full-Screen Unclosable Force Update Gate

struct ForceUpdateBlockingView: View {
    @Environment(\.openURL) private var openURL
    @State private var account = VouserAccountStore.shared
    @State private var checking = false

    private var messageText: String {
        if !account.forceUpdateMessage.trimmed.isEmpty {
            return account.forceUpdateMessage
        }
        let target = account.minRequiredVersion.trimmed.isEmpty ? "1.0.0" : account.minRequiredVersion
        return L("当前版本已停用，请更新至 Vouser \(target) 及以上版本后继续使用。",
                 "This version is no longer supported. Please update to Vouser \(target) or later to continue.")
    }

    var body: some View {
        let _ = LanguageManager.shared.current
        VStack(spacing: 22) {
            Spacer()

            Image("VouserBrand")
                .resizable()
                .scaledToFit()
                .frame(width: 72, height: 72)
                .clipShape(.rect(cornerRadius: 18, style: .continuous))
                .accessibilityHidden(true)

            VStack(spacing: 10) {
                Text("需要更新版本")
                    .font(.title.bold())
                    .foregroundStyle(Palette.ink)
                Text(messageText)
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }

            VStack(spacing: 8) {
                LabeledContent("当前版本") {
                    Text("\(VouserServerConfig.currentVersion) (\(VouserServerConfig.currentBuild))")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Palette.muted)
                }
                LabeledContent("最低要求") {
                    let ver = account.minRequiredVersion.trimmed.isEmpty ? "1.0.0" : account.minRequiredVersion
                    Text("\(ver) (\(account.minRequiredBuild))")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Palette.accent)
                }
            }
            .padding(16)
            .travelPanel(radius: 20)

            VStack(spacing: 10) {
                if let url = URL(string: account.forceUpdateURL), !account.forceUpdateURL.trimmed.isEmpty {
                    Button {
                        openURL(url)
                    } label: {
                        Text("前往更新")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Palette.buttonFill)
                }

                Button {
                    Task {
                        checking = true
                        await account.loadAuthConfig()
                        checking = false
                    }
                } label: {
                    HStack(spacing: 8) {
                        if checking { ProgressView().controlSize(.small) }
                        Text("重新检查")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.glass)
                .disabled(checking)
            }

            Spacer()
        }
        .padding(.horizontal, 26)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { TravelBackground() }
        .interactiveDismissDisabled(true)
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
