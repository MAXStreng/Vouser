import ActivityKit
import AuthenticationServices
import AVFoundation
import Combine
import CoreBluetooth
import CoreLocation
import EventKit
import Network
import SwiftUI
import UIKit
import UserNotifications

enum AppearanceMode: String, CaseIterable {
    case system, light, dark

    var title: String {
        switch self {
        case .system: L("跟随系统", "System")
        case .light: L("浅色", "Light")
        case .dark: L("深色", "Dark")
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum ReminderTone: String, CaseIterable {
    case system, softBell, waymark, silent

    static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: "reminderTone") ?? "") ?? .system
    }

    var title: String {
        switch self {
        case .system: L("系统默认", "System Default")
        case .softBell: L("轻铃", "Soft Bell")
        case .waymark: L("启程", "Waymark")
        case .silent: L("静音", "Silent")
        }
    }

    var sound: UNNotificationSound? {
        switch self {
        case .system: .default
        case .silent: nil
        case .softBell: UNNotificationSound(named: UNNotificationSoundName(rawValue: "SoftBell.wav"))
        case .waymark: UNNotificationSound(named: UNNotificationSoundName(rawValue: "Waymark.wav"))
        }
    }
}

extension View {
    func settingsPage(_ title: String) -> some View {
        scrollContentBackground(.hidden)
            .background { TravelBackground() }
            .navigationTitle(LocalizedStringKey(title))
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct VouserSettingsPage: View {
    var body: some View {
        let _ = LanguageManager.shared.current
        ScrollView {
            VStack(spacing: 10) {
                row("账户信息", icon: "person.crop.circle", color: Palette.accent) {
                    AccountSettingsPage()
                }
                row("数据同步与恢复", icon: "icloud.and.arrow.up", color: Palette.aqua) { DataSyncSettingsPage() }
                row("偏好设置", icon: "slider.horizontal.3", color: Palette.aqua) { PreferenceSettingsPage() }
                row("外观与个性化", icon: "paintbrush", color: Palette.violet) { AppearanceSettingsPage() }
                row("通知与提醒", icon: "bell", color: Palette.amber) { ReminderSettingsPage() }
                row("隐私与权限", icon: "hand.raised", color: Palette.success) { PrivacySettingsPage() }
                row("使用教程与相关文档", icon: "book.pages", color: Palette.aqua) { GuideAndDocsSettingsPage() }
                row("关于", icon: "info.circle", color: Palette.accent) { AboutSettingsPage() }
            }
            .padding(20)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .settingsPage("设置")
    }

    private func row<Destination: View>(_ title: String, icon: String, color: Color,
                                        @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(width: 36, height: 36)
                    .background(color.opacity(0.13), in: .rect(cornerRadius: 11))
                    .accessibilityHidden(true)
                Text(LocalizedStringKey(title)).font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
    }
}

private struct AccountSettingsPage: View {
    @State private var account = VouserAccountStore.shared
    @State private var confirmingSignOut = false
    @State private var showingChangePassword = false
    @State private var deviceToKick: LoggedInDevice?
    @State private var actionError: String?

    var body: some View {
        let _ = LanguageManager.shared.current
        Form {
            if let user = account.currentUser, account.isAuthenticated {
                Section("账号概览") {
                    LabeledContent("UID") {
                        Text(user.uid)
                            .font(.body.monospacedDigit().weight(.semibold))
                            .textSelection(.enabled)
                    }
                    LabeledContent("用户名", value: user.username)
                    LabeledContent("登录方式", value: user.providerKind.title)
                    LabeledContent("会员状态") {
                        if user.isMember {
                            Text(user.membershipRemainingText.map { "Vouser Pro · \($0)" } ?? "Vouser Pro")
                                .foregroundStyle(Palette.amber)
                        } else {
                            Text(L("免费版", "Free"))
                                .foregroundStyle(Palette.muted)
                        }
                    }
                    if !user.isLifetimeMember {
                        Button {
                            account.presentMembershipGate(nil)
                        } label: {
                            Label(
                                user.isMember ? L("管理或升级会员计划", "Manage or Upgrade Plan") : L("查看 Vouser Pro 会员计划", "View Vouser Pro Plans"),
                                systemImage: "crown.fill"
                            )
                            .foregroundStyle(Palette.accent)
                        }
                    }
                }

                Section {
                    ForEach(user.devices) { device in
                        HStack(spacing: 12) {
                            Image(systemName: device.deviceModel.lowercased().contains("ipad") ? "ipad" : "iphone")
                                .font(.title3)
                                .foregroundStyle(device.isCurrent ? Palette.accent : Palette.muted)
                                .frame(width: 34, height: 34)
                                .background((device.isCurrent ? Palette.accent : Palette.muted).opacity(0.12), in: .rect(cornerRadius: 9))

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(device.deviceName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Palette.ink)
                                    if device.isCurrent {
                                        Text("当前设备")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(Palette.accent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Palette.accent.opacity(0.12), in: .capsule)
                                    }
                                }
                                Text("\(device.deviceModel) · \(device.osVersion)")
                                    .font(.caption)
                                    .foregroundStyle(Palette.muted)
                            }
                            Spacer(minLength: 6)
                            if !device.isCurrent {
                                Button("踢出", role: .destructive) {
                                    deviceToKick = device
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.glass)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text(L("已登录设备（\(user.devices.count)/\(user.maxDevices)）",
                           "Signed-in Devices (\(user.devices.count)/\(user.maxDevices))"))
                }

                Section {
                    if user.providerKind == .account {
                        Button("修改密码", systemImage: "key.fill") {
                            showingChangePassword = true
                        }
                    }
                    Button("退出登录", role: .destructive) {
                        confirmingSignOut = true
                    }
                }
            } else {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("当前为游客状态")
                            .font(.headline)
                            .foregroundStyle(Palette.ink)
                        Button {
                            account.showingAuthSheet = true
                        } label: {
                            Label("登录或注册账号", systemImage: "person.badge.key.fill")
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(Palette.buttonFill)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .settingsPage("账户信息")
        .refreshable { await account.refreshSession() }
        .task {
            await account.refreshSession()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { break }
                if account.isAuthenticated {
                    await account.refreshSession()
                }
            }
        }
        .sheet(isPresented: $showingChangePassword) {
            ChangePasswordSheet()
        }
        .alert("踢出该设备？", isPresented: Binding(
            get: { deviceToKick != nil },
            set: { if !$0 { deviceToKick = nil } }
        )) {
            Button("取消", role: .cancel) { deviceToKick = nil }
            Button("踢出", role: .destructive) {
                guard let target = deviceToKick else { return }
                deviceToKick = nil
                Task {
                    actionError = await account.kickDevice(target.deviceID)
                }
            }
        } message: {
            if let target = deviceToKick {
                Text("「\(target.deviceName)」将立即下线，需要重新登录才能使用。")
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
        .alert("退出当前账号？", isPresented: $confirmingSignOut) {
            Button("取消", role: .cancel) {}
            Button("退出登录", role: .destructive) {
                Task { await account.signOut() }
            }
        } message: {
            Text("退出后将进入游客状态，无法编辑个人资料或使用会员专属功能。")
        }
    }
}

private struct PreferenceSettingsPage: View {
    @AppStorage("launchTab") private var launchTab = VouserTab.home
    @AppStorage("travelFormatLanguage") private var language = TravelFormatLanguage.chinese
    @AppStorage("travelClock") private var clock = TravelClock.twentyFourHour
    @AppStorage("travelDistance") private var distance = TravelDistance.metric
    @AppStorage(TravelHomeCurrency.storageKey) private var homeCurrency = TravelHomeCurrency.defaultCode

    var body: some View {
        let _ = LanguageManager.shared.current
        Form {
            Section("启动") {
                Picker("启动时打开", selection: $launchTab) {
                    ForEach(VouserTab.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            Section {
                NavigationLink { AISettingsPage() } label: { Label("Vouser AI", systemImage: "sparkles") }
            }
            Section("地图") {
                NavigationLink { MapProviderSettingsPage() } label: { Label("地图数据来源", systemImage: "map") }
            }
            Section("货币") {
                Picker("母币种", selection: $homeCurrency) {
                    ForEach(TravelHomeCurrency.supportedCodes, id: \.self) { code in
                        Text(TravelHomeCurrency.displayName(for: code, language: language)).tag(code)
                    }
                }
            }
            Section {
                Picker("语言与地区格式", selection: $language) {
                    Text("跟随系统").tag(TravelFormatLanguage.system)
                    Text("简体中文").tag(TravelFormatLanguage.chinese)
                    Text("English").tag(TravelFormatLanguage.english)
                }
                Picker("时间格式", selection: $clock) {
                    Text("跟随系统").tag(TravelClock.system)
                    Text("12 小时制").tag(TravelClock.twelveHour)
                    Text("24 小时制").tag(TravelClock.twentyFourHour)
                }
                Picker("距离单位", selection: $distance) {
                    Text("公制（米、公里）").tag(TravelDistance.metric)
                    Text("英制（英尺、英里）").tag(TravelDistance.imperial)
                }
            }
            Section("格式预览") {
                LabeledContent("日期与时间") {
                    Text(Date.now.travelText("yyyy年M月d日 HH:mm", in: .current, language: language, clock: clock))
                        .foregroundStyle(Palette.muted)
                }
                LabeledContent("距离格式") {
                    Text(distance.text(meters: 3_500, locale: language.locale))
                        .foregroundStyle(Palette.muted)
                }
                LabeledContent("数字格式") {
                    Text(TravelCurrencyFormat.number(12_345.67, minDigits: 2, maxDigits: 2, language: language))
                        .foregroundStyle(Palette.muted)
                }
                LabeledContent("金额格式") {
                    Text(TravelCurrencyFormat.format(1_234.56, currency: homeCurrency, language: language))
                        .foregroundStyle(Palette.muted)
                }
            }
        }
        .settingsPage(L("偏好设置", "Preferences", language: language))
        .onChange(of: language) { _, newValue in
            LanguageManager.shared.select(newValue)
            clock = newValue.defaultClock
            distance = newValue.defaultDistance
        }
    }
}

private struct AppearanceSettingsPage: View {
    @AppStorage("appearanceMode") private var appearance = AppearanceMode.system
    @AppStorage("animatedBackground") private var animated = true
    @State private var themeManager = ThemeManager.shared
    @State private var account = VouserAccountStore.shared

    private let columns = [GridItem(.adaptive(minimum: 90), spacing: 10)]

    var body: some View {
        Form {
            Section("显示") {
                Picker("显示模式", selection: $appearance) {
                    ForEach(AppearanceMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("动态渐变背景", isOn: $animated)
            }
            Section {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(AppTheme.allCases) { option in
                        let selected = themeManager.current == option
                        let locked = !account.canUseTheme(option)
                        Button {
                            if locked {
                                account.presentMembershipGate(L("星靛以外的主题配色为会员专属功能。", "Additional themes require Vouser Pro."))
                                return
                            }
                            withAnimation(.smooth(duration: 0.25)) {
                                themeManager.select(option)
                            }
                        } label: {
                            VStack(spacing: 8) {
                                ZStack {
                                    Circle()
                                        .fill(option.swatchColor)
                                        .frame(width: 34, height: 34)
                                        .opacity(locked ? 0.65 : 1)
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.white)
                                    } else if locked {
                                        Image(systemName: "lock.fill")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                                .padding(3)
                                .overlay {
                                    if selected {
                                        Circle().strokeBorder(option.swatchColor, lineWidth: 2)
                                    }
                                }
                                Text(option.title)
                                    .font(.caption.weight(selected ? .bold : .medium))
                                    .foregroundStyle(selected ? Palette.ink : Palette.muted)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                selected ? option.swatchColor.opacity(0.14) : Palette.surface.opacity(0.55),
                                in: .rect(cornerRadius: 14)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 14)
                                    .strokeBorder(selected ? option.swatchColor.opacity(0.6) : Palette.edge)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L("主题色，\(option.title)", "Theme color, \(option.title)"))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("主题色调")
            }
            Section("图标") {
                NavigationLink { AppIconsPage() } label: { Label("App 图标", systemImage: "app.dashed") }
            }
        }
        .settingsPage("外观与个性化")
    }
}

private struct ReminderSettingsPage: View {
    @Environment(TripStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var feedback: String?
    @State private var testing = false
    @State private var notificationHint = ""
    @State private var activityAllowed = false
    @AppStorage("reminderTone") private var tone = ReminderTone.system
    @AppStorage("activityReminderLead") private var lead = 30

    var body: some View {
        Form {
            Section {
                Picker("提醒铃声", selection: $tone) {
                    ForEach(ReminderTone.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("新建活动默认提前", selection: $lead) {
                    ForEach([5, 10, 15, 30, 45, 60], id: \.self) { Text(L("\($0) 分钟", "\($0) min")).tag($0) }
                }
            }
            Section {
                Text(notificationHint).font(.footnote).foregroundStyle(.secondary)
                TestReminderRows()
                Button(L("重新安排提醒", "Reschedule alerts"), systemImage: "arrow.clockwise") {
                    store.syncNotifications(requestPermission: true)
                    store.live.update(store.trips)
                }
            } header: { Text(L("通知检查", "Notification check")) }
            Section {
                LabeledContent(L("系统实时活动", "Live Activities"),
                               value: activityAllowed ? L("已允许", "Allowed") : L("已关闭", "Off"))
                if let issue = LiveCountdowns.extensionIssue {
                    Text(issue).foregroundStyle(Palette.danger).font(.footnote)
                }
                Button(L("测试锁屏与灵动岛", "Test Lock Screen and Dynamic Island"), systemImage: "timer") {
                    testing = true
                    Task {
                        let (_, message) = await store.live.startSampleTestActivity()
                        feedback = message
                        testing = false
                    }
                }.disabled(testing)
                if store.live.isSampleTestRunning {
                    Button(L("结束测试", "End test"), role: .destructive) {
                        Task { await store.live.stopSampleTestActivity(); feedback = nil }
                    }
                }
                if let feedback { Text(feedback).font(.footnote) }
                Button(L("打开系统设置", "Open iOS Settings"), systemImage: "gear") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            } header: { Text(L("灵动岛与实时活动", "Dynamic Island & Live Activities")) }
              footer: { Text(L("普通通知与倒计时需分别设置。请在有开始时间的行程中开启「在锁屏和灵动岛显示」。示例旅行不触发实际提醒。", "Alerts and countdowns are separate. Enable Live Activities for a timed stop. Example trips skip alerts.")) }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            activityAllowed = ActivityAuthorizationInfo().areActivitiesEnabled
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            if settings.authorizationStatus == .denied {
                notificationHint = L("通知已关闭，请在系统设置中允许通知。", "Allow notifications in iOS Settings.")
            } else if settings.authorizationStatus == .notDetermined {
                notificationHint = L("尚未授权，可发送测试提醒以申请权限。", "Send a test alert to request permission.")
            } else if settings.lockScreenSetting != .enabled || settings.alertSetting != .enabled {
                notificationHint = L("锁屏或横幅提醒未开启，请检查系统通知设置。", "Check Lock Screen and banner settings.")
            } else { notificationHint = L("锁屏和横幅通知已开启", "Lock Screen and banner alerts enabled") }
        }
        .settingsPage("通知与提醒")
    }
}

struct TestReminderRows: View {
    @Environment(TripStore.self) private var store
    @State private var testMessage: String?
    @State private var testing = false

    var body: some View {
        Button("发送测试提醒", systemImage: "bell.badge") {
            testing = true
            Task { await sendTest() }
        }
        .disabled(testing)
        if let testMessage { Text(testMessage).font(.footnote).foregroundStyle(.secondary) }
    }

    @MainActor private func sendTest() async {
        defer { testing = false }
        let center = UNUserNotificationCenter.current()
        let tone = ReminderTone.current
        do {
            var settings = await center.notificationSettings()
            if settings.authorizationStatus == .notDetermined {
                _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
                settings = await center.notificationSettings()
            }
            store.syncNotifications()
            guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else {
                testMessage = L("请先在「隐私与权限」中开启通知。", "Enable Notifications in Privacy & Permissions first.")
                DeveloperLog.shared.record("通知", "测试提醒未排入，系统授权状态 \(settings.authorizationStatus.rawValue)")
                return
            }
            let content = UNMutableNotificationContent()
            content.title = L("Vouser 测试提醒", "Vouser Test Alert")
            content.body = L("行程提醒会使用你选择的铃声。", "Trip alerts will play with your selected tone.")
            content.sound = tone.sound
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
            try await center.add(UNNotificationRequest(identifier: "vouser.settings.test", content: content, trigger: trigger))
            testMessage = tone != .silent && settings.soundSetting != .enabled
                ? L("测试提醒已排入。系统通知声音当前未开启。", "Test alert scheduled (notification sound is currently off).")
                : L("测试提醒已排入，将在约 2 秒后送达。", "Test alert scheduled—arriving in ~2 seconds.")
            DeveloperLog.shared.record("通知", "测试提醒已排入，铃声 \(tone.title)")
        } catch {
            testMessage = L("测试提醒未能排入，请重试。", "Couldn't schedule test alert. Please try again.")
            DeveloperLog.shared.failure("通知", "测试提醒失败", error)
        }
    }
}

private struct AppIconsPage: View {
    @Environment(\.scenePhase) private var phase
    @AppStorage("selectedAppIcon") private var savedIcon = ""
    @State private var account = VouserAccountStore.shared
    @State private var selected: String?
    @State private var changing = false
    @State private var suppressPhaseSyncUntil = Date.distantPast
    @State private var error: String?

    private let options = [
        (name: "AppIcon", title: "默认", preview: "IconPreviewDefault"),
        (name: "VouserNight", title: "深夜", preview: "IconPreviewNight"),
        (name: "VouserGraphite", title: "石墨", preview: "IconPreviewGraphite")
    ]

    init() {
        let systemIcon = UIApplication.shared.alternateIconName
        let stored = UserDefaults.standard.string(forKey: "selectedAppIcon") ?? ""
        _selected = State(initialValue: systemIcon ?? (stored.isEmpty ? nil : stored))
    }

    var body: some View {
        List {
            ForEach(options, id: \.name) { icon in
                let target: String? = icon.name == "AppIcon" ? nil : icon.name
                let locked = !account.canUseAppIcon(icon.name)
                Button {
                    if locked {
                        account.presentMembershipGate(L("更换其他 App 图标为会员专属功能。", "Alternate App icons require Vouser Pro."))
                        return
                    }
                    guard selected != target else { return }
                    changing = true
                    suppressPhaseSyncUntil = Date.now.addingTimeInterval(4)
                    Task { @MainActor in
                        defer { changing = false }
                        let previous = selected
                        selected = target
                        do {
                            try await UIApplication.shared.setAlternateIconName(target)
                            savedIcon = target ?? ""
                            selected = target
                            suppressPhaseSyncUntil = Date.now.addingTimeInterval(2.5)
                            error = nil
                        } catch {
                            selected = previous
                            suppressPhaseSyncUntil = .distantPast
                            self.error = "未能更换图标，请返回设置后重试。"
                        }
                    }
                } label: {
                    HStack(spacing: 14) {
                        Image(icon.preview).resizable().scaledToFit().frame(width: 48, height: 48)
                            .clipShape(.rect(cornerRadius: 11))
                        Text(icon.title).foregroundStyle(Palette.ink)
                        Spacer()
                        if locked {
                            Label("Pro", systemImage: "lock.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Palette.amber)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Palette.amber.opacity(0.14), in: .capsule)
                        } else if selected == target {
                            Image(systemName: "checkmark")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Palette.accent)
                                .accessibilityLabel("已选择")
                        }
                    }
                }
                .disabled(changing || !UIApplication.shared.supportsAlternateIcons)
            }
            if let error { Text(error).foregroundStyle(Palette.danger) }
            if !UIApplication.shared.supportsAlternateIcons { Text("此设备暂不支持切换图标。") }
        }
        .settingsPage("App 图标")
        .onChange(of: phase) { _, newPhase in
            guard newPhase == .active, !changing, Date.now > suppressPhaseSyncUntil else { return }
            if let actual = UIApplication.shared.alternateIconName {
                selected = actual
                savedIcon = actual
            } else if savedIcon.isEmpty {
                selected = nil
            }
        }
    }
}

@MainActor
final class MapLocationAccess: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager: CLLocationManager
    @Published private(set) var status: CLAuthorizationStatus
    @Published private(set) var alwaysUpgradeRequested = false
    @Published private(set) var fix: CLLocation?
    @Published private(set) var locating = false
    @Published var message: String?
    private var awaitingPermission = false
    private var pendingAlwaysUpgrade = false

    override init() {
        let manager = CLLocationManager()
        self.manager = manager
        status = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func authorize() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
    }

    func authorizeAlways() {
        switch manager.authorizationStatus {
        case .notDetermined:
            pendingAlwaysUpgrade = true
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse where !alwaysUpgradeRequested:
            pendingAlwaysUpgrade = false
            alwaysUpgradeRequested = true
            manager.requestAlwaysAuthorization()
        default:
            break
        }
    }

    func locate() {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            guard !locating else { return }
            fix = nil
            message = nil
            locating = true
            manager.requestLocation()
        case .notDetermined:
            awaitingPermission = true
            authorize()
        default:
            DeveloperLog.shared.record("定位", "定位不可用，系统授权状态 \(status.rawValue)")
            message = L("定位不可用，可在系统设置中查看 Vouser 的定位权限。", "Location is unavailable. Check Vouser's location permission in System Settings.")
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        status = manager.authorizationStatus
        if status == .authorizedWhenInUse && pendingAlwaysUpgrade && !alwaysUpgradeRequested {
            pendingAlwaysUpgrade = false
            alwaysUpgradeRequested = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, self.manager.authorizationStatus == .authorizedWhenInUse else { return }
                self.manager.requestAlwaysAuthorization()
            }
        } else if status == .authorizedAlways {
            pendingAlwaysUpgrade = false
            alwaysUpgradeRequested = false
        } else if status == .denied || status == .restricted {
            pendingAlwaysUpgrade = false
        }
        guard awaitingPermission, status != .notDetermined else { return }
        awaitingPermission = false
        locate()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        locating = false
        fix = locations.last
        if fix != nil { DeveloperLog.shared.record("定位", "单次定位成功") }
        else { message = L("暂时无法取得位置，请稍后重试。", "Unable to determine your location right now. Please try again later.") }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        locating = false
        DeveloperLog.shared.failure("定位", "单次定位失败", error)
        message = L("暂时无法取得位置，请稍后重试。", "Unable to determine your location right now. Please try again later.")
    }
}

enum TripCalendarWriter {
    enum SyncOutcome {
        case created, updated, missingStartTime, permissionRequired
    }

    static var status: EKAuthorizationStatus {
        EKEventStore.authorizationStatus(for: .event)
    }

    static var isFullAccess: Bool {
        status == .fullAccess
    }

    @MainActor
    static func requestFullAccess() async -> Bool {
        let store = EKEventStore()
        do {
            _ = try await store.requestFullAccessToEvents()
        } catch {
            DeveloperLog.shared.failure("日历", "申请日历权限失败", error)
        }
        return status == .fullAccess
    }

    @MainActor
    static func syncStop(_ stop: Stop, tripTitle: String) async throws -> SyncOutcome {
        guard let start = stop.start else { return .missingStartTime }
        let store = EKEventStore()
        if status == .notDetermined {
            _ = await requestFullAccess()
        }
        guard status == .fullAccess else { return .permissionRequired }

        let stopURL = URL(string: "vouser://stop/\(stop.id.uuidString)")
        let rangeStart = start.addingTimeInterval(-7 * 86400)
        let rangeEnd = start.addingTimeInterval(7 * 86400)
        let predicate = store.predicateForEvents(withStart: rangeStart, end: rangeEnd, calendars: nil)
        let existing = stopURL.flatMap { targetURL in
            store.events(matching: predicate).first { $0.url == targetURL }
        }

        let event = existing ?? EKEvent(eventStore: store)
        if existing == nil {
            guard let targetCalendar = store.defaultCalendarForNewEvents else {
                return .permissionRequired
            }
            event.calendar = targetCalendar
        }

        let cleanTitle = stop.title.trimmed
        event.title = cleanTitle.isEmpty ? "Vouser 行程" : cleanTitle
        event.startDate = start
        let rawEnd = stop.scheduledEnd ?? start.addingTimeInterval(3600)
        event.endDate = rawEnd > start ? rawEnd : start.addingTimeInterval(1800)
        event.timeZone = stop.zone
        event.url = stopURL

        let placeLabel = stop.navigablePlace.label.trimmed
        let placeAddr = stop.navigablePlace.address.trimmed
        if !placeLabel.isEmpty && !placeAddr.isEmpty && placeAddr != placeLabel {
            event.location = "\(placeLabel) · \(placeAddr)"
        } else {
            event.location = placeLabel.isEmpty ? (placeAddr.isEmpty ? nil : placeAddr) : placeLabel
        }

        var noteLines: [String] = []
        let cleanTrip = tripTitle.trimmed
        if !cleanTrip.isEmpty { noteLines.append("Vouser 行程：\(cleanTrip)") }
        for entry in stop.allMemoEntries {
            noteLines.append(entry.displayText)
        }
        event.notes = noteLines.isEmpty ? nil : noteLines.joined(separator: "\n")

        try store.save(event, span: .thisEvent, commit: true)
        DeveloperLog.shared.record("日历", existing != nil ? "已更新系统日历日程" : "已写入系统日历日程")
        return existing != nil ? .updated : .created
    }
}

@MainActor
private final class BluetoothPermissionProbe: NSObject, CBCentralManagerDelegate {
    private var manager: CBCentralManager?
    var onAuthorizationChange: ((CBManagerAuthorization) -> Void)?

    func request() {
        let current = CBManager.authorization
        if current == .notDetermined {
            manager = CBCentralManager(delegate: self, queue: nil,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: false])
        }
        onAuthorizationChange?(current)
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let auth = CBManager.authorization
        Task { @MainActor [weak self] in
            self?.onAuthorizationChange?(auth)
        }
    }
}

struct AmapPrivacyRows: View {
    @State private var settings = MapProviderSettings.shared

    var body: some View {
        Toggle("同意使用高德底图", isOn: Binding(
            get: { settings.amapConsent },
            set: { settings.setAmapConsent($0) }
        ))
        if let privacy = URL(string: "https://lbs.amap.com/pages/privacy/") {
            Link("高德开放平台隐私政策", destination: privacy)
        }
    }
}

private enum MapPrivacyProvider: String, CaseIterable, Identifiable {
    case amap, apple, tomTom

    var id: Self { self }

    var title: String {
        switch self {
        case .amap: L("高德地图（Amap）隐私与政策", "Amap Privacy & Policy")
        case .apple: L("Apple Map 隐私与政策", "Apple Maps Privacy & Policy")
        case .tomTom: L("TomTom 隐私与政策", "TomTom Privacy & Policy")
        }
    }

    var icon: String {
        switch self {
        case .amap: "map"
        case .apple: "location.north.circle"
        case .tomTom: "globe"
        }
    }

    var summary: String {
        switch self {
        case .amap:
            L("在中国大陆地区提供底图渲染、地点检索与路线规划服务。使用前需要你的明确隐私授权，你可随时在本页管理开关。",
              "Provides base maps, place search, and routing in Mainland China. Explicit privacy consent is required before use and can be toggled here anytime.")
        case .apple:
            L("提供 Apple 地图 POI 检索、地点详单、Look Around 环视与标准路线计算，遵循 Apple 平台隐私与端侧位置最小化原则。",
              "Provides Apple Maps POI search, place details, Look Around, and standard routing in accordance with Apple platform privacy principles.")
        case .tomTom:
            L("在海外及跨境场景提供 POI 分类检索与含实时路况的路线规划能力。仅发送检索关键词、范围或起终点坐标用于返回路线与地点结果。",
              "Provides POI category search and live traffic routing for international destinations. Only search queries, bounds, and route coordinates are sent.")
        }
    }

    var policyLabel: String {
        switch self {
        case .amap: L("查看高德开放平台隐私政策", "View Amap Privacy Policy")
        case .apple: L("查看 Apple 地图隐私与法律声明", "View Apple Maps Privacy Policy")
        case .tomTom: L("查看 TomTom 隐私政策", "View TomTom Privacy Policy")
        }
    }

    var policyURL: URL? {
        switch self {
        case .amap: URL(string: "https://lbs.amap.com/pages/privacy/")
        case .apple: URL(string: L("https://www.apple.com/legal/privacy/data/zh-cn/apple-maps/",
                                   "https://www.apple.com/legal/privacy/data/en/apple-maps/"))
        case .tomTom: URL(string: "https://www.tomtom.com/privacy/")
        }
    }
}

private struct MapProviderPrivacyDetailPage: View {
    let provider: MapPrivacyProvider

    var body: some View {
        Form {
            Section("服务与数据处理说明") {
                Text(provider.summary)
                    .font(.subheadline)
                    .foregroundStyle(Palette.ink)
            }

            if provider == .amap {
                Section("授权管理") {
                    AmapPrivacyRows()
                }
            } else if let url = provider.policyURL {
                Section("官方文档") {
                    Link(provider.policyLabel, destination: url)
                }
            }
        }
        .settingsPage(provider.title)
    }
}

private enum SystemAccessItem: String, Identifiable {
    case notifications, location, calendar, liveActivity, camera, network, bluetooth, photosAndFiles

    var id: Self { self }

    var title: String {
        switch self {
        case .notifications: L("通知权限", "Notifications")
        case .location: L("定位权限", "Location")
        case .calendar: L("日历权限", "Calendar")
        case .liveActivity: L("实时活动 / 灵动岛权限", "Live Activities / Dynamic Island")
        case .camera: L("相机权限", "Camera")
        case .network: L("当前网络", "Network")
        case .bluetooth: L("蓝牙", "Bluetooth")
        case .photosAndFiles: L("相册与文件", "Photos & Files")
        }
    }

    var icon: String {
        switch self {
        case .notifications: "bell.badge.fill"
        case .location: "location.fill"
        case .calendar: "calendar.badge.plus"
        case .liveActivity: "timer"
        case .camera: "camera.fill"
        case .network: "wifi"
        case .bluetooth: "dot.radiowaves.left.and.right"
        case .photosAndFiles: "photo.on.rectangle.angled"
        }
    }

    var color: Color {
        switch self {
        case .notifications: Palette.amber
        case .location: Palette.success
        case .calendar: Palette.accent
        case .liveActivity: Palette.violet
        case .camera: Palette.violet
        case .network: Palette.aqua
        case .bluetooth: Palette.aqua
        case .photosAndFiles: Palette.accent
        }
    }

    var explanation: String {
        switch self {
        case .notifications:
            L("用于在行程开始前或指定固定时刻发送本地通知提醒，支持跨时区墙上时间自动校准与定制提醒铃声。",
              "Used to deliver local schedule reminders before stops or at fixed times across destination time zones with custom sounds.")
        case .location:
            L("用于在地图页面显示当前所在位置、计算距离与推荐附近地点；始终允许定位可保障全流程持续位置服务可用。",
              "Shows your current position on the map, calculates distances, and powers nearby place discovery; Always permission keeps location continuous.")
        case .calendar:
            L("用于将已确定时间的旅行日程直接同步写入系统日历，并在日期或备注变更时精准定位更新对应日历事件，避免重复创建。",
              "Writes scheduled stops directly into iOS Calendar and updates matching events accurately without duplicates.")
        case .liveActivity:
            L("用于在临近航班、车次或活动开始时，于灵动岛与锁屏界面展示实时倒计时、进度条与预约凭证信息。",
              "Displays live countdowns, progress bars, and booking info on the Lock Screen and Dynamic Island before stops begin.")
        case .camera:
            L("用于在随记、票券与证件夹、行程票券、旅行封面、账本封面与个人头像中现场拍摄照片。仅在你主动点击拍照时调用系统原生相机，照片仅保存于本地设备。",
              "Used when you choose to take a photo directly in Notes, Wallet, Stop Tickets, Trip Covers, Ledger Covers, or Avatar. Captured photos stay local on your device.")
        case .network:
            L("用于发起地图底图加载、地点搜索、路线规划与参考汇率查询。无网络时仍可离线查看本地保存的行程、清单、随记与票券卡包。",
              "Loads maps, place search, routing, and live exchange quotes. Saved trips, checklists, notes, and wallet cards remain available offline.")
        case .bluetooth:
            L("用于支持旅途周边设备连接与近场定位辅助功能。仅在系统授权允许范围内工作，不会私自收集无关设备标识。",
              "Supports nearby travel accessory connectivity and proximity assistance within iOS authorization boundaries.")
        case .photosAndFiles:
            L("Vouser 通过系统原生相册与文件选择器（PhotosPicker / UIDocumentPicker）读取图片或 PDF 凭证，仅访问你主动勾选的单个项目，无需授予定向全量相册读取权限。",
              "Vouser uses system PhotosPicker and DocumentPicker to read only the photos or PDFs you explicitly select—never scanning your full library.")
        }
    }
}

private struct SystemPermissionsAndConnectionsPage: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @StateObject private var location = MapLocationAccess()
    @State private var bluetoothProbe = BluetoothPermissionProbe()
    @State private var notifications = L("正在读取", "Checking")
    @State private var calendarStatus: EKAuthorizationStatus = TripCalendarWriter.status
    @State private var bluetoothStatus: CBManagerAuthorization = CBManager.authorization
    @State private var cameraStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var activityEnabled = false
    @State private var network = L("正在检测", "Checking")

    var body: some View {
        let _ = LanguageManager.shared.current
        Form {
            Section("系统授权") {
                NavigationLink {
                    SystemPermissionDetailPage(item: .notifications)
                } label: {
                    LabeledContent("通知权限", value: notifications)
                }
                NavigationLink {
                    SystemPermissionDetailPage(item: .location)
                } label: {
                    LabeledContent("定位权限", value: locationLabel)
                }
                NavigationLink {
                    SystemPermissionDetailPage(item: .calendar)
                } label: {
                    LabeledContent("日历权限", value: calendarLabel)
                }
                NavigationLink {
                    SystemPermissionDetailPage(item: .liveActivity)
                } label: {
                    LabeledContent("实时活动 / 灵动岛权限", value: activityEnabled ? L("已允许", "Allowed") : L("已关闭", "Off"))
                }
                NavigationLink {
                    SystemPermissionDetailPage(item: .camera)
                } label: {
                    LabeledContent("相机权限", value: cameraLabel)
                }
            }

            Section("连接与文件访问") {
                NavigationLink {
                    SystemPermissionDetailPage(item: .network)
                } label: {
                    LabeledContent("当前网络", value: network)
                }
                NavigationLink {
                    SystemPermissionDetailPage(item: .bluetooth)
                } label: {
                    LabeledContent("蓝牙", value: bluetoothLabel)
                }
                NavigationLink {
                    SystemPermissionDetailPage(item: .photosAndFiles)
                } label: {
                    LabeledContent("相册与文件", value: L("仅访问你选取的项目", "Selected Items Only"))
                }
            }

            Section {
                Button("打开 Vouser 系统设置", systemImage: "gear") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
        }
        .settingsPage("系统授权与连接访问")
        .onAppear {
            bluetoothProbe.onAuthorizationChange = { status in
                bluetoothStatus = status
            }
        }
        .task(id: phase) {
            if phase == .active { await refresh() }
        }
        .task {
            let monitor = NWPathMonitor()
            let updates = AsyncStream<String> { continuation in
                monitor.pathUpdateHandler = { path in
                    let label: String
                    if path.status != .satisfied { label = L("未连接", "Offline") }
                    else if path.usesInterfaceType(.wifi) { label = "Wi‑Fi" }
                    else if path.usesInterfaceType(.cellular) { label = L("蜂窝数据", "Cellular") }
                    else if path.usesInterfaceType(.wiredEthernet) { label = L("有线网络", "Ethernet") }
                    else { label = L("已连接", "Connected") }
                    continuation.yield(label)
                }
                continuation.onTermination = { _ in monitor.cancel() }
                monitor.start(queue: DispatchQueue(label: "vouser.settings.network.level2"))
            }
            for await label in updates { network = label }
        }
    }

    private var locationLabel: String {
        switch location.status {
        case .notDetermined: L("待申请", "Not Requested")
        case .denied: L("已关闭", "Off")
        case .restricted: L("受系统限制", "Restricted")
        case .authorizedAlways: L("始终允许", "Always")
        case .authorizedWhenInUse: L("仅使用期间（需始终）", "While Using (Always Required)")
        @unknown default: L("未知", "Unknown")
        }
    }

    private var calendarLabel: String {
        switch calendarStatus {
        case .fullAccess: L("完全访问", "Full Access")
        case .writeOnly: L("仅允许添加", "Add Only")
        case .notDetermined: L("待申请", "Not Requested")
        case .denied: L("已关闭", "Off")
        case .restricted: L("受系统限制", "Restricted")
        @unknown default: L("未知", "Unknown")
        }
    }

    private var bluetoothLabel: String {
        switch bluetoothStatus {
        case .allowedAlways: L("已允许", "Allowed")
        case .notDetermined: L("待申请", "Not Requested")
        case .denied: L("已关闭", "Off")
        case .restricted: L("受系统限制", "Restricted")
        @unknown default: L("未知", "Unknown")
        }
    }

    private var cameraLabel: String {
        switch cameraStatus {
        case .authorized: L("已允许", "Allowed")
        case .notDetermined: L("待申请", "Not Requested")
        case .denied: L("已关闭", "Off")
        case .restricted: L("受系统限制", "Restricted")
        @unknown default: L("未知", "Unknown")
        }
    }

    @MainActor private func refresh() async {
        activityEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
        calendarStatus = TripCalendarWriter.status
        bluetoothStatus = CBManager.authorization
        cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: notifications = L("待申请", "Not Requested")
        case .denied: notifications = L("已关闭", "Off")
        case .authorized: notifications = settings.soundSetting == .enabled ? L("已允许", "Allowed") : L("已允许 · 声音关闭", "Allowed (Sound Off)")
        case .provisional: notifications = L("静默送达", "Provisional")
        case .ephemeral: notifications = L("临时允许", "Ephemeral")
        @unknown default: notifications = L("未知", "Unknown")
        }
    }
}

private struct SystemPermissionDetailPage: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(TripStore.self) private var store

    let item: SystemAccessItem

    @StateObject private var location = MapLocationAccess()
    @State private var bluetoothProbe = BluetoothPermissionProbe()
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var notificationSoundEnabled = false
    @State private var calendarStatus: EKAuthorizationStatus = TripCalendarWriter.status
    @State private var bluetoothStatus: CBManagerAuthorization = CBManager.authorization
    @State private var cameraStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var activityEnabled = false
    @State private var networkLabel = L("正在检测", "Checking")
    @State private var isNetworkOffline = false
    @State private var permissionError: String?

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        let _ = LanguageManager.shared.current
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: item.icon)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(item.color)
                            .frame(width: 44, height: 44)
                            .background(item.color.opacity(isDark ? 0.22 : 0.13), in: .rect(cornerRadius: 13))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.headline.weight(.bold))
                                .foregroundStyle(Palette.ink)
                            Text(L("当前状态：\(currentStatusLabel)", "Status: \(currentStatusLabel)"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(currentStatusColor)
                        }
                        Spacer()
                    }

                    Divider().overlay(Palette.edge)

                    Text(item.explanation)
                        .font(.subheadline)
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)

                    if let permissionError {
                        Text(permissionError)
                            .font(.caption)
                            .foregroundStyle(Palette.danger)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .travelPanel(radius: 22)

                actionSection
            }
            .padding(20)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .settingsPage(item.title)
        .onAppear {
            bluetoothProbe.onAuthorizationChange = { status in
                bluetoothStatus = status
            }
        }
        .task(id: phase) {
            if phase == .active { await refresh() }
        }
        .task {
            guard item == .network else { return }
            let monitor = NWPathMonitor()
            let updates = AsyncStream<String> { continuation in
                monitor.pathUpdateHandler = { path in
                    let label: String
                    if path.status != .satisfied { label = L("未连接", "Offline") }
                    else if path.usesInterfaceType(.wifi) { label = "Wi‑Fi" }
                    else if path.usesInterfaceType(.cellular) { label = L("蜂窝数据", "Cellular") }
                    else if path.usesInterfaceType(.wiredEthernet) { label = L("有线网络", "Ethernet") }
                    else { label = L("已连接", "Connected") }
                    continuation.yield(label)
                }
                continuation.onTermination = { _ in monitor.cancel() }
                monitor.start(queue: DispatchQueue(label: "vouser.settings.network.level3"))
            }
            for await label in updates {
                networkLabel = label
                isNetworkOffline = (label == "未连接" || label == "Offline")
            }
        }
    }

    @ViewBuilder
    private var actionSection: some View {
        switch item {
        case .notifications:
            VStack(spacing: 10) {
                if notificationStatus == .notDetermined {
                    primaryButton(L("开启系统通知权限", "Enable Notifications")) {
                        Task { await requestNotifications() }
                    }
                } else {
                    primaryButton(L("前往系统通知设置", "Open Notification Settings")) {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            openURL(url)
                        } else {
                            openSystemSettings()
                        }
                    }
                }
            }
        case .location:
            VStack(spacing: 10) {
                if location.status == .notDetermined {
                    primaryButton(L("申请始终允许定位", "Request Always Location Access")) {
                        location.authorizeAlways()
                    }
                } else if location.status == .authorizedWhenInUse && !location.alwaysUpgradeRequested {
                    primaryButton(L("升级为「始终允许」", "Upgrade to Always")) {
                        location.authorizeAlways()
                    }
                } else {
                    primaryButton(L("前往系统设置调整定位权限", "Open Location Settings")) {
                        openSystemSettings()
                    }
                }
            }
        case .calendar:
            VStack(spacing: 10) {
                if calendarStatus == .notDetermined {
                    primaryButton(L("申请日历完全访问权限", "Request Full Calendar Access")) {
                        Task {
                            _ = await TripCalendarWriter.requestFullAccess()
                            await refresh()
                        }
                    }
                } else {
                    primaryButton(L("前往系统设置管理日历权限", "Open Calendar Settings")) {
                        openSystemSettings()
                    }
                }
            }
        case .liveActivity:
            primaryButton(L("前往系统设置管理实时活动", "Open Live Activity Settings")) {
                openSystemSettings()
            }
        case .camera:
            if cameraStatus == .notDetermined {
                primaryButton(L("申请相机权限", "Request Camera Access")) {
                    Task {
                        _ = await AVCaptureDevice.requestAccess(for: .video)
                        await refresh()
                    }
                }
            } else {
                primaryButton(L("前往系统设置管理相机权限", "Open Camera Settings")) {
                    openSystemSettings()
                }
            }
        case .bluetooth:
            if bluetoothStatus == .notDetermined {
                primaryButton(L("申请蓝牙权限", "Request Bluetooth Access")) {
                    bluetoothProbe.request()
                }
            } else {
                primaryButton(L("前往系统设置管理蓝牙权限", "Open Bluetooth Settings")) {
                    openSystemSettings()
                }
            }
        case .network, .photosAndFiles:
            Button("前往 iOS 系统设置", systemImage: "gear") {
                openSystemSettings()
            }
            .buttonStyle(.glass)
            .frame(maxWidth: .infinity)
        }
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
        }
        .buttonStyle(.glassProminent)
        .tint(Palette.buttonFill)
    }

    private var currentStatusLabel: String {
        switch item {
        case .notifications:
            switch notificationStatus {
            case .notDetermined: return L("待申请", "Not Requested")
            case .denied: return L("已关闭", "Off")
            case .authorized: return notificationSoundEnabled ? L("已允许", "Allowed") : L("已允许（声音关闭）", "Allowed (Sound Off)")
            case .provisional: return L("静默送达", "Provisional")
            case .ephemeral: return L("临时允许", "Ephemeral")
            @unknown default: return L("未知", "Unknown")
            }
        case .location:
            switch location.status {
            case .notDetermined: return L("待申请", "Not Requested")
            case .denied: return L("已关闭", "Off")
            case .restricted: return L("受系统限制", "Restricted")
            case .authorizedAlways: return L("始终允许", "Always")
            case .authorizedWhenInUse: return L("仅使用期间（需始终）", "While Using (Always Required)")
            @unknown default: return L("未知", "Unknown")
            }
        case .calendar:
            switch calendarStatus {
            case .fullAccess: return L("完全访问", "Full Access")
            case .writeOnly: return L("仅允许添加（需完全访问）", "Add Only (Full Access Required)")
            case .notDetermined: return L("待申请", "Not Requested")
            case .denied: return L("已关闭", "Off")
            case .restricted: return L("受系统限制", "Restricted")
            @unknown default: return L("未知", "Unknown")
            }
        case .liveActivity:
            return activityEnabled ? L("已允许", "Allowed") : L("已关闭", "Off")
        case .camera:
            switch cameraStatus {
            case .authorized: return L("已允许", "Allowed")
            case .notDetermined: return L("待申请", "Not Requested")
            case .denied: return L("已关闭", "Off")
            case .restricted: return L("受系统限制", "Restricted")
            @unknown default: return L("未知", "Unknown")
            }
        case .network:
            return networkLabel
        case .bluetooth:
            switch bluetoothStatus {
            case .allowedAlways: return L("已允许", "Allowed")
            case .notDetermined: return L("待申请", "Not Requested")
            case .denied: return L("已关闭", "Off")
            case .restricted: return L("受系统限制", "Restricted")
            @unknown default: return L("未知", "Unknown")
            }
        case .photosAndFiles:
            return L("仅访问你选取的项目", "Selected Items Only")
        }
    }

    private var currentStatusColor: Color {
        switch item {
        case .notifications:
            return [.authorized, .provisional, .ephemeral].contains(notificationStatus) ? Palette.success : Palette.amber
        case .location:
            return location.status == .authorizedAlways ? Palette.success : Palette.amber
        case .calendar:
            return calendarStatus == .fullAccess ? Palette.success : Palette.amber
        case .liveActivity:
            return activityEnabled ? Palette.success : Palette.amber
        case .camera:
            return cameraStatus == .authorized ? Palette.success : Palette.amber
        case .network:
            return isNetworkOffline ? Palette.amber : Palette.success
        case .bluetooth:
            return bluetoothStatus == .allowedAlways ? Palette.success : Palette.amber
        case .photosAndFiles:
            return Palette.success
        }
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    @MainActor
    private func refresh() async {
        activityEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
        calendarStatus = TripCalendarWriter.status
        bluetoothStatus = CBManager.authorization
        cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationStatus = settings.authorizationStatus
        notificationSoundEnabled = settings.soundSetting == .enabled
    }

    @MainActor
    private func requestNotifications() async {
        let center = UNUserNotificationCenter.current()
        let current = await center.notificationSettings()
        if current.authorizationStatus == .notDetermined {
            do {
                _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
                permissionError = nil
            } catch {
                permissionError = L("通知授权未完成，请重试。", "Notification authorization did not complete. Please try again.")
            }
            store.syncNotifications()
            await refresh()
        }
    }
}

private enum VouserLegalDocument {
    struct LegalSection: Identifiable {
        let id: String
        let title: String
        let icon: String
        let clauses: [String]
    }

    static var title: String {
        L("Vouser 隐私与政策 & 使用条款与声明", "Vouser Privacy Policy & Terms of Use")
    }
    static var versionMeta: String {
        L("适用版本：Vouser iOS 1.0.0 · 更新日期：2026 年 12 月",
          "Applies to: Vouser iOS 1.0.0 · Updated: December 2026")
    }
    static var intro: String {
        L("感谢使用 Vouser（旅途规划、日程管理与票券证件整理工具）。我们重视您的个人隐私与数据自主控制权。在开启使用前，请仔细阅读以下隐私政策、使用条款与重要声明。",
          "Thank you for using Vouser, your travel itinerary planner and wallet organizer. We respect your privacy and data control. Please review the following Privacy Policy, Terms of Use, and important notices before continuing.")
    }

    static var sections: [LegalSection] {
        [
            LegalSection(
                id: "privacy",
                title: L("一、隐私政策", "1. Privacy Policy"),
                icon: "hand.raised.fill",
                clauses: [
                    L("1. 本地优先存储：您的旅行计划、每日行程、行前/途中清单、个人随记、费用账目及票券证件夹文件（含图片与 PDF）均优先加密或沙盒存储于您的本机设备（Application Support / SwiftData 容器），Vouser 不会私自向任何自建服务器上传您的个人行程或证件原件。",
                      "1. Local-First Storage: Your trips, daily stops, checklists, notes, travel ledgers, and wallet cards (images & PDFs) are stored locally in your device sandbox (Application Support / SwiftData). Vouser never uploads your trips or documents to private servers."),
                    L("2. 系统权限用途说明：\n• 位置权限（始终允许）：用于在地图选点与周边探索时定位当前坐标、计算与目的地距离及在行程进行期间提供持续定位与路线辅助。\n• 日历权限（完全访问）：用于将已排期的旅行节点同步写入您的 iOS 系统日历，并通过专属日程标识查找更新已有日程以避免重复创建。\n• 通知与实时活动（灵动岛）：用于在行程出发前及指定时间按目的地当地时区发送本地提醒，并在锁屏与灵动岛展示行程倒计时。\n• 蓝牙权限：用于支持旅途周边设备连接与近场定位辅助功能。\n• 相机权限：仅在您主动点击现场拍摄时调用原生相机，用于随记、票券证件夹、行程票券、封面与头像拍摄。\n• 相册与文件访问：仅在您主动选取图片或 PDF 导入封面、票券、证件夹或随记时读取所选单个项目，不扫描其余相册与文件。",
                      "2. System Permissions:\n• Location (Always): Shows your location on the map, measures distances, and supports continuous route exploration.\n• Calendar (Full Access): Syncs scheduled stops to iOS Calendar and updates matching events without duplicates.\n• Notifications & Live Activities: Sends local reminders in destination wall-clock time and displays Lock Screen / Dynamic Island countdowns.\n• Bluetooth: Supports nearby travel accessory connectivity and proximity features.\n• Camera: Activated only when you choose to take a photo in Notes, Wallet, Tickets, Covers, or Avatar; photos stay local.\n• Photos & Files: Reads only individual items you explicitly choose via PhotosPicker / DocumentPicker."),
                    L("3. 第三方地图与数据服务：根据您选用的地图数据源，搜索关键词、地图视口范围或起终点坐标可能经由 Apple Maps（MapKit）、高德开放平台（Amap，需您明确开启授权）、TomTom 或 OpenStreetMap / Photon / OSRM 服务完成解析；汇率查询会通过公开汇率接口刷新参考汇率。若您在开发者或高级设置中填入个人 API 密钥，密钥仅安全保存在本机 Keychain 钥匙串中。",
                      "3. Third-Party Map & Quote Services: Depending on your selected map provider, search terms, regions, or coordinates may be queried via Apple Maps (MapKit), Amap (with explicit consent), TomTom, or OpenStreetMap / Photon / OSRM; exchange quotes refresh via public endpoints. Any personal API keys stay in iOS Keychain."),
                    L("4. 诊断日志与隐私清理：应用内置的诊断日志仅记录模块名、操作状态与脱敏错误码，绝不记录行程地点、订单号、备忘文本或密钥。您可随时前往 iOS「系统设置」或 Vouser「设置 → 隐私与权限」撤回权限或关闭高德底图授权，亦可通过移除行程、卡片或卸载应用清除本机保存的数据。",
                      "4. Diagnostic Logs & Deletion: Built-in logs record only module names, status codes, and sanitized errors—never addresses, booking codes, notes, or keys. Revoke permissions anytime in iOS Settings or Vouser Settings -> Privacy & Permissions.")
                ]
            ),
            LegalSection(
                id: "terms",
                title: L("二、使用条款", "2. Terms of Use"),
                icon: "doc.plaintext.fill",
                clauses: [
                    L("1. 授权许可：Vouser 面向个人非商业旅行规划用途提供服务，请勿对应用进行逆向工程、恶意篡改或用于任何违法违规及侵害他人合法权益的用途。",
                      "1. License: Vouser is licensed for personal, non-commercial travel planning. Do not reverse-engineer, tamper with, or misuse the app."),
                    L("2. 内容与备份责任：您录入的旅行数据及上传至票券与证件夹的护照、签证、登机牌或门票资料由您自行保管与校验，建议重要旅行原件同时保留官方渠道备份。",
                      "2. Content & Backups: You are responsible for verifying itineraries and backing up critical passports, visas, boarding passes, and tickets via official channels."),
                    L("3. 服务可用性边界：第三方地图底图、地点营业时间、实时路况及在线参考汇率依赖外部接口与网络连接状态；无网络时 Vouser 核心本地日程与已保存凭证可继续离线浏览。",
                      "3. Service Availability: Third-party maps, opening hours, traffic, and exchange quotes depend on external services and connectivity; local itineraries and saved passes remain available offline.")
                ]
            ),
            LegalSection(
                id: "disclaimer",
                title: L("三、免责与重要声明", "3. Disclaimers"),
                icon: "exclamationmark.shield.fill",
                clauses: [
                    L("1. 信息仅供参考：地图选点介绍、POI 营业时间、步行/公交/驾车预估耗时、实时路况、参考汇率与跨时区换算结果均仅供出行参考；重要航班登机、火车发车、通关签证要求与场馆入场时间，请务必以航空公司、铁路部门及官方场馆实时公告为准。",
                      "1. Reference Only: Map details, hours, travel time estimates, exchange rates, and time conversions are for planning reference only. Always verify flight, rail, visa, and venue rules with official sources."),
                    L("2. 提醒与系统限制：本地通知提醒与灵动岛实时活动可能受 iOS 低电量模式、专注模式、系统推送队列上限及后台限制影响，关键节点建议搭配系统闹钟多重确认。",
                      "2. System Limits: Local notifications and Live Activities may be affected by iOS Low Power Mode, Focus modes, and system background limits. Set a backup alarm for critical departures."),
                    L("3. 条款更新与生效：若随版本演进更新本政策与声明，我们将在「设置 → 隐私与权限」同步展示最新文档。您点击同意并继续使用即视为您已充分理解并接受上述全部内容。",
                      "3. Updates: Revisions will appear in Settings -> Privacy & Permissions. Accepting and continuing constitutes your agreement to these terms.")
                ]
            )
        ]
    }
}

private struct VouserLegalDocumentPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    var showsDismiss = false

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        let _ = LanguageManager.shared.current
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(VouserLegalDocument.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Palette.ink)
                    Text(VouserLegalDocument.versionMeta)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Palette.accent)
                    Text(VouserLegalDocument.intro)
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .travelPanel(radius: 22)

                ForEach(VouserLegalDocument.sections) { section in
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            Image(systemName: section.icon)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.accent)
                                .frame(width: 32, height: 32)
                                .background(Palette.accent.opacity(isDark ? 0.22 : 0.13), in: .rect(cornerRadius: 9))
                            Text(section.title)
                                .font(.headline.weight(.bold))
                                .foregroundStyle(Palette.ink)
                        }

                        Divider().overlay(Palette.edge)

                        ForEach(Array(section.clauses.enumerated()), id: \.offset) { _, clause in
                            Text(clause)
                                .font(.footnote)
                                .foregroundStyle(Palette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .lineSpacing(3)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .travelPanel(radius: 20)
                }
            }
            .padding(20)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .settingsPage("隐私政策与使用条款")
        .toolbar {
            if showsDismiss {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

private struct PrivacySettingsPage: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        let _ = LanguageManager.shared.current
        Form {
            Section("地图") {
                ForEach(MapPrivacyProvider.allCases) { provider in
                    NavigationLink {
                        MapProviderPrivacyDetailPage(provider: provider)
                    } label: {
                        Label(provider.title, systemImage: provider.icon)
                    }
                }
            }

            Section("系统授权与连接访问") {
                NavigationLink {
                    SystemPermissionsAndConnectionsPage()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Palette.success)
                            .frame(width: 30, height: 30)
                            .background(Palette.success.opacity(isDark ? 0.22 : 0.13), in: .rect(cornerRadius: 8))
                        Text("系统授权与连接访问")
                            .font(.body.weight(.medium))
                            .foregroundStyle(Palette.ink)
                    }
                    .padding(.vertical, 2)
                }
            }

            Section("Vouser 隐私与政策 & 使用条款与声明") {
                NavigationLink {
                    VouserLegalDocumentPage()
                } label: {
                    Label("查看隐私政策与使用条款文档", systemImage: "doc.text.fill")
                }
            }

            Section {
                Toggle("分析与改进（暂未开放）", isOn: .constant(false))
                    .disabled(true)
            }

            Button("打开 Vouser 系统设置", systemImage: "gear") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        }
        .settingsPage("隐私与权限")
    }
}

private struct GuideChapter: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let color: Color
    let points: [String]
}

private struct GuideFAQ: Identifiable {
    let id: String
    let question: String
    let answer: String
}

private struct GuideAndDocsSettingsPage: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var showingOnboardingReplay = false
    @State private var expandedChapters: Set<String> = ["trips"]

    private var isDark: Bool { colorScheme == .dark }

    private var chapters: [GuideChapter] {
        [
            GuideChapter(
                id: "trips",
                title: L("旅行管理与快速切换", "Trip Management & Quick Switch"),
                subtitle: L("创建行程、置顶排序、归档与重游", "Create trips, pin & reorder, archive & revisit"),
                icon: "suitcase.rolling",
                color: Palette.accent,
                points: [
                    L("点击右上角「+」通过分步向导新建旅行，系统会自动校验始发地、目的地及跨时区信息。",
                      "Tap '+' in the top right to create a trip with automatic city & time zone setup."),
                    L("在「旅行」列表支持置顶、长按拖拽排序，左滑可标记「已回程」并收纳进「历史旅程」。",
                      "Pin or drag to reorder trips in Trips, or swipe left to mark as Returned into Past Trips."),
                    L("长按底部 Tab 栏的「行程」图标，可随时弹出快捷菜单切换不同旅行。",
                      "Long-press the Itinerary tab icon anytime to switch between active trips.")
                ]
            ),
            GuideChapter(
                id: "timeline",
                title: L("每日行程与时间轴", "Daily Itinerary & Timeline"),
                subtitle: L("下一站卡片、拖拽排期与日历同步", "Next-stop cards, drag scheduling & Calendar sync"),
                icon: "point.topleft.down.to.point.bottomright.curvepath",
                color: Palette.aqua,
                points: [
                    L("顶部「下一站」卡片支持左右滑动浏览当天所有已排期站点，并可切换步行、公共交通或驾车估算。",
                      "Swipe left/right on the Next Stop card to browse today's stops and switch walk, transit, or driving estimates."),
                    L("「待安排」中的整张卡片可直接拖入时间轴空档期；已排期事件支持上下拖动，系统会按原时间槽顺位保序对调。",
                      "Drag unscheduled cards directly onto open timeline slots, or drag scheduled cards up and down to swap times."),
                    L("在行程详情页可将已确定时间的安排一键「写入系统日历」，并支持多条订单号、备注与票券全屏预览。",
                      "Sync scheduled stops into iOS Calendar with one tap from Stop Detail, along with multiple booking codes and ticket previews.")
                ]
            ),
            GuideChapter(
                id: "map",
                title: L("地图选点与多数据源", "Map Picking & Multi-Source Maps"),
                subtitle: L("Apple 地图式选点、区域探索与导航", "Apple Maps-style place picker, country explore & directions"),
                icon: "map.fill",
                color: Palette.success,
                points: [
                    L("添加或编辑行程地点时，可在全屏地图中搜索 POI、点按地图地标查看营业与介绍详单并确认选点。",
                      "When adding a stop, search or tap POIs on the full-screen map to inspect hours and details before confirming."),
                    L("快捷探索会自动匹配所选国家或地区范围的当地语言与英文关键词；全球模式下会先引导选定目标国家。",
                      "Quick Explore searches within your selected country/region in both local and English terms."),
                    L("可在「偏好设置 → 地图数据来源」按中国大陆与海外分别配置 Apple 地图、高德或 TomTom 数据源。",
                      "Configure Apple Maps, Amap, or TomTom per region in Preferences -> Map Data Sources.")
                ]
            ),
            GuideChapter(
                id: "alerts",
                title: L("跨时区提醒与实时活动", "Time-Zone Alerts & Live Activities"),
                subtitle: L("多提醒、专属铃声与灵动岛倒计时", "Multi-reminders, custom tones & Dynamic Island"),
                icon: "bell.badge.fill",
                color: Palette.amber,
                points: [
                    L("行程默认按目的地当地墙上时间记录与触发提醒，跨时区出行无需手动换算时差。",
                      "Stops use destination wall-clock time automatically so alerts fire at the right local moment."),
                    L("支持在事件开始前或固定时间添加多条提醒，并可在「通知与提醒」中试听与切换提示音。",
                      "Add multiple before-start or fixed-time alerts and preview notification sounds in Notifications & Reminders."),
                    L("临近出发时，灵动岛与锁屏实时活动会自动展示班次/预约号、跨时区标注、进度条与主题配色。",
                      "Live Activities show countdowns, booking refs, time-zone badges, and progress bars on Lock Screen & Dynamic Island.")
                ]
            ),
            GuideChapter(
                id: "wallet",
                title: L("清单与票券证件卡包", "Checklists, Card Wallet & Travel Ledger"),
                subtitle: L("双维度分类、叠放卡包与多币种账本", "Dual-mode wallet cards & multi-book travel ledger"),
                icon: "wallet.pass.fill",
                color: Palette.violet,
                points: [
                    L("「清单」页区分行前准备与途中清单，支持内置模板一键导入。",
                      "Organize Pre-Trip and During-Trip checklists with built-in templates."),
                    L("在「我的 → 票券与证件夹」中支持「按内容」与「按旅行」双维度管理卡片，支持新建/编辑/排序/删除自定义分类。",
                      "Manage passes by Category or by Trip in Ticket & ID Wallet with custom categories, pinning, and barcode zoom."),
                    L("卡包支持叠放与展开视图、拖拽调序与高亮扫码；同时提供实时汇率计算、图文随记与支持 AA 分账和母币种换算的多账本旅行记账。",
                      "Also includes live Exchange Calculator, rich Travel Notes, and a Multi-Book Travel Ledger with AA splits & Home Currency toggle.")
                ]
            ),
            GuideChapter(
                id: "privacy",
                title: L("外观主题与隐私权限", "Themes, Language & Permissions"),
                subtitle: L("6 套主题色、实时双语与离线保护", "6 dynamic themes, live localization & local-first privacy"),
                icon: "hand.raised.fill",
                color: Palette.accent,
                points: [
                    L("在「外观与个性化」可自由切换 6 套动态主题色、深浅色外观及多款 App 图标；在「偏好设置」可随时切换中英文、格式与母币种。",
                      "Customize 6 themes, dark mode, and App Icons in Appearance; switch language, formats, and Home Currency in Preferences."),
                    L("行程、清单、随记、账本与票券证件均优先存储在设备本地，无网络时仍可查看已保存的日程与凭证。",
                      "All core travel data, wallet cards, notes, and ledgers are stored locally for reliable offline access."),
                    L("日历完全访问、地图定位始终允许、高德底图授权、通知提醒、实时活动与蓝牙权限均可随时在「设置 → 隐私与权限」统一管理。",
                      "Manage Calendar, Always Location, Amap consent, Notifications, Live Activities, and Bluetooth anytime in Settings -> Privacy & Permissions.")
                ]
            )
        ]
    }

    private var faqs: [GuideFAQ] {
        [
            GuideFAQ(
                id: "timezone",
                question: L("跨时区航班或跨国行程的时间是如何计算的？", "How are cross-timezone flights and stops calculated?"),
                answer: L("出发与到达可分别绑定不同城市时区，页面显示当地墙上时间；提醒与实时活动倒计时会自动按对应时区换算到准确时刻。",
                          "Departure and arrival can use distinct city time zones shown in local wall-clock time; alerts and Live Activities convert accurately.")
            ),
            GuideFAQ(
                id: "mapsource",
                question: L("中国大陆与海外地图数据源如何切换？", "How do I switch Mainland China and international map sources?"),
                answer: L("前往「设置 → 偏好设置 → 地图数据来源」，可分别为中国大陆和海外地区启用 Apple 地图、高德或 TomTom，并实时测试连接状态。",
                          "Go to Settings -> Preferences -> Map Data Sources to configure Apple Maps, Amap, or TomTom per region and test connectivity.")
            ),
            GuideFAQ(
                id: "permissions",
                question: L("如何管理或修改已授权的系统权限？", "How do I manage or revoke granted permissions?"),
                answer: L("请打开「设置 → 隐私与权限」，可查看或调整通知、系统日历（完全访问）、地图定位（始终允许）、实时活动、蓝牙、高德底图授权与网络访问说明，也可一键前往 iOS 系统设置更改。",
                          "Open Settings -> Privacy & Permissions to inspect or adjust Notifications, Calendar, Always Location, Live Activities, Bluetooth, and Amap consent.")
            )
        ]
    }

    var body: some View {
        let _ = LanguageManager.shared.current
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heroCard

                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader("功能使用教程")
                    ForEach(chapters) { chapter in
                        chapterCard(chapter)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader("常见问题与帮助文档")
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(faqs.enumerated()), id: \.element.id) { index, item in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.question)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Palette.ink)
                                Text(item.answer)
                                    .font(.footnote)
                                    .foregroundStyle(Palette.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if index + 1 < faqs.count {
                                Divider().overlay(Palette.edge)
                            }
                        }

                        Divider().overlay(Palette.edge)

                        NavigationLink {
                            PrivacySettingsPage()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "hand.raised.fill")
                                    .foregroundStyle(Palette.success)
                                Text("前往「隐私与权限」管理授权")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Palette.ink)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Palette.muted)
                            }
                            .padding(.vertical, 4)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)

                        Divider().overlay(Palette.edge)

                        NavigationLink {
                            VouserLegalDocumentPage()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "doc.text.fill")
                                    .foregroundStyle(Palette.accent)
                                Text("查看《Vouser 隐私与政策 & 使用条款与声明》")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Palette.ink)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Palette.muted)
                            }
                            .padding(.vertical, 4)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(16)
                    .travelPanel(radius: 20)
                }
            }
            .padding(20)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .settingsPage("使用教程与相关文档")
        .fullScreenCover(isPresented: $showingOnboardingReplay) {
            VouserOnboardingView(isReplay: true) {
                showingOnboardingReplay = false
            }
        }
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                BrandMark()
                VStack(alignment: .leading, spacing: 3) {
                    Text("Vouser 使用指南")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Palette.ink)
                    Text("从旅行规划、地图选点、跨时区提醒到票券卡包的完整说明")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
            }

            Button {
                showingOnboardingReplay = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.subheadline.weight(.bold))
                    Text("重新体验初次引导")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .buttonStyle(.glassProminent)
            .tint(Palette.buttonFill)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .travelPanel(radius: 23)
    }

    private func chapterCard(_ chapter: GuideChapter) -> some View {
        let expanded = Binding(
            get: { expandedChapters.contains(chapter.id) },
            set: { isOpen in
                if isOpen { expandedChapters.insert(chapter.id) }
                else { expandedChapters.remove(chapter.id) }
            }
        )

        return DisclosureGroup(isExpanded: expanded) {
            VStack(alignment: .leading, spacing: 9) {
                Divider().overlay(Palette.edge).padding(.top, 6)
                ForEach(Array(chapter.points.enumerated()), id: \.offset) { _, point in
                    HStack(alignment: .top, spacing: 9) {
                        Circle()
                            .fill(chapter.color)
                            .frame(width: 6, height: 6)
                            .padding(.top, 6)
                        Text(point)
                            .font(.footnote)
                            .foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.top, 4)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: chapter.icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(chapter.color)
                    .frame(width: 36, height: 36)
                    .background(chapter.color.opacity(isDark ? 0.22 : 0.13), in: .rect(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 2) {
                    Text(chapter.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Palette.ink)
                    Text(chapter.subtitle)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 4)
            }
        }
        .tint(chapter.color)
        .padding(15)
        .travelPanel(radius: 20)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(LocalizedStringKey(text))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.muted)
            .padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

@MainActor
private final class OnboardingPermissionsCoordinator: ObservableObject {
    private let location = MapLocationAccess()
    private let bluetoothProbe = BluetoothPermissionProbe()
    private var cancellables: Set<AnyCancellable> = []

    @Published private(set) var locationStatus: CLAuthorizationStatus
    @Published private(set) var alwaysUpgradeRequested = false
    @Published private(set) var calendarStatus: EKAuthorizationStatus = TripCalendarWriter.status
    @Published private(set) var notificationStatus: UNAuthorizationStatus = .notDetermined
    @Published private(set) var liveActivitiesEnabled: Bool
    @Published private(set) var bluetoothStatus: CBManagerAuthorization = CBManager.authorization
    @Published private(set) var requesting = false

    init() {
        locationStatus = location.status
        alwaysUpgradeRequested = location.alwaysUpgradeRequested
        liveActivitiesEnabled = ActivityAuthorizationInfo().areActivitiesEnabled

        location.$status
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newStatus in
                self?.locationStatus = newStatus
            }
            .store(in: &cancellables)

        location.$alwaysUpgradeRequested
            .receive(on: DispatchQueue.main)
            .sink { [weak self] requested in
                self?.alwaysUpgradeRequested = requested
            }
            .store(in: &cancellables)

        bluetoothProbe.onAuthorizationChange = { [weak self] auth in
            self?.bluetoothStatus = auth
        }
    }

    var locationAlwaysGranted: Bool {
        locationStatus == .authorizedAlways
    }

    var calendarFullAccessGranted: Bool {
        calendarStatus == .fullAccess
    }

    var notificationsGranted: Bool {
        [.authorized, .provisional, .ephemeral].contains(notificationStatus)
    }

    var bluetoothGranted: Bool {
        bluetoothStatus == .allowedAlways
    }

    var canTriggerLocationDialog: Bool {
        locationStatus == .notDetermined
            || (locationStatus == .authorizedWhenInUse && !alwaysUpgradeRequested)
    }

    func gate(termsAccepted: Bool, amapConsent: Bool) -> OnboardingPermissionGate {
        OnboardingPermissionGate(
            termsAccepted: termsAccepted,
            amapConsentGranted: amapConsent,
            calendarFullAccessGranted: calendarFullAccessGranted,
            locationAlwaysGranted: locationAlwaysGranted,
            notificationsGranted: notificationsGranted,
            liveActivitiesEnabled: liveActivitiesEnabled,
            bluetoothGranted: bluetoothGranted
        )
    }

    var gate: OnboardingPermissionGate {
        gate(
            termsAccepted: UserDefaults.standard.bool(forKey: "hasAcceptedVouserTerms"),
            amapConsent: MapProviderSettings.shared.amapConsent
        )
    }

    func refresh() async {
        locationStatus = location.status
        alwaysUpgradeRequested = location.alwaysUpgradeRequested
        calendarStatus = TripCalendarWriter.status
        liveActivitiesEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
        bluetoothStatus = CBManager.authorization
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationStatus = settings.authorizationStatus
    }

    @discardableResult
    func requestLocationAlways() -> Bool {
        guard canTriggerLocationDialog else { return false }
        location.authorizeAlways()
        return true
    }

    func enableAmapConsent() {
        MapProviderSettings.shared.setAmapConsent(true)
    }

    func requestCalendar() async {
        guard !requesting else { return }
        requesting = true
        defer { requesting = false }
        _ = await TripCalendarWriter.requestFullAccess()
        await refresh()
    }

    func requestNotifications(store: TripStore) async {
        guard !requesting else { return }
        requesting = true
        defer { requesting = false }
        let center = UNUserNotificationCenter.current()
        let current = await center.notificationSettings()
        if current.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            store.syncNotifications()
        }
        await refresh()
    }

    func requestBluetooth() {
        bluetoothProbe.request()
    }

    func requestAllPending(store: TripStore) async {
        if !MapProviderSettings.shared.amapConsent {
            MapProviderSettings.shared.setAmapConsent(true)
        }
        if calendarStatus == .notDetermined {
            await requestCalendar()
        }
        if notificationStatus == .notDetermined {
            await requestNotifications(store: store)
        }
        if canTriggerLocationDialog {
            location.authorizeAlways()
        }
        if bluetoothStatus == .notDetermined {
            bluetoothProbe.request()
        }
        await refresh()
    }
}

