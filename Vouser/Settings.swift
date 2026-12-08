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

struct VouserSettingsPage: View {
    @AppStorage("appearanceMode") private var appearance = AppearanceMode.system
    @AppStorage("animatedBackground") private var animated = true
    @AppStorage("launchTab") private var launchTab = VouserTab.home
    @AppStorage("reminderTone") private var tone = ReminderTone.system
    @AppStorage("activityReminderLead") private var lead = 30
    @Environment(TripStore.self) private var store
    @State private var testMessage: String?
    @State private var testing = false

    var body: some View {
        Form {
            Section("外观与个性化") {
                Picker("显示模式", selection: $appearance) {
                    ForEach(AppearanceMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                NavigationLink { AppIconsPage() } label: { Label("App 图标", systemImage: "app.dashed") }
                Toggle("动态渐变背景", isOn: $animated)
                Picker("启动时打开", selection: $launchTab) {
                    ForEach(VouserTab.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            Section("行程提醒") {
                Picker("提醒铃声", selection: $tone) {
                    ForEach(ReminderTone.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("新建活动默认提前", selection: $lead) {
                    ForEach([5, 10, 15, 30, 45, 60], id: \.self) { Text("\($0) 分钟").tag($0) }
                }
                Button("发送测试提醒", systemImage: "bell.badge") {
                    Task { await sendTest() }
                }
                .disabled(testing)
                if let testMessage { Text(testMessage).font(.footnote).foregroundStyle(.secondary) }
            }
            Section("地图与系统权限") {
                NavigationLink { MapProviderSettingsPage() } label: { Label("地图数据来源", systemImage: "map") }
                NavigationLink { AccessSettingsPage() } label: { Label("权限与网络", systemImage: "hand.raised") }
            }
            Section("关于 Vouser") {
                let info = Bundle.main.infoDictionary
                let version = info?["CFBundleShortVersionString"] as? String ?? "—"
                let build = info?["CFBundleVersion"] as? String ?? "—"
                let channel = info?["VouserReleaseChannel"] as? String ?? ""
                LabeledContent("版本", value: "\(version) \(channel) (\(build))")
            }
        }
        .scrollContentBackground(.hidden)
        .background { TravelBackground() }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
    }

    @MainActor private func sendTest() async {
        testing = true
        defer { testing = false }
        let center = UNUserNotificationCenter.current()
        do {
            var settings = await center.notificationSettings()
            if settings.authorizationStatus == .notDetermined {
                _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
                settings = await center.notificationSettings()
            }
            store.syncNotifications()
            guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else {
                testMessage = "请先在「权限与网络」中开启通知。"
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "Vouser 测试提醒"
            content.body = "行程提醒会使用你选择的铃声。"
            content.sound = tone.sound
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
            try await center.add(UNNotificationRequest(identifier: "vouser.settings.test", content: content, trigger: trigger))
            testMessage = "测试提醒已排入，将在约 2 秒后送达。"
            if tone != .silent && settings.soundSetting != .enabled {
                testMessage = "测试提醒已排入。系统通知声音当前未开启。"
            }
        } catch { testMessage = "测试提醒未能排入，请重试。" }
    }
}

private struct AppIconsPage: View {
    @Environment(\.scenePhase) private var phase
    @State private var selected = UIApplication.shared.alternateIconName
    @State private var changing = false
    @State private var error: String?

    private let options = [
        (name: "AppIcon", title: "默认", preview: "IconPreviewDefault"),
        (name: "VouserNight", title: "深夜", preview: "IconPreviewNight"),
        (name: "VouserGraphite", title: "石墨", preview: "IconPreviewGraphite")
    ]

    var body: some View {
        List {
            ForEach(options, id: \.name) { icon in
                let target: String? = icon.name == "AppIcon" ? nil : icon.name
                Button {
                    guard selected != target else { return }
                    changing = true
                    Task { @MainActor in
                        defer { changing = false }
                        let previous = selected
                        selected = target
                        do {
                            try await UIApplication.shared.setAlternateIconName(target)
                            selected = target
                            error = nil
                        } catch {
                            selected = previous
                            self.error = "未能更换图标，请返回设置后重试。"
                        }
                    }
                } label: {
                    HStack(spacing: 14) {
                        Image(icon.preview).resizable().scaledToFit().frame(width: 48, height: 48)
                            .clipShape(.rect(cornerRadius: 11))
                        Text(icon.title).foregroundStyle(.primary)
                        Spacer()
                        if selected == target { Image(systemName: "checkmark").accessibilityLabel("已选择") }
                    }
                }
                .disabled(changing || !UIApplication.shared.supportsAlternateIcons)
            }
            if let error { Text(error).foregroundStyle(.secondary) }
            if !UIApplication.shared.supportsAlternateIcons { Text("此设备暂不支持切换图标。") }
        }
        .navigationTitle("App 图标")
        .onChange(of: phase) { _, phase in
            if phase == .active { selected = UIApplication.shared.alternateIconName }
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
            locating = true
            manager.requestLocation()
        case .notDetermined:
            awaitingPermission = true
            authorize()
        default:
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
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        locating = false
        message = "暂时无法取得位置，请稍后重试。"
    }
}

private struct AccessSettingsPage: View {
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
            Button("打开 Vouser 系统设置", systemImage: "gear") { openSystemSettings() }
        }
        .navigationTitle("权限与网络")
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
