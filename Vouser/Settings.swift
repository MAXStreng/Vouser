import ActivityKit
import Combine
import CoreLocation
import Network
import SwiftUI
import UIKit
import UserNotifications

enum AppearanceMode: String, CaseIterable {
    case system, light, dark

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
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
        case .system: "系统默认"
        case .softBell: "轻铃"
        case .waymark: "启程"
        case .silent: "静音"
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
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct VouserSettingsPage: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                row("账户信息", icon: "person.crop.circle", color: Palette.accent) {
                    ContentUnavailableView("账户信息", systemImage: "person.crop.circle",
                                           description: Text("账户功能即将开放。"))
                        .settingsPage("账户信息")
                }
                row("偏好设置", icon: "slider.horizontal.3", color: Palette.aqua) { PreferenceSettingsPage() }
                row("外观与个性化", icon: "paintbrush", color: Palette.violet) { AppearanceSettingsPage() }
                row("通知与提醒", icon: "bell", color: Palette.amber) { ReminderSettingsPage() }
                row("隐私与权限", icon: "hand.raised", color: Palette.success) { PrivacySettingsPage() }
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
                Text(title).font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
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

private struct PreferenceSettingsPage: View {
    @AppStorage("launchTab") private var launchTab = VouserTab.home
    @AppStorage("travelFormatLanguage") private var language = TravelFormatLanguage.chinese
    @AppStorage("travelClock") private var clock = TravelClock.twentyFourHour
    @AppStorage("travelDistance") private var distance = TravelDistance.metric

    var body: some View {
        Form {
            Section("启动") {
                Picker("启动时打开", selection: $launchTab) {
                    ForEach(VouserTab.allCases, id: \.self) { Text($0.title).tag($0) }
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
                LabeledContent("格式预览") {
                    Text(Date.now.travelText("M月d日 HH:mm", in: .current, language: language, clock: clock))
                }
            } footer: {
                Text("语言与地区格式用于日期、数字和系统控件。Vouser 的功能文案目前使用简体中文。")
            }
        }
        .settingsPage("偏好设置")
    }
}

private struct AppearanceSettingsPage: View {
    @AppStorage("appearanceMode") private var appearance = AppearanceMode.system
    @AppStorage("animatedBackground") private var animated = true
    @State private var themeManager = ThemeManager.shared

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
                        Button {
                            withAnimation(.smooth(duration: 0.25)) {
                                themeManager.select(option)
                            }
                        } label: {
                            VStack(spacing: 8) {
                                ZStack {
                                    Circle()
                                        .fill(option.swatchColor)
                                        .frame(width: 34, height: 34)
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.caption.weight(.bold))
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
                        .accessibilityLabel("主题色，\(option.title)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("主题色调")
            } footer: {
                Text("切换主题色会同步更新全局强调色、动态背景色调与实时活动样式。")
            }
            Section("图标") {
                NavigationLink { AppIconsPage() } label: { Label("App 图标", systemImage: "app.dashed") }
            }
        }
        .settingsPage("外观与个性化")
    }
}

private struct ReminderSettingsPage: View {
    @AppStorage("reminderTone") private var tone = ReminderTone.system
    @AppStorage("activityReminderLead") private var lead = 30

