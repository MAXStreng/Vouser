import Combine
import CoreLocation
import Observation
import OSLog
import SwiftUI
import UIKit
import UserNotifications

private enum VouserVersion {
    static var label: String {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        let channel = bundle.object(forInfoDictionaryKey: "VouserReleaseChannel") as? String
        let release = [version, channel].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        return "\(release) (\(build))"
    }
}

struct AboutSettingsPage: View {
    @AppStorage("developerToolsUnlocked") private var unlocked = false
    @State private var presses = 0
    @State private var showingUnlock = false
    @State private var password = ""
    @State private var wrongPassword = false
    @State private var unavailable: String?

    var body: some View {
        Form {
            Section {
                VStack(spacing: 16) {
                    Image("VouserBrand")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 90, height: 90)
                        .clipShape(.rect(cornerRadius: 22))
                        .accessibilityLabel("Vouser")
                    Button {
                        countPress()
                    } label: {
                        Text(L("版本 \(VouserVersion.label)", "Version \(VouserVersion.label)"))
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Palette.ink)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 44)
                            .contentShape(.capsule)
                            .glassEffect(.regular.interactive(), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .sensoryFeedback(.impact(weight: .light), trigger: presses)
                    .accessibilityAction(named: Text("点击版本")) { countPress() }

                    if !unlocked && presses >= 5 && presses < 10 {
                        Text(L("再点击 \(10 - presses) 次解锁开发者模式", "Tap \(10 - presses) more times to unlock Developer Menu"))
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    }
                }
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                placeholder("联系我们", icon: "envelope")
                placeholder("反馈与帮助", icon: "questionmark.bubble")
                placeholder("访问官方网站", icon: "safari")
            }
            if unlocked {
                Section {
                    NavigationLink { DeveloperToolsPage() } label: { Label("开发者菜单", systemImage: "wrench.and.screwdriver") }
                    Button("锁定开发者菜单", systemImage: "lock") {
                        unlocked = false
                        presses = 0
                    }
                }
            }
        }
        .settingsPage("关于")
        .sheet(isPresented: $showingUnlock, onDismiss: resetUnlockForm) {
            NavigationStack {
                Form {
                    SecureField("解锁口令", text: $password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit(unlock)
                    if wrongPassword { Text("口令不正确。").foregroundStyle(Palette.danger) }
                }
                .settingsPage("解锁开发者菜单")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { showingUnlock = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("解锁", action: unlock).disabled(password.isEmpty)
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .alert("暂未开放", isPresented: Binding(
            get: { unavailable != nil }, set: { if !$0 { unavailable = nil } }
        )) {
            Button("好", role: .cancel) { unavailable = nil }
        } message: {
            Text(unavailable ?? "")
        }
    }

    private func placeholder(_ title: String, icon: String) -> some View {
        Button { unavailable = title } label: { Label(title, systemImage: icon) }
    }

    private func countPress() {
        guard !unlocked, !showingUnlock else { return }
        presses += 1
        if presses >= 10 {
            presses = 0
            showingUnlock = true
        }
    }

    private func unlock() {
        guard password == "derekbyran" else {
            wrongPassword = true
            return
        }
        unlocked = true
        showingUnlock = false
        DeveloperLog.shared.record("开发者工具", "开发者菜单已解锁")
    }

    private func resetUnlockForm() {
        password = ""
        wrongPassword = false
    }
}

@MainActor
@Observable
final class DeveloperLog {
    struct Event: Codable, Identifiable {
        let id: UUID
        let time: Date
        let area: String
        let message: String
    }

    static let shared = DeveloperLog()
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.albertmc.vouser", category: "Diagnostics")
    private let key = "vouserDeveloperLog"
    private let limit = 120
    private(set) var events: [Event] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let history = try? JSONDecoder().decode([Event].self, from: data) {
            events = Array(history.suffix(limit))
        }
    }

    // Messages describe operations and error codes, without including itinerary data or credentials.
    func record(_ area: String, _ message: String) {
        events.append(Event(id: UUID(), time: .now, area: area, message: message))
        if events.count > limit { events.removeFirst(events.count - limit) }
        if let data = try? JSONEncoder().encode(events) { UserDefaults.standard.set(data, forKey: key) }
        logger.info("[\(area, privacy: .public)] \(message, privacy: .public)")
    }

    func failure(_ area: String, _ action: String, _ error: Error) {
        let error = error as NSError
        record(area, "\(action)（\(error.domain) \(error.code)）")
    }

    func clear() {
        events.removeAll()
        UserDefaults.standard.removeObject(forKey: key)
    }
}

private struct DeveloperToolsPage: View {
    @Environment(TripStore.self) private var store
    @State private var log = DeveloperLog.shared
    @StateObject private var location = MapLocationAccess()
    @State private var showClear = false
    @State private var pendingTest = false
    @State private var locationStatus: String?

    var body: some View {
        Form {
            Section("功能测试") {
                TestReminderRows()
                Button("重新同步行程提醒", systemImage: "arrow.clockwise") {
                    DeveloperLog.shared.record("通知", "手动请求同步行程提醒")
                    store.syncNotifications()
                }
                Button(LocalizedStringKey(pendingTest ? "正在测试定位" : "测试定位"), systemImage: "location") {
                    pendingTest = true
                    locationStatus = nil
                    location.locate()
                }
                .disabled(pendingTest)
                if let locationStatus { Text(locationStatus).font(.footnote).foregroundStyle(.secondary) }
                NavigationLink {
                    MapProviderSettingsPage()
                } label: {
                    Label("地图服务验证", systemImage: "map")
                }
            }
            Section("当前状态") {
                LabeledContent("版本", value: VouserVersion.label)
                LabeledContent("系统", value: "iOS \(UIDevice.current.systemVersion)")
                LabeledContent("待送达行程提醒", value: "\(store.pendingReminderIDs.count)")
                LabeledContent("实时活动", value: store.live.isEnabled ? L("已允许", "Allowed") : L("已关闭", "Off"))
                LabeledContent("实时活动失败", value: "\(store.live.failedStopIDs.count)")
                LabeledContent("最近提醒同步", value: store.reminderSyncFailed ? L("有错误", "Failed") : L("暂无错误", "OK"))
            }
            Section {
                ShareLink(item: report) { Label("分享诊断报告", systemImage: "square.and.arrow.up") }
                Button("复制诊断报告", systemImage: "doc.on.doc") { UIPasteboard.general.string = report }
                if log.events.isEmpty {
                    Text("暂无日志").foregroundStyle(.secondary)
                }
                ForEach(log.events.reversed()) { event in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(event.message).font(.subheadline)
                        Text("\(event.area) · \(event.time.formatted(date: .abbreviated, time: .standard))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button("清除本机日志", systemImage: "trash", role: .destructive) { showClear = true }
                    .disabled(log.events.isEmpty)
            } header: {
                Text("运行日志")
            } footer: {
                Text("本机保留最近 120 条操作和错误记录。报告包含版本、系统、状态和错误代码。")
            }
        }
        .settingsPage("开发者菜单")
        .onReceive(location.$fix) { fix in
            if fix != nil && pendingTest {
                locationStatus = L("已成功取得定位。", "Location verified successfully.")
                pendingTest = false
            }
        }
        .onChange(of: location.message) { _, message in
            if let message {
                locationStatus = message
                pendingTest = false
                location.message = nil
            }
        }
        .alert("清除本机日志？", isPresented: $showClear) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) { log.clear() }
        }
    }

    private var report: String {
        let formatter = ISO8601DateFormatter()
        let summary = [
            "Vouser \(VouserVersion.label)",
            "生成于 \(formatter.string(from: .now))",
            "iOS \(UIDevice.current.systemVersion)",
            "行程提醒待送达 \(store.pendingReminderIDs.count)，同步状态 \(store.reminderSyncFailed ? "有错误" : "暂无错误")",
            "实时活动 \(store.live.isEnabled ? "已允许" : "已关闭")，失败 \(store.live.failedStopIDs.count)"
        ]
        let events = log.events.map { "\(formatter.string(from: $0.time)) [\($0.area)] \($0.message)" }
        return (summary + ["", "运行日志"] + events).joined(separator: "\n")
    }
}