struct VouserOnboardingView: View {
    var isReplay: Bool = false
    var onFinish: () -> Void

    @Environment(TripStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var permissions = OnboardingPermissionsCoordinator()
    @State private var mapSettings = MapProviderSettings.shared
    @AppStorage("hasAcceptedVouserTerms") private var hasAcceptedVouserTerms = false

    @State private var step: OnboardingStep = .welcome
    @State private var direction: CGFloat = 1
    @State private var showSkipSheet = false
    @State private var showLegalSheet = false
    @State private var skippedViaFastTrack = false
    @State private var heroEntered = false
    @State private var hapticTick = 0
    @State private var successTick = 0

    private var isDark: Bool { colorScheme == .dark }
    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.42) }
    private var currentGate: OnboardingPermissionGate {
        permissions.gate(termsAccepted: hasAcceptedVouserTerms, amapConsent: mapSettings.amapConsent)
    }
    private var canProceedCurrentStep: Bool {
        isReplay || currentGate.canAdvance(from: step)
    }

    var body: some View {
        let _ = ThemeManager.shared.current
        let _ = LanguageManager.shared.current
        let gate = currentGate

        ZStack {
            TravelBackground()

            RadialGradient(
                colors: [stepAccent.opacity(isDark ? 0.24 : 0.16), .clear],
                center: UnitPoint(x: 0.5, y: 0.24),
                startRadius: 12,
                endRadius: 340
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .animation(motion, value: step)

            VStack(spacing: 0) {
                topBar

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 20) {
                            Color.clear
                                .frame(height: 0)
                                .id("onboardingTop")

                            stepContent(gate: gate)
                                .id(step)
                                .transition(.travelStep(direction: direction, reduceMotion: reduceMotion))

                            bottomActionBar(gate: gate)
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                        .padding(.bottom, 34)
                        .frame(maxWidth: 640)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: step) { _, _ in
                        withAnimation(.snappy(duration: 0.25)) {
                            proxy.scrollTo("onboardingTop", anchor: .top)
                        }
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: hapticTick)
        .sensoryFeedback(.success, trigger: successTick)
        .task {
            await permissions.refresh()
            triggerHeroEntrance()
        }
        .task(id: scenePhase) {
            if scenePhase == .active {
                await permissions.refresh()
            }
        }
        .onChange(of: step) { _, _ in
            triggerHeroEntrance()
        }
        .sheet(isPresented: $showSkipSheet) {
            OnboardingSkipPermissionSheet(
                permissions: permissions,
                onConfirmSkip: {
                    showSkipSheet = false
                    skippedViaFastTrack = true
                    successTick += 1
                    move(to: .ready, dir: 1)
                }
            )
        }
        .sheet(isPresented: $showLegalSheet) {
            NavigationStack {
                VouserLegalDocumentPage(showsDismiss: true)
            }
        }
    }

    private var stepAccent: Color {
        switch step {
        case .welcome: Palette.accent
        case .itinerary: Palette.aqua
        case .mapLocation: Palette.success
        case .notifications: Palette.amber
        case .liveActivity: Palette.violet
        case .walletAndTools: Palette.accent
        case .ready: Palette.success
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            if isReplay {
                Button("关闭") { onFinish() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect(.regular.interactive(), in: .capsule)
            } else if step != .welcome && step != .ready {
                Button {
                    goBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Palette.ink)
                        .frame(width: 38, height: 38)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("上一步")
            } else {
                Spacer().frame(width: 38, height: 1)
            }

            Spacer(minLength: 4)

            if step != .ready {
                HStack(spacing: 5) {
                    ForEach(OnboardingStep.guidedSteps) { item in
                        let current = item == step
                        let passed = item.rawValue < step.rawValue
                        Capsule()
                            .fill(current ? stepAccent : (passed ? stepAccent.opacity(0.45) : Palette.edge))
                            .frame(width: current ? 24 : 7, height: 7)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .glassEffect(.regular, in: .capsule)
                .animation(motion, value: step)
            }

            Spacer(minLength: 4)

            if step != .ready {
                Button {
                    hapticTick += 1
                    if isReplay {
                        onFinish()
                    } else {
                        showSkipSheet = true
                    }
                } label: {
                    Text("跳过")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
            } else {
                Spacer().frame(width: 56, height: 1)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func stepContent(gate: OnboardingPermissionGate) -> some View {
        OnboardingHeroStage(step: step, accent: stepAccent, entered: heroEntered, reduceMotion: reduceMotion)

        VStack(spacing: 10) {
            Text(eyebrowTitle)
                .font(.caption.weight(.bold))
                .foregroundStyle(stepAccent)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(stepAccent.opacity(isDark ? 0.24 : 0.13), in: .capsule)

            Text(mainTitle)
                .font(.system(.title, design: .rounded, weight: .bold))
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)

            if !mainSubtitle.isEmpty {
                Text(mainSubtitle)
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 8)
        .opacity(heroEntered ? 1 : 0.01)
        .offset(y: heroEntered ? 0 : 12)
        .animation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.86).delay(0.06), value: heroEntered)

        if step == .ready {
            readyGuidanceCards
                .opacity(heroEntered ? 1 : 0.01)
                .offset(y: heroEntered ? 0 : 16)
                .animation(reduceMotion ? nil : .spring(response: 0.52, dampingFraction: 0.86).delay(0.12), value: heroEntered)
        } else {
            if step != .welcome {
                featureHighlightsCard
                    .opacity(heroEntered ? 1 : 0.01)
                    .offset(y: heroEntered ? 0 : 14)
                    .animation(reduceMotion ? nil : .spring(response: 0.50, dampingFraction: 0.86).delay(0.10), value: heroEntered)
            }

            if let gateCard = permissionCardIfNeeded(gate: gate) {
                gateCard
                    .opacity(heroEntered ? 1 : 0.01)
                    .offset(y: heroEntered ? 0 : 16)
                    .animation(reduceMotion ? nil : .spring(response: 0.52, dampingFraction: 0.86).delay(0.15), value: heroEntered)
            }
        }
    }

    private var eyebrowTitle: String {
        switch step {
        case .welcome: L("欢迎来到 Vouser", "Welcome to Vouser")
        case .itinerary: L("行程与清单", "Itinerary & Checklists")
        case .mapLocation: L("地图与定位授权", "Maps & Location")
        case .notifications: L("提醒与通知授权", "Smart Reminders")
        case .liveActivity: L("灵动岛与实时活动", "Live Activities")
        case .walletAndTools: L("卡包与随手工具", "Wallet & Travel Tools")
        case .ready: skippedViaFastTrack ? L("已完成授权", "Permissions Ready") : L("一切准备就绪", "All Set")
        }
    }

    private var mainTitle: String {
        switch step {
        case .welcome: L("把每趟远行，排成从容风景", "Every Journey, Calmly Planned")
        case .itinerary: L("下一站、时间轴与行前清单", "Next Stop, Timeline & Checklists")
        case .mapLocation: L("地图选点探索，开启定位授权", "Explore Places with Always Location")
        case .notifications: L("跨时区准点唤醒不错过出发", "Time-Zone Accurate Departure Alerts")
        case .liveActivity: L("灵动岛与锁屏实时掌握进度", "Live Countdowns on Dynamic Island")
        case .walletAndTools: L("票券卡包与旅途工具箱", "Card Wallet, Ledger & Travel Tools")
        case .ready: L("欢迎启程，祝你旅途愉快", "Bon Voyage — Ready to Go")
        }
    }

    private var mainSubtitle: String {
        switch step {
        case .welcome:
            ""
        case .itinerary:
            L("分步向导轻松建旅，左右切换「下一站」卡片、拖拽待安排到空档；开启「日历完全访问」可将日程写入系统日历。",
              "Build trips step by step, swipe Next Stop cards, and drag stops onto timeline slots. Enable Full Calendar Access to sync events.")
        case .mapLocation:
            L("全屏 Apple 地图样式搜索与探索周边景点，按国家范围精准检索；需要「始终允许」地图定位与高德底图授权以继续。",
              "Search places in a full-screen Apple Maps picker scoped by country. Always Location Access and Amap Consent are required to continue.")
        case .notifications:
            L("支持开始前与固定时间多条提醒，自动按当地时区墙上时间换算。请先允许发送通知提醒。",
              "Schedule before-start and fixed alerts in destination local time. Please allow notifications to continue.")
        case .liveActivity:
            L("临近航班、车次或活动时自动在灵动岛与锁屏展开倒计时与预约号。请确认系统实时活动已开启。",
              "Surface upcoming flights, trains, and stops automatically on Dynamic Island and Lock Screen. Please enable Live Activities.")
        case .walletAndTools:
            L("按内容或按旅行整理签证、机票与门票卡包，支持高亮扫码与旅途工具；请开启蓝牙以支持周边设备连接与近场定位辅助。",
              "Organize IDs, boarding passes, and tickets in your wallet alongside notes, exchange rates, and travel ledger. Enable Bluetooth to continue.")
        case .ready:
            skippedViaFastTrack
                ? L("已为你确认全部必要权限。你可以立即开始规划第一段旅程，后续随时可回看完整使用说明。",
                    "All required permissions are confirmed. Start planning your first trip now, and revisit the full guide anytime.")
                : L("你已了解 Vouser 的核心功能并完成所需授权，现在就开始创建属于你的旅程吧。",
                    "You are all set with Vouser's core features and permissions. Let's create your first trip!")
        }
    }

    private var featureHighlightsCard: some View {
        let items: [(icon: String, color: Color, title: String, detail: String)] = switch step {
        case .welcome: []
        case .itinerary: [
            ("arrow.left.arrow.right.circle.fill", Palette.aqua, L("下一站滑动与交通切换", "Next Stop & Transit Modes"), L("左右滑遍今日各站，一键切换步行、公交或驾车真实耗时预估", "Swipe through today's stops and toggle walk, transit, or drive ETA")),
            ("hand.draw.fill", Palette.accent, L("整卡拖拽智能排期", "Drag-and-Drop Timeline"), L("待安排卡片拖入空档自动落位，已排期站点上下拖拽保序对调", "Drop unscheduled cards onto open slots or drag timed stops to swap")),
            ("calendar.badge.plus", Palette.success, L("写入系统日历与双清单", "Calendar Sync & Checklists"), L("行程详情可一键同步至 iOS 系统日历；清单自动区分行前与途中", "Sync stops to iOS Calendar and organize Pre-Trip vs During-Trip checklists"))
        ]
        case .mapLocation: [
            ("magnifyingglass.circle.fill", Palette.success, L("国家范围精准探索", "Country-Scoped Explore"), L("按选定国家当地语言与英文搜索景点、餐厅与车站，查看详单后选点", "Search attractions, dining, and stations in local & English terms by region")),
            ("map.fill", Palette.aqua, L("大陆高德 + 海外双引擎", "Multi-Engine Mapping"), L("支持 Apple 地图、高德与 TomTom 数据源，一键调起地图实时导航", "Supports Apple Maps, Amap, and TomTom with one-tap turn-by-turn launch"))
        ]
        case .notifications: [
            ("bell.badge.fill", Palette.amber, L("提前提醒与定制铃声", "Lead-Time Alerts & Tones"), L("支持出发前多节点与固定时刻提醒，内置轻铃与启程专属提示音", "Multiple reminders per stop with custom notification tones")),
            ("clock.badge.checkmark.fill", Palette.accent, L("当地墙上时间自动校准", "Local Wall-Clock Calibration"), L("抵达不同时区后无需换算时差，系统准时把行程推送到你手边", "No manual time-zone math when crossing borders"))
        ]
        case .liveActivity: [
            ("timer.circle.fill", Palette.violet, L("灵动岛实时倒计时", "Dynamic Island Countdown"), L("出发前自动点亮，实时展示登机口、班次、预约号与到达时间", "Shows gates, train numbers, booking codes, and arrival times automatically")),
            ("lock.iphone", Palette.accent, L("锁屏卡片状态一目了然", "Glanceable Lock Screen"), L("搭配跨时区标签与实时进度条，不解锁手机也能确认下一站安排", "Check your next stop and progress bar without unlocking your phone"))
        ]
        case .walletAndTools: [
            ("wallet.pass.fill", Palette.accent, L("叠放卡包与自定义分类", "Card Wallet & Categories"), L("支持按内容/按旅行浏览、新建编辑分类、拖拽排序及高亮扫码", "Browse stacked passes by category or trip, reorder, and brighten for scanning")),
            ("dot.radiowaves.left.and.right", Palette.aqua, L("蓝牙近场与旅途随手工具", "Bluetooth, Ledger & Tools"), L("支持周边设备蓝牙辅助、15 种币种汇率、图文随记与多账本 AA 记账", "Accessory Bluetooth, live currency converter, rich notes, and AA travel ledger"))
        ]
        case .ready: []
        }

        return VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, row in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: row.icon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(row.color)
                        .frame(width: 34, height: 34)
                        .background(row.color.opacity(isDark ? 0.22 : 0.13), in: .rect(cornerRadius: 10))
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.ink)
                        Text(row.detail)
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                if index + 1 < items.count {
                    Divider().overlay(Palette.edge)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .travelPanel(radius: 22)
    }

    private func permissionCardIfNeeded(gate: OnboardingPermissionGate) -> AnyView? {
        switch step {
        case .welcome:
            return AnyView(
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label("隐私条款与地图服务授权", systemImage: "doc.text.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle((gate.termsAccepted && gate.amapConsentGranted) ? Palette.success : Palette.amber)
                        Spacer()
                        statusBadge(granted: gate.termsAccepted && gate.amapConsentGranted, denied: false)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(VouserLegalDocument.title)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Palette.ink)
                            Spacer()
                            Button("展开全文") {
                                showLegalSheet = true
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Palette.accent)
                        }

                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(VouserLegalDocument.intro)
                                    .font(.caption2)
                                    .foregroundStyle(Palette.muted)
                                ForEach(VouserLegalDocument.sections) { section in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(section.title)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Palette.ink)
                                        ForEach(Array(section.clauses.enumerated()), id: \.offset) { _, clause in
                                            Text(clause)
                                                .font(.caption2)
                                                .foregroundStyle(Palette.muted)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                            }
                            .padding(10)
                        }
                        .frame(height: 185)
                        .background(Palette.background.opacity(isDark ? 0.55 : 0.72), in: .rect(cornerRadius: 14))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.edge)
                        }

                        Toggle(isOn: $hasAcceptedVouserTerms) {
                            Text("我已阅读并同意《Vouser 隐私与政策 & 使用条款与声明》")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.ink)
                        }
                        .tint(Palette.buttonFill)
                    }

                    Divider().overlay(Palette.edge)

                    Toggle(isOn: Binding(
                        get: { mapSettings.amapConsent },
                        set: { mapSettings.setAmapConsent($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("同意使用高德地图底图与服务")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.ink)
                            Text("用于中国大陆底图渲染、地点检索与路线规划；同意后将在「设置 → 隐私与权限」中自动开启。")
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(Palette.buttonFill)

                    if let privacy = URL(string: "https://lbs.amap.com/pages/privacy/") {
                        Link("查看高德开放平台隐私政策", destination: privacy)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Palette.accent)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .travelPanel(radius: 22)
            )

        case .itinerary:
            return AnyView(
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label("步骤必需授权 · 完全访问", systemImage: "calendar.badge.plus")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(gate.calendarFullAccessGranted ? Palette.success : Palette.amber)
                        Spacer()
                        statusBadge(granted: gate.calendarFullAccessGranted,
                                    denied: permissions.calendarStatus != .notDetermined && !gate.calendarFullAccessGranted)
                    }

                    permissionActionRow(
                        title: L("系统日历权限（始终允许完全访问）", "iOS Calendar (Full Access)"),
                        subtitle: calendarStatusDescription,
                        granted: gate.calendarFullAccessGranted,
                        actionTitle: permissions.calendarStatus == .notDetermined
                            ? L("授权完全访问系统日历", "Grant Full Calendar Access")
                            : L("前往系统设置开启「完全访问」", "Enable Full Access in Settings")
                    ) {
                        hapticTick += 1
                        if permissions.calendarStatus == .notDetermined {
                            Task { await permissions.requestCalendar() }
                        } else {
                            openSystemSettings()
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .travelPanel(radius: 22)
            )

        case .mapLocation:
            return AnyView(
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label("步骤必需授权 · 始终允许", systemImage: "lock.shield.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle((gate.locationAlwaysGranted && gate.amapConsentGranted) ? Palette.success : Palette.amber)
                        Spacer()
                        statusBadge(granted: gate.locationAlwaysGranted && gate.amapConsentGranted,
                                    denied: !gate.locationAlwaysGranted && !permissions.canTriggerLocationDialog)
                    }

                    permissionActionRow(
                        title: L("地图定位权限（需要始终允许）", "Location Permission (Always Required)"),
                        subtitle: locationStatusDescription,
                        granted: gate.locationAlwaysGranted,
                        actionTitle: locationActionTitle
                    ) {
                        hapticTick += 1
                        if !permissions.requestLocationAlways() {
                            openSystemSettings()
                        }
                    }

                    Divider().overlay(Palette.edge)

                    HStack(spacing: 10) {
                        Image(systemName: gate.amapConsentGranted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(gate.amapConsentGranted ? Palette.success : Palette.amber)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("高德底图与隐私授权")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.ink)
                            Text(gate.amapConsentGranted ? "已同步开启「设置 → 隐私与权限」中的高德底图开关。" : "需同意使用高德底图与服务。")
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                        }
                        Spacer()
                        if !gate.amapConsentGranted {
                            Toggle("", isOn: Binding(
                                get: { mapSettings.amapConsent },
                                set: { mapSettings.setAmapConsent($0) }
                            ))
                            .labelsHidden()
                            .tint(Palette.buttonFill)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .travelPanel(radius: 22)
            )

        case .notifications:
            return AnyView(
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label("步骤必需授权", systemImage: "bell.badge.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(gate.notificationsGranted ? Palette.success : Palette.amber)
                        Spacer()
                        statusBadge(granted: gate.notificationsGranted,
                                    denied: permissions.notificationStatus == .denied)
                    }

                    permissionActionRow(
                        title: L("系统通知权限", "Notifications Permission"),
                        subtitle: notificationStatusDescription,
                        granted: gate.notificationsGranted,
                        actionTitle: permissions.notificationStatus == .denied
                            ? L("去系统设置开启通知", "Enable in Settings")
                            : L("开启通知提醒", "Allow Notifications")
                    ) {
                        hapticTick += 1
                        if permissions.notificationStatus == .denied {
                            openNotificationSettings()
                        } else {
                            Task { await permissions.requestNotifications(store: store) }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .travelPanel(radius: 22)
            )

        case .liveActivity:
            return AnyView(
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label("步骤必需授权", systemImage: "sparkles.rectangle.stack.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(gate.liveActivitiesEnabled ? Palette.success : Palette.amber)
                        Spacer()
                        statusBadge(granted: gate.liveActivitiesEnabled, denied: !gate.liveActivitiesEnabled)
                    }

                    permissionActionRow(
                        title: L("系统实时活动", "System Live Activities"),
                        subtitle: gate.liveActivitiesEnabled
                            ? L("已允许在灵动岛与锁屏展示行程实时倒计时。", "Enabled to show live countdowns on Lock Screen & Dynamic Island.")
                            : L("实时活动当前处于关闭状态，请在系统设置中为 Vouser 开启「实时活动」。", "Live Activities are off. Please enable Live Activities for Vouser in Settings."),
                        granted: gate.liveActivitiesEnabled,
                        actionTitle: L("前往系统设置开启", "Enable in Settings")
                    ) {
                        hapticTick += 1
                        openSystemSettings()
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .travelPanel(radius: 22)
            )

        case .walletAndTools:
            return AnyView(
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label("步骤必需授权", systemImage: "dot.radiowaves.left.and.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(gate.bluetoothGranted ? Palette.success : Palette.amber)
                        Spacer()
                        statusBadge(granted: gate.bluetoothGranted,
                                    denied: permissions.bluetoothStatus == .denied || permissions.bluetoothStatus == .restricted)
                    }

                    permissionActionRow(
                        title: L("蓝牙访问权限", "Bluetooth Access"),
                        subtitle: bluetoothStatusDescription,
                        granted: gate.bluetoothGranted,
                        actionTitle: (permissions.bluetoothStatus == .denied || permissions.bluetoothStatus == .restricted)
                            ? L("去系统设置开启蓝牙", "Enable Bluetooth in Settings") : L("允许蓝牙访问", "Allow Bluetooth Access")
                    ) {
                        hapticTick += 1
                        if permissions.bluetoothStatus == .notDetermined {
                            permissions.requestBluetooth()
                        } else {
                            openSystemSettings()
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .travelPanel(radius: 22)
            )

        case .ready:
            return nil
        }
    }

    private func permissionActionRow(title: String, subtitle: String,
                                     granted: Bool, actionTitle: String,
                                     action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(granted ? Palette.success : Palette.amber)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            if !granted {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.glass)
            }
        }
    }

    private func statusBadge(granted: Bool, denied: Bool) -> some View {
        let label = granted ? L("已开启", "Enabled") : (denied ? L("请在系统开启", "Open Settings") : L("待授权", "Required"))
        let color = granted ? Palette.success : (denied ? Palette.danger : Palette.amber)
        return Text(label)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(isDark ? 0.22 : 0.13), in: .capsule)
    }

    private var readyGuidanceCards: some View {
        VStack(spacing: 12) {
            readyGuideRow(
                icon: "hand.raised.fill",
                color: Palette.success,
                title: L("管理已授权的权限", "Manage Granted Permissions"),
                description: L("系统日历完全访问、地图定位始终允许、高德底图授权、通知、实时活动与蓝牙权限，后续均可随时在「我的 → 设置 → 隐私与权限」中统一管理、调整或撤回。",
                               "Calendar, Always Location, Amap consent, Notifications, Live Activities, and Bluetooth can be managed anytime in Profile -> Settings -> Privacy & Permissions.")
            )
            readyGuideRow(
                icon: "book.pages.fill",
                color: Palette.aqua,
                title: L("随时重温使用教程与文档", "Revisit Guide & Docs Anytime"),
                description: L("如需再次查看完整功能说明、日历同步或卡包操作指南，可随时前往「我的 → 设置 → 使用教程与相关文档」重新阅读或重放本引导。",
                               "Revisit full feature walkthroughs, Calendar sync tips, or replay this onboarding anytime under Profile -> Settings -> User Guide & Documentation.")
            )
        }
    }

    private func readyGuideRow(icon: String, color: Color, title: String, description: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 40, height: 40)
                .background(color.opacity(isDark ? 0.22 : 0.13), in: .rect(cornerRadius: 12))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Palette.ink)
                Text(description)
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .travelPanel(radius: 22)
    }

    private func bottomActionBar(gate: OnboardingPermissionGate) -> some View {
        Button {
            handlePrimaryButton(gate: gate)
        } label: {
            HStack(spacing: 8) {
                Text(primaryButtonTitle(gate: gate))
                    .font(.headline)
                if canProceedCurrentStep && step != .ready {
                    Image(systemName: "arrow.right")
                        .font(.subheadline.weight(.bold))
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
        .buttonStyle(.glassProminent)
        .tint(Palette.buttonFill)
        .disabled(permissions.requesting || (!isReplay && step == .welcome && !(gate.termsAccepted && gate.amapConsentGranted)))
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    private func primaryButtonTitle(gate: OnboardingPermissionGate) -> String {
        if !canProceedCurrentStep {
            switch step {
            case .welcome:
                return L("请同意所有隐私条款与政策", "Please Agree to All Privacy Terms & Policies")
            case .itinerary:
                return permissions.calendarStatus == .notDetermined
                    ? L("开启系统日历完全访问", "Grant Full Calendar Access")
                    : L("前往系统设置选择「完全访问」", "Select Full Access in Settings")
            case .mapLocation:
                if !gate.locationAlwaysGranted {
                    return locationActionTitle
                }
                return L("同意高德底图服务并继续", "Accept Amap & Continue")
            case .notifications:
                return permissions.notificationStatus == .denied
                    ? L("前往系统设置开启通知", "Enable Notifications in Settings")
                    : L("开启通知提醒权限", "Allow Notifications")
            case .liveActivity:
                return L("前往系统设置开启实时活动", "Enable Live Activities in Settings")
            case .walletAndTools:
                return (permissions.bluetoothStatus == .denied || permissions.bluetoothStatus == .restricted)
                    ? L("前往系统设置开启蓝牙", "Enable Bluetooth in Settings")
                    : L("开启蓝牙权限", "Allow Bluetooth Access")
            case .ready:
                break
            }
        }

        switch step {
        case .welcome: return L("开启探索之旅", "Start Exploring")
        case .itinerary, .mapLocation, .notifications, .liveActivity: return L("下一步", "Continue")
        case .walletAndTools: return L("完成引导", "Finish Setup")
        case .ready: return isReplay ? L("返回设置", "Back to Settings") : L("进入 Vouser", "Enter Vouser")
        }
    }

    private func handlePrimaryButton(gate: OnboardingPermissionGate) {
        if !canProceedCurrentStep {
            hapticTick += 1
            switch step {
            case .welcome:
                break
            case .itinerary:
                if permissions.calendarStatus == .notDetermined {
                    Task { await permissions.requestCalendar() }
                } else {
                    openSystemSettings()
                }
            case .mapLocation:
                if !gate.locationAlwaysGranted {
                    if !permissions.requestLocationAlways() {
                        openSystemSettings()
                    }
                } else if !gate.amapConsentGranted {
                    permissions.enableAmapConsent()
                    successTick += 1
                }
            case .notifications:
                if permissions.notificationStatus == .denied {
                    openNotificationSettings()
                } else {
                    Task { await permissions.requestNotifications(store: store) }
                }
            case .liveActivity:
                openSystemSettings()
            case .walletAndTools:
                if permissions.bluetoothStatus == .notDetermined {
                    permissions.requestBluetooth()
                } else {
                    openSystemSettings()
                }
            case .ready:
                break
            }
            return
        }

        if step == .ready {
            successTick += 1
            onFinish()
            return
        }

        hapticTick += 1
        if let next = OnboardingStep(rawValue: step.rawValue + 1) {
            move(to: next, dir: 1)
            if next == .ready { successTick += 1 }
        }
    }

    private func goBack() {
        hapticTick += 1
        if let prev = OnboardingStep(rawValue: step.rawValue - 1) {
            move(to: prev, dir: -1)
        }
    }

    private func move(to target: OnboardingStep, dir: CGFloat) {
        direction = dir
        withAnimation(motion) {
            step = target
        }
    }

    private func triggerHeroEntrance() {
        heroEntered = false
        Task { @MainActor in
            await Task.yield()
            heroEntered = true
        }
    }

    private var calendarStatusDescription: String {
        switch permissions.calendarStatus {
        case .notDetermined: L("用于将旅行安排直接写入系统日历并更新已有日程。", "Write scheduled stops directly to iOS Calendar and keep them synced.")
        case .fullAccess: L("已获得系统日历「完全访问」权限，可继续下一步。", "Full Calendar Access granted. You can proceed.")
        case .writeOnly: L("当前为「仅允许添加」，请在系统设置切换为「完全访问」。", "Currently Add-Only. Please switch to Full Access in Settings.")
        case .denied, .restricted: L("日历权限当前已关闭，请在系统设置中开启「完全访问」。", "Calendar access is off. Please grant Full Access in Settings.")
        @unknown default: L("请开启系统日历完全访问后继续。", "Enable Full Calendar Access to continue.")
        }
    }

    private var locationActionTitle: String {
        switch permissions.locationStatus {
        case .notDetermined: return L("授权地图定位（始终允许）", "Allow Always Location")
        case .authorizedWhenInUse where !permissions.alwaysUpgradeRequested: return L("升级为「始终允许」定位", "Upgrade to Always")
        default: return L("前往系统设置选择「始终」", "Select Always in Settings")
        }
    }

    private var locationStatusDescription: String {
        switch permissions.locationStatus {
        case .notDetermined: L("需要在地图、旅途距离与后台定位中保持「始终允许」。", "Requires Always permission for maps, distances, and continuous tracking.")
        case .authorizedWhenInUse: L("当前为「使用 App 期间」，请升级或前往系统设置选择「始终」。", "Currently While Using. Please upgrade to Always in Settings.")
        case .authorizedAlways: L("已允许「始终」访问位置，可继续下一步。", "Always location permission granted. You can continue.")
        case .denied, .restricted: L("定位权限当前已关闭，请前往系统设置选择「始终」后再继续。", "Location access is off. Enable Always access in Settings.")
        @unknown default: L("请开启始终定位权限后继续。", "Enable Always location access to continue.")
        }
    }

    private var notificationStatusDescription: String {
        switch permissions.notificationStatus {
        case .notDetermined: L("准时向你发送行程出发与跨时区提醒。", "Receive timely departure alerts across destination time zones.")
        case .authorized, .provisional, .ephemeral: L("已允许接收通知提醒，可随时点击下一步。", "Notifications allowed. Tap Continue when ready.")
        case .denied: L("通知权限当前已关闭，请前往系统设置开启后再继续。", "Notifications are off. Enable them in Settings to continue.")
        @unknown default: L("请开启通知权限后继续。", "Enable Notifications to continue.")
        }
    }

    private var bluetoothStatusDescription: String {
        switch permissions.bluetoothStatus {
        case .notDetermined: L("用于旅途周边设备连接与近场定位辅助功能。", "Used for travel accessory pairing and proximity assistance.")
        case .allowedAlways: L("已允许蓝牙访问，可完成引导。", "Bluetooth access allowed. Ready to finish.")
        case .denied, .restricted: L("蓝牙权限当前已关闭，请前往系统设置开启后再继续。", "Bluetooth access is off. Enable it in Settings to continue.")
        @unknown default: L("请开启蓝牙权限后继续。", "Enable Bluetooth access to continue.")
        }
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    private func openNotificationSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            openURL(url)
        } else {
            openSystemSettings()
        }
    }
}

private struct OnboardingHeroStage: View {
    @Environment(\.colorScheme) private var colorScheme
    let step: OnboardingStep
    let accent: Color
    let entered: Bool
    let reduceMotion: Bool

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { clock in
            let t = reduceMotion ? 0 : clock.date.timeIntervalSinceReferenceDate
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [accent.opacity(isDark ? 0.28 : 0.18), .clear],
                                         center: .center, startRadius: 8, endRadius: 120))
                    .frame(width: 240, height: 240)
                    .scaleEffect(entered ? (1 + 0.04 * sin(t * 1.4)) : 0.85)

                switch step {
                case .welcome:
                    welcomeArtwork(time: t)
                case .itinerary:
                    itineraryArtwork(time: t)
                case .mapLocation:
                    mapArtwork(time: t)
                case .notifications:
                    notificationArtwork(time: t)
                case .liveActivity:
                    liveActivityArtwork(time: t)
                case .walletAndTools:
                    walletArtwork(time: t)
                case .ready:
                    readyArtwork(time: t)
                }
            }
            .frame(height: 220)
            .frame(maxWidth: .infinity)
            .scaleEffect(entered ? 1 : 0.90)
            .opacity(entered ? 1 : 0.05)
            .animation(reduceMotion ? nil : .spring(response: 0.54, dampingFraction: 0.80), value: entered)
            .accessibilityHidden(true)
        }
    }

    private func welcomeArtwork(time: TimeInterval) -> some View {
        let orbitIcons: [(symbol: String, color: Color, radius: CGFloat, phase: Double)] = [
            ("airplane", Palette.aqua, 86, 0.2),
            ("map.fill", Palette.success, 86, 1.8),
            ("ticket.fill", Palette.amber, 86, 3.4),
            ("sparkles", Palette.violet, 86, 5.0)
        ]

        return ZStack {
            Circle()
                .strokeBorder(accent.opacity(0.24), style: StrokeStyle(lineWidth: 1.4, dash: [5, 6]))
                .frame(width: 172, height: 172)
                .rotationEffect(.radians(time * 0.14))

            Circle()
                .strokeBorder(Palette.aqua.opacity(0.20), lineWidth: 1)
                .frame(width: 124, height: 124)

            ForEach(Array(orbitIcons.enumerated()), id: \.offset) { _, item in
                let angle = item.phase + time * 0.36
                Image(systemName: item.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(item.color)
                    .frame(width: 36, height: 36)
                    .glassEffect(.regular, in: .circle)
                    .offset(x: cos(angle) * item.radius, y: sin(angle) * item.radius)
            }

            BrandMark()
                .scaleEffect(1.85)
                .shadow(color: accent.opacity(0.28), radius: 14, x: 0, y: 6)
                .offset(y: sin(time * 1.8) * 3.5)
        }
    }

    private func itineraryArtwork(time: TimeInterval) -> some View {
        let float = sin(time * 1.6) * 4
        return ZStack {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        Label("东京 · 日本", systemImage: "location.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Palette.accent)
                        Text("东京漫游")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(Palette.ink)
                    }
                    Spacer()
                    Text("33%")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(Palette.aqua)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Palette.aqua.opacity(0.16), in: .capsule)
                }

                GeometryReader { track in
                    Capsule()
                        .fill(Palette.accent.opacity(0.15))
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(LinearGradient(colors: [Palette.accent, Palette.aqua],
                                                     startPoint: .leading, endPoint: .trailing))
                                .frame(width: track.size.width * (0.48 + 0.14 * sin(time * 1.3)))
                        }
                }
                .frame(height: 8)
            }
            .padding(15)
            .frame(width: 248)
            .travelPanel(radius: 20)
            .offset(x: -14, y: -28 + float)

            HStack(spacing: 10) {
                Image(systemName: "camera.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 34, height: 34)
                    .background(Palette.accent.opacity(0.15), in: .rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text("下一站 · 明治神宫")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                    Text("10:00 · 步行约 12 分钟")
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                }
                Spacer()
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Palette.success)
            }
            .padding(13)
            .frame(width: 246)
            .glassEffect(.regular, in: .rect(cornerRadius: 18))
            .offset(x: 16, y: 40 - float)
        }
    }

    private func mapArtwork(time: TimeInterval) -> some View {
        let wave1 = (time * 0.45).truncatingRemainder(dividingBy: 1.0)
        let wave2 = (time * 0.45 + 0.5).truncatingRemainder(dividingBy: 1.0)
        return ZStack {
            RoundedRectangle(cornerRadius: 24)
                .fill(Palette.panel)
                .overlay {
                    RoundedRectangle(cornerRadius: 24).strokeBorder(Palette.edge)
                }
                .frame(width: 256, height: 158)

            Circle()
                .stroke(Palette.success.opacity(1 - wave1), lineWidth: 2)
                .frame(width: 44 + wave1 * 120, height: 44 + wave1 * 120)
            Circle()
                .stroke(Palette.aqua.opacity(1 - wave2), lineWidth: 2)
                .frame(width: 44 + wave2 * 120, height: 44 + wave2 * 120)

            Label("浅草寺", systemImage: "camera.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassEffect(.regular, in: .capsule)
                .offset(x: -66, y: -42 + sin(time * 1.5) * 3)

            Label("东京站", systemImage: "tram.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassEffect(.regular, in: .capsule)
                .offset(x: 68, y: 42 - sin(time * 1.5) * 3)

            Image(systemName: "mappin.circle.fill")
                .font(.system(size: 46))
                .foregroundStyle(Palette.success)
                .symbolRenderingMode(.hierarchical)
                .offset(y: sin(time * 2.1) * 4)
        }
    }

    private func notificationArtwork(time: TimeInterval) -> some View {
        let ringAngle = sin(time * 5.2) * 8
        let ripple = (time * 0.6).truncatingRemainder(dividingBy: 1.0)
        return ZStack {
            Circle()
                .stroke(Palette.amber.opacity((1 - ripple) * 0.55), lineWidth: 2)
                .frame(width: 72 + ripple * 110, height: 72 + ripple * 110)
                .offset(y: -28)

            Image(systemName: "bell.badge.fill")
                .font(.system(size: 48))
                .foregroundStyle(Palette.amber)
                .symbolRenderingMode(.hierarchical)
                .rotationEffect(.degrees(ringAngle))
                .offset(y: -28)

            HStack(spacing: 10) {
                BrandMark()
                    .scaleEffect(0.82)
                VStack(alignment: .leading, spacing: 2) {
                    Text("行程即将出发")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Palette.ink)
                    Text("45 分钟后 · 前往明治神宫（当地时间 10:00）")
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(width: 274)
            .glassEffect(.regular, in: .rect(cornerRadius: 18))
            .offset(y: 48 + sin(time * 1.8) * 3)
        }
    }

    private func liveActivityArtwork(time: TimeInterval) -> some View {
        let pulse = 0.55 + 0.45 * sin(time * 3.0)
        let progress = 0.52 + 0.18 * sin(time * 1.2)
        return VStack(spacing: 14) {
            HStack(spacing: 10) {
                Circle()
                    .fill(Palette.successOnDark)
                    .frame(width: 8, height: 8)
                    .opacity(pulse)
                Image(systemName: "airplane")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                Text("NH105 · 42 分钟后登机")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Color.black.opacity(0.88), in: .capsule)
            .overlay {
                Capsule().strokeBorder(Palette.violet.opacity(0.45), lineWidth: 1)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("航班", systemImage: "airplane")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Palette.violet)
                    Spacer()
                    Text("12:40 · T3")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(Palette.ink)
                }
                Text("东京羽田国际机场")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Palette.ink)
                GeometryReader { track in
                    Capsule()
                        .fill(Palette.violet.opacity(0.18))
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(LinearGradient(colors: [Palette.violet, Palette.aqua],
                                                     startPoint: .leading, endPoint: .trailing))
                                .frame(width: track.size.width * progress)
                        }
                }
                .frame(height: 7)
            }
            .padding(15)
            .frame(width: 268)
            .travelPanel(radius: 20)
        }
    }

    private func walletArtwork(time: TimeInterval) -> some View {
        let sway = sin(time * 1.6) * 2.5
        let cards: [(title: String, icon: String, color: Color, offsetY: CGFloat, angle: Double)] = [
            (L("护照与签证", "Passport & Visa"), "person.text.rectangle.fill", Palette.accent, -34, -4 + sway * 0.5),
            (L("羽田登机牌", "Boarding Pass"), "airplane", Palette.aqua, -4, 0),
            (L("美术馆电子票", "Museum Ticket"), "ticket.fill", Palette.amber, 26, 4 - sway * 0.5)
        ]

        return ZStack {
            ForEach(Array(cards.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 10) {
                    Image(systemName: item.icon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(item.color)
                        .frame(width: 30, height: 30)
                        .background(item.color.opacity(0.15), in: .rect(cornerRadius: 8))
                    Text(item.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Palette.ink)
                    Spacer()
                    Image(systemName: "qrcode")
                        .foregroundStyle(Palette.muted)
                }
                .padding(.horizontal, 15)
                .frame(width: 242, height: 64)
                .travelPanel(radius: 18)
                .rotationEffect(.degrees(item.angle))
                .offset(y: item.offsetY)
                .zIndex(Double(index))
            }
        }
    }

    private func readyArtwork(time: TimeInterval) -> some View {
        let wave = (time * 0.45).truncatingRemainder(dividingBy: 1.0)
        return ZStack {
            Circle()
                .stroke(Palette.success.opacity((1 - wave) * 0.5), lineWidth: 2)
                .frame(width: 88 + wave * 116, height: 88 + wave * 116)

            BrandMark()
                .scaleEffect(1.9)
                .shadow(color: Palette.success.opacity(0.28), radius: 14, x: 0, y: 6)

            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 34))
                .foregroundStyle(Palette.success)
                .background(Circle().fill(Palette.background).padding(4))
                .offset(x: 34, y: 30 + sin(time * 2.2) * 2)
        }
    }
}