    var body: some View {
        Form {
            Section {
                Picker("提醒铃声", selection: $tone) {
                    ForEach(ReminderTone.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("新建活动默认提前", selection: $lead) {
                    ForEach([5, 10, 15, 30, 45, 60], id: \.self) { Text("\($0) 分钟").tag($0) }
                }
            }
            Section("测试") { TestReminderRows() }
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
                testMessage = "请先在「隐私与权限」中开启通知。"
                DeveloperLog.shared.record("通知", "测试提醒未排入，系统授权状态 \(settings.authorizationStatus.rawValue)")
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "Vouser 测试提醒"
            content.body = "行程提醒会使用你选择的铃声。"
            content.sound = tone.sound
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
            try await center.add(UNNotificationRequest(identifier: "vouser.settings.test", content: content, trigger: trigger))
            testMessage = tone != .silent && settings.soundSetting != .enabled
                ? "测试提醒已排入。系统通知声音当前未开启。"
                : "测试提醒已排入，将在约 2 秒后送达。"
            DeveloperLog.shared.record("通知", "测试提醒已排入，铃声 \(tone.title)")
        } catch {
            testMessage = "测试提醒未能排入，请重试。"
            DeveloperLog.shared.failure("通知", "测试提醒失败", error)
        }
    }
}

private struct AppIconsPage: View {
    @Environment(\.scenePhase) private var phase
    @AppStorage("selectedAppIcon") private var savedIcon = ""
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
                Button {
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
                        if selected == target {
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
    @Published private(set) var fix: CLLocation?
    @Published private(set) var locating = false
    @Published var message: String?
    private var awaitingPermission = false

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
            message = "定位不可用，可在系统设置中查看 Vouser 的定位权限。"
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        status = manager.authorizationStatus
        guard awaitingPermission, status != .notDetermined else { return }
        awaitingPermission = false
        locate()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        locating = false
        fix = locations.last
        if fix != nil { DeveloperLog.shared.record("定位", "单次定位成功") }
        else { message = "暂时无法取得位置，请稍后重试。" }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        locating = false
        DeveloperLog.shared.failure("定位", "单次定位失败", error)
        message = "暂时无法取得位置，请稍后重试。"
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

private struct PrivacySettingsPage: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @Environment(TripStore.self) private var store
    @StateObject private var location = MapLocationAccess()
    @State private var notifications = "正在读取"
    @State private var network = "正在检测"
    @State private var activityEnabled = false
    @State private var permissionError: String?

    var body: some View {
        Form {
            Section("地图") {
                NavigationLink { MapProviderSettingsPage() } label: { Label("地图数据来源", systemImage: "map") }
                AmapPrivacyRows()
            }
            Section("系统授权") {
                Button {
                    Task { await manageNotifications() }
                } label: { LabeledContent("通知", value: notifications) }
                Button {
                    if location.status == .notDetermined { location.authorize() }
                    else { openSystemSettings() }
                } label: { LabeledContent("地图定位", value: locationLabel) }
                Button { openSystemSettings() } label: {
                    LabeledContent("实时活动", value: activityEnabled ? "已允许" : "已关闭")
                }
                if let permissionError { Text(permissionError).foregroundStyle(.secondary) }
            }
            Section("连接与文件访问") {
                LabeledContent("当前网络", value: network)
                LabeledContent("蓝牙", value: "当前功能无需蓝牙")
                LabeledContent("相册与文件", value: "仅访问你选取的项目")
            }
            Section {
                Toggle("同意为我们分析与改进", isOn: .constant(false))
                    .disabled(true)
            } footer: {
                Text("分析与改进功能尚未开放。")
            }
            Button("打开 Vouser 系统设置", systemImage: "gear") { openSystemSettings() }
        }
        .settingsPage("隐私与权限")
        .task(id: phase) {
            if phase == .active { await refresh() }
        }
        .task {
            let monitor = NWPathMonitor()
            let updates = AsyncStream<String> { continuation in
                monitor.pathUpdateHandler = { path in
                    let label: String
                    if path.status != .satisfied { label = "未连接" }
                    else if path.usesInterfaceType(.wifi) { label = "Wi‑Fi" }
                    else if path.usesInterfaceType(.cellular) { label = "蜂窝数据" }
                    else if path.usesInterfaceType(.wiredEthernet) { label = "有线网络" }
                    else { label = "已连接" }
                    continuation.yield(label)
                }
                continuation.onTermination = { _ in monitor.cancel() }
                monitor.start(queue: DispatchQueue(label: "vouser.settings.network"))
            }
            for await label in updates { network = label }
        }
    }

    private var locationLabel: String {
        switch location.status {
        case .notDetermined: "点按申请"
        case .denied: "已关闭"
        case .restricted: "受系统限制"
        case .authorizedAlways: "始终允许"
        case .authorizedWhenInUse: "使用期间允许"
        @unknown default: "未知"
        }
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    @MainActor private func refresh() async {
        activityEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: notifications = "点按申请"
        case .denied: notifications = "已关闭"
        case .authorized: notifications = settings.soundSetting == .enabled ? "已允许" : "已允许 · 声音关闭"
        case .provisional: notifications = "静默送达"
        case .ephemeral: notifications = "临时允许"
        @unknown default: notifications = "未知"
        }
    }

    @MainActor private func manageNotifications() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            do {
                _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
                permissionError = nil
            } catch { permissionError = "通知授权未完成，请重试。" }
            store.syncNotifications()
            await refresh()
        } else if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            openURL(url)
        }
    }
}