private struct OnboardingSkipPermissionSheet: View {
    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var permissions: OnboardingPermissionsCoordinator
    @State private var mapSettings = MapProviderSettings.shared
    @AppStorage("hasAcceptedVouserTerms") private var hasAcceptedVouserTerms = false
    @State private var showLegalSheet = false
    var onConfirmSkip: () -> Void

    private var isDark: Bool { colorScheme == .dark }
    private var gate: OnboardingPermissionGate {
        permissions.gate(termsAccepted: hasAcceptedVouserTerms, amapConsent: mapSettings.amapConsent)
    }

    var body: some View {
        let _ = LanguageManager.shared.current
        let currentGate = gate

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("跳过教程需先同意条款并完成全部授权", systemImage: "checkmark.shield.fill")
                            .font(.headline)
                            .foregroundStyle(currentGate.allGranted ? Palette.success : Palette.ink)
                        Text("开始使用 Vouser 需先阅读同意隐私与使用条款，并授予高德底图、系统日历、始终定位、通知、实时活动与蓝牙权限；后续均可在「设置 → 隐私与权限」随时管理。")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .travelPanel(radius: 20)

                    VStack(spacing: 12) {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.text.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.accent)
                                .frame(width: 34, height: 34)
                                .background(Palette.accent.opacity(isDark ? 0.22 : 0.13), in: .rect(cornerRadius: 10))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Vouser 隐私与政策 & 使用条款")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Palette.ink)
                                Button("阅读完整文档") {
                                    showLegalSheet = true
                                }
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Palette.accent)
                            }
                            Spacer()
                            Toggle("", isOn: $hasAcceptedVouserTerms)
                                .labelsHidden()
                                .tint(Palette.buttonFill)
                        }

                        Divider().overlay(Palette.edge)

                        HStack(spacing: 12) {
                            Image(systemName: "map.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.aqua)
                                .frame(width: 34, height: 34)
                                .background(Palette.aqua.opacity(isDark ? 0.22 : 0.13), in: .rect(cornerRadius: 10))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("高德底图隐私授权")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Palette.ink)
                                if let privacy = URL(string: "https://lbs.amap.com/pages/privacy/") {
                                    Link("查看高德开放平台隐私政策", destination: privacy)
                                        .font(.caption2)
                                        .foregroundStyle(Palette.accent)
                                }
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { mapSettings.amapConsent },
                                set: { mapSettings.setAmapConsent($0) }
                            ))
                            .labelsHidden()
                            .tint(Palette.buttonFill)
                        }

                        Divider().overlay(Palette.edge)

                        skipRow(
                            icon: "calendar.badge.plus",
                            color: Palette.accent,
                            title: L("系统日历（完全访问）", "iOS Calendar (Full Access)"),
                            detail: currentGate.calendarFullAccessGranted
                                ? L("已授权完全访问系统日历", "Full Calendar Access granted")
                                : L("用于将旅行安排写入并更新至系统日历", "Write & update stops in iOS Calendar"),
                            granted: currentGate.calendarFullAccessGranted,
                            actionTitle: permissions.calendarStatus == .notDetermined ? L("授权", "Allow") : L("去设置", "Settings")
                        ) {
                            if permissions.calendarStatus == .notDetermined {
                                Task { await permissions.requestCalendar() }
                            } else {
                                openSettings()
                            }
                        }

                        Divider().overlay(Palette.edge)

                        skipRow(
                            icon: "location.fill",
                            color: Palette.success,
                            title: L("地图定位（始终允许）", "Location (Always)"),
                            detail: currentGate.locationAlwaysGranted
                                ? L("已授权始终访问位置", "Always location granted")
                                : L("需要「始终允许」以支持全程定位服务", "Requires Always access for continuous mapping"),
                            granted: currentGate.locationAlwaysGranted,
                            actionTitle: permissions.canTriggerLocationDialog ? L("授权", "Allow") : L("去设置", "Settings")
                        ) {
                            if !permissions.requestLocationAlways() {
                                openSettings()
                            }
                        }

                        Divider().overlay(Palette.edge)

                        skipRow(
                            icon: "bell.badge.fill",
                            color: Palette.amber,
                            title: L("通知提醒", "Notifications"),
                            detail: currentGate.notificationsGranted
                                ? L("已授权发送通知提醒", "Notifications allowed")
                                : L("用于准时发送出发与行前提醒", "Send timely departure & prep alerts"),
                            granted: currentGate.notificationsGranted,
                            actionTitle: permissions.notificationStatus == .denied ? L("去设置", "Settings") : L("授权", "Allow")
                        ) {
                            if permissions.notificationStatus == .denied {
                                openNotificationSettings()
                            } else {
                                Task { await permissions.requestNotifications(store: store) }
                            }
                        }

                        Divider().overlay(Palette.edge)

                        skipRow(
                            icon: "timer",
                            color: Palette.violet,
                            title: L("实时活动", "Live Activities"),
                            detail: currentGate.liveActivitiesEnabled
                                ? L("已在系统开启实时活动", "Live Activities enabled")
                                : L("请在系统设置中允许 Vouser 实时活动", "Enable Live Activities for Vouser in Settings"),
                            granted: currentGate.liveActivitiesEnabled,
                            actionTitle: L("去设置", "Settings")
                        ) {
                            openSettings()
                        }

                        Divider().overlay(Palette.edge)

                        skipRow(
                            icon: "dot.radiowaves.left.and.right",
                            color: Palette.aqua,
                            title: L("蓝牙访问", "Bluetooth"),
                            detail: currentGate.bluetoothGranted
                                ? L("已授权使用蓝牙", "Bluetooth access granted")
                                : L("用于周边设备连接与近场定位辅助", "Supports travel accessories & proximity"),
                            granted: currentGate.bluetoothGranted,
                            actionTitle: permissions.bluetoothStatus == .notDetermined ? L("授权", "Allow") : L("去设置", "Settings")
                        ) {
                            if permissions.bluetoothStatus == .notDetermined {
                                permissions.requestBluetooth()
                            } else {
                                openSettings()
                            }
                        }
                    }
                    .padding(16)
                    .travelPanel(radius: 22)

                    if !currentGate.allGranted {
                        Button {
                            Task { await permissions.requestAllPending(store: store) }
                        } label: {
                            Label("一键申请全部系统权限", systemImage: "sparkles")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.glass)
                        .disabled(permissions.requesting)
                    }

                    Button {
                        onConfirmSkip()
                    } label: {
                        Text(currentGate.allGranted
                             ? L("确认跳过并继续", "Confirm & Skip")
                             : L("请先完成以上全部权限（还差 \(currentGate.missingCount) 项）",
                                 "Grant All Permissions First (\(currentGate.missingCount) remaining)"))
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Palette.buttonFill)
                    .disabled(!currentGate.allGranted)
                }
                .padding(20)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .background { TravelBackground() }
            .navigationTitle("跳过前权限确认")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回引导") { dismiss() }
                }
            }
            .task(id: scenePhase) {
                if scenePhase == .active {
                    await permissions.refresh()
                }
            }
            .sheet(isPresented: $showLegalSheet) {
                NavigationStack {
                    VouserLegalDocumentPage(showsDismiss: true)
                }
            }
        }
    }

    private func skipRow(icon: String, color: Color, title: String, detail: String,
                         granted: Bool, actionTitle: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(color.opacity(isDark ? 0.22 : 0.13), in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
            }
            Spacer()
            if granted {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Palette.success)
            } else {
                Button(actionTitle, action: action)
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.glass)
            }
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    private func openNotificationSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            openURL(url)
        } else {
            openSettings()
        }
    }
}
