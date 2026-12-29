import Combine
import CoreLocation
import MapKit
import Observation
import OSLog
import SwiftUI
import UIKit
import UserNotifications

/// Non-persistent developer mode unlock state; automatically locks whenever the app closes or backgrounds.
@MainActor
@Observable
final class DeveloperModeSession {
    static let shared = DeveloperModeSession()
    private(set) var isUnlocked = false

    private init() {
        UserDefaults.standard.removeObject(forKey: "developerToolsUnlocked")
    }

    func unlock() {
        isUnlocked = true
        DeveloperLog.shared.record("开发者工具", "开发者菜单已解锁（应用关闭后将自动锁定）")
    }

    func lock() {
        guard isUnlocked else { return }
        isUnlocked = false
        DeveloperLog.shared.record("开发者工具", "开发者菜单已自动锁定")
    }
}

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
    @State private var devSession = DeveloperModeSession.shared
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

                    if !devSession.isUnlocked && presses >= 5 && presses < 10 {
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
            if devSession.isUnlocked {
                Section {
                    NavigationLink { DeveloperToolsPage() } label: { Label("开发者菜单", systemImage: "wrench.and.screwdriver") }
                    Button("锁定开发者菜单", systemImage: "lock") {
                        devSession.lock()
                        presses = 0
                    }
                }
            }
        }
        .settingsPage("关于")
        .sheet(isPresented: $showingUnlock, onDismiss: resetUnlockForm) {
            NavigationStack {
                Form {
                    Section {
                        FormInputField(
                            title: L("解锁口令", "Unlock Passcode"),
                            text: $password,
                            isSecure: true,
                            autocapitalization: .never,
                            disableAutocorrection: true,
                            errorText: wrongPassword ? L("口令不正确。", "Incorrect passcode.") : nil,
                            onSubmit: unlock
                        )
                    }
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
        guard !devSession.isUnlocked, !showingUnlock else { return }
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
        devSession.unlock()
        showingUnlock = false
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

    func clear(area: String) {
        events.removeAll { $0.area == area }
        if events.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(events) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

private struct DeveloperToolsPage: View {
    @Environment(TripStore.self) private var store
    @State private var log = DeveloperLog.shared
    @StateObject private var location = MapLocationAccess()
    @State private var showClear = false
    @State private var pendingTest = false
    @State private var locationStatus: String?
    @State private var liveTestRunning = false
    @State private var liveTestMessage: String?

    var body: some View {
        Form {
            Section("功能测试") {
                TestReminderRows()

                Button {
                    liveTestRunning = true
                    liveTestMessage = nil
                    Task {
                        let (_, msg) = await store.live.startSampleTestActivity()
                        liveTestMessage = msg
                        liveTestRunning = false
                    }
                } label: {
                    Label(liveTestRunning ? L("正在启动灵动岛测试…", "Starting Live Activity…") : L("灵动岛实时活动测试（示例数据）", "Test Dynamic Island Live Activity"),
                          systemImage: "sparkles.rectangle.stack")
                }
                .disabled(liveTestRunning)

                if store.live.isSampleTestRunning {
                    Button(role: .destructive) {
                        Task {
                            await store.live.stopSampleTestActivity()
                            liveTestMessage = L("已结束示例灵动岛实时活动。", "Stopped demo Live Activity.")
                        }
                    } label: {
                        Label("结束示例实时活动", systemImage: "stop.circle")
                    }
                }

                if let liveTestMessage {
                    Text(liveTestMessage)
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }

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
                    DeveloperMapVerificationPage()
                } label: {
                    Label("地图服务验证", systemImage: "map")
                }
                NavigationLink {
                    HereTransitKeyEditor()
                } label: {
                    LabeledContent {
                        let keys = MapProviderSettings.shared.keys
                        let sources = MapProviderSettings.shared.effectiveSources
                        if !keys.hereTransit.trimmed.isEmpty {
                            Text(L("自定义密钥", "Custom Key"))
                                .foregroundStyle(Palette.success)
                        } else if VouserAccountStore.shared.isMember && sources.vouserGlobalRoute {
                            Text(L("Vouser 配置", "Vouser Config"))
                                .foregroundStyle(Palette.success)
                        } else {
                            Text(L("未配置", "Not Set"))
                                .foregroundStyle(Palette.muted)
                        }
                    } label: {
                        Label("海外精准公共交通", systemImage: "tram.fill")
                    }
                }
            }
            Section("当前状态") {
                LabeledContent("版本", value: VouserVersion.label)
                LabeledContent("系统", value: "iOS \(UIDevice.current.systemVersion)")
                LabeledContent("待送达行程提醒", value: "\(store.pendingReminderIDs.count)")
                LabeledContent("实时活动", value: store.live.isEnabled ? L("已允许", "Allowed") : L("已关闭", "Off"))
                LabeledContent("实时活动失败", value: "\(store.live.failedStopIDs.count)")
                LabeledContent("最近提醒同步", value: store.reminderSyncFailed ? L("有错误", "Failed") : L("暂无错误", "OK"))
                LabeledContent("AI 日志", value: "\(log.events.filter { $0.area == "Vouser AI" }.count) 条")
            }
            Section("AI 诊断") {
                NavigationLink {
                    DeveloperAILogPage()
                } label: {
                    HStack {
                        Label("AI 日志", systemImage: "sparkles.rectangle.stack")
                        Spacer()
                        Text("\(log.events.filter { $0.area == "Vouser AI" }.count)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section("运行日志") {
                TerminalLogConsole(events: log.events)
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    .listRowBackground(Color.clear)
                ShareLink(item: report) { Label("分享诊断报告", systemImage: "square.and.arrow.up") }
                Button("复制诊断报告", systemImage: "doc.on.doc") { UIPasteboard.general.string = report }
                Button("清除本机日志", systemImage: "trash", role: .destructive) { showClear = true }
                    .disabled(log.events.isEmpty)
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

// MARK: - AI Log Page

private struct DeveloperAILogPage: View {
    @State private var log = DeveloperLog.shared
    @State private var showClear = false

    private var aiEvents: [DeveloperLog.Event] {
        log.events.filter { $0.area == "Vouser AI" }
    }

    private var report: String {
        let formatter = ISO8601DateFormatter()
        let header = [
            "Vouser \(VouserVersion.label) · AI 日志",
            "生成于 \(formatter.string(from: .now))",
            "iOS \(UIDevice.current.systemVersion)",
            "条数 \(aiEvents.count)"
        ]
        let lines = aiEvents.map { "\(formatter.string(from: $0.time)) [\($0.area)] \($0.message)" }
        return (header + [""] + (lines.isEmpty ? ["暂无 AI 日志"] : lines)).joined(separator: "\n")
    }

    var body: some View {
        Form {
            Section("Vouser AI 日志（已脱敏）") {
                TerminalLogConsole(events: aiEvents)
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    .listRowBackground(Color.clear)
                ShareLink(item: report) { Label("分享 AI 日志", systemImage: "square.and.arrow.up") }
                Button("复制 AI 日志", systemImage: "doc.on.doc") { UIPasteboard.general.string = report }
                Button("清除 AI 日志", systemImage: "trash", role: .destructive) { showClear = true }
                    .disabled(aiEvents.isEmpty)
            }
        }
        .settingsPage("AI 日志")
        .alert("清除 AI 日志？", isPresented: $showClear) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) { log.clear(area: "Vouser AI") }
        }
    }
}

// MARK: - Terminal-Style Log Console

private struct TerminalLogConsole: View {
    let events: [DeveloperLog.Event]

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(Palette.danger).frame(width: 8, height: 8)
                Circle().fill(Palette.amber).frame(width: 8, height: 8)
                Circle().fill(Palette.success).frame(width: 8, height: 8)
                Text("vouser-diagnostics.log")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.leading, 4)
                Spacer()
                Text("\(events.count)/120")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.88))

            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 5) {
                    if events.isEmpty {
                        Text("$ waiting for events...")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                    } else {
                        ForEach(events.reversed()) { event in
                            HStack(alignment: .top, spacing: 6) {
                                Text("[\(Self.timeFormatter.string(from: event.time))]")
                                    .foregroundStyle(Palette.aqua)
                                Text("[\(event.area)]")
                                    .foregroundStyle(Palette.amber)
                                Text(event.message)
                                    .foregroundStyle(.white.opacity(0.92))
                            }
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 240)
            .background(Color.black.opacity(0.94))
        }
        .clipShape(.rect(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Palette.edge, lineWidth: 0.8)
        }
    }
}

// MARK: - Read-Only Developer Map Verification Page

private struct DeveloperMapCheckResult: Identifiable {
    let id: String
    let title: String
    let detail: String
    let reachable: Bool
    let statusText: String
}

private struct DeveloperMapVerificationPage: View {
    @State private var settings = MapProviderSettings.shared
    @State private var account = VouserAccountStore.shared
    @State private var testing = false
    @State private var results: [DeveloperMapCheckResult] = []
    @State private var lastCheckedAt: Date?

    private var effectiveSources: MapSourceOptions {
        settings.effectiveSources
    }

    var body: some View {
        let _ = LanguageManager.shared.current
        Form {
            Section("当前生效配置") {
                LabeledContent("会员权限") {
                    Text(account.isMember ? L("Vouser Pro", "Vouser Pro") : L("免费版", "Free"))
                        .foregroundStyle(account.isMember ? Palette.success : Palette.muted)
                }
                LabeledContent("中国大陆底图", value: enabledLabel(region: .mainland, capability: .baseMap))
                LabeledContent("中国大陆路线", value: enabledLabel(region: .mainland, capability: .route))
                LabeledContent("全球底图", value: enabledLabel(region: .global, capability: .baseMap))
                LabeledContent("全球路线", value: enabledLabel(region: .global, capability: .route))
                LabeledContent("海外 HERE 公交") {
                    if !settings.keys.hereTransit.trimmed.isEmpty {
                        Text("自定义密钥").foregroundStyle(Palette.success)
                    } else if account.isMember && effectiveSources.vouserGlobalRoute {
                        Text("Vouser 配置").foregroundStyle(Palette.success)
                    } else {
                        Text("未配置").foregroundStyle(Palette.muted)
                    }
                }
            }

            Section("连通性验证") {
                Button {
                    Task { await runAllChecks() }
                } label: {
                    HStack {
                        Label(testing ? L("正在验证当前配置…", "Verifying…") : L("验证当前配置连通性", "Verify Connectivity"),
                              systemImage: "network")
                        Spacer()
                        if testing { ProgressView() }
                    }
                }
                .disabled(testing)

                if let lastCheckedAt {
                    LabeledContent("上次检测", value: lastCheckedAt.formatted(date: .omitted, time: .standard))
                }

                ForEach(results) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Image(systemName: item.reachable ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                .foregroundStyle(item.reachable ? Palette.success : Palette.danger)
                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.ink)
                            Spacer()
                            Text(item.reachable ? L("可联通", "Reachable") : L("异常", "Error"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(item.reachable ? Palette.success : Palette.danger)
                        }
                        Text(item.detail)
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                        Text(item.statusText)
                            .font(.caption2.monospaced())
                            .foregroundStyle(item.reachable ? Palette.success : Palette.danger)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .settingsPage("地图服务验证")
        .task {
            if results.isEmpty {
                await runAllChecks()
            }
        }
    }

    private func enabledLabel(region: MapRegion, capability: MapCapability) -> String {
        let names = MapSourceCatalog.enabledNames(region: region, capability: capability, sources: effectiveSources)
        return names.isEmpty ? L("Apple 地图", "Apple Maps") : names.joined(separator: L("、", ", "))
    }

    private func runAllChecks() async {
        guard !testing else { return }
        testing = true
        defer {
            testing = false
            lastCheckedAt = .now
        }
        var items: [DeveloperMapCheckResult] = []
        let sources = effectiveSources
        let keys = settings.keys
        let consent = settings.amapConsent

        // 1. Apple Maps MKLocalSearch connectivity probe
        let appleStatus = await probeAppleMaps()
        items.append(appleStatus)

        // 2. If member and commercial / Vouser sources active, verify each configured service
        if account.isMember {
            if sources.vouserMainlandRoute {
                let vouserKeys = keys.applying(MapCommercialSource(provider: .amap, usesVouserKeys: true))
                let report = await MapAvailabilityTester.shared.test(provider: .mainlandAmap, capability: .route, keys: vouserKeys, consent: consent)
                items.append(makeItem(id: "vouser-mainland-route", title: "Vouser 配置 · 中国大陆路线", report: report))
            }
            if sources.vouserGlobalRoute {
                let vouserKeys = keys.applying(MapCommercialSource(provider: .tomTom, usesVouserKeys: true))
                let report = await MapAvailabilityTester.shared.test(provider: .tomTom, capability: .route, keys: vouserKeys, consent: consent)
                items.append(makeItem(id: "vouser-global-route", title: "Vouser 配置 · 全球路线", report: report))

                let hereKey = keys.resolvedHereTransit(useVouserConfig: true)
                items.append(await probeHereTransit(apiKey: hereKey))
            }
            if sources.mainlandAmapRoute {
                let report = await MapAvailabilityTester.shared.test(provider: .mainlandAmap, capability: .route, keys: keys, consent: consent)
                items.append(makeItem(id: "custom-amap-route", title: "高德地图 · 中国大陆路线", report: report))
            }
            if sources.mainlandAmapMap {
                let report = await MapAvailabilityTester.shared.test(provider: .mainlandAmap, capability: .baseMap, keys: keys, consent: consent)
                items.append(makeItem(id: "custom-amap-map", title: "高德地图 · 中国大陆底图", report: report))
            }
            if sources.globalTomTomRoute {
                let report = await MapAvailabilityTester.shared.test(provider: .tomTom, capability: .route, keys: keys, consent: consent)
                items.append(makeItem(id: "custom-tomtom-route", title: "TomTom · 全球路线", report: report))
            }
            if sources.globalAmapRoute {
                let report = await MapAvailabilityTester.shared.test(provider: .globalAmap, capability: .route, keys: keys, consent: consent)
                items.append(makeItem(id: "custom-gamap-route", title: "Amap · 全球路线", report: report))
            }
        }

        results = items
        let okCount = items.filter(\.reachable).count
        DeveloperLog.shared.record("地图", "只读连通性验证完成：\(okCount)/\(items.count) 通过")
    }

    private func makeItem(id: String, title: String, report: MapAvailabilityReport) -> DeveloperMapCheckResult {
        let stepSummary = report.steps.map { "\($0.title): \($0.detail)" }.joined(separator: " | ")
        return DeveloperMapCheckResult(
            id: id,
            title: title,
            detail: report.summary,
            reachable: report.success,
            statusText: stepSummary.isEmpty ? report.summary : stepSummary
        )
    }

    private func probeAppleMaps() async -> DeveloperMapCheckResult {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = "Tokyo Station"
        request.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 35.681236, longitude: 139.767125),
            latitudinalMeters: 5000,
            longitudinalMeters: 5000
        )
        do {
            let response = try await MKLocalSearch(request: request).start()
            let count = response.mapItems.count
            return DeveloperMapCheckResult(
                id: "apple-maps",
                title: "Apple 地图 · 底图 / 搜索 / 路线",
                detail: L("系统原生地图服务正常响应", "Native MapKit service responded"),
                reachable: count > 0,
                statusText: "MKLocalSearch OK (\(count) items)"
            )
        } catch {
            let ns = error as NSError
            return DeveloperMapCheckResult(
                id: "apple-maps",
                title: "Apple 地图 · 底图 / 搜索 / 路线",
                detail: L("Apple 地图搜索请求失败", "Apple Maps probe failed"),
                reachable: false,
                statusText: "\(ns.domain) (\(ns.code)): \(ns.localizedDescription)"
            )
        }
    }

    private func probeHereTransit(apiKey: String) async -> DeveloperMapCheckResult {
        guard !apiKey.isEmpty else {
            return DeveloperMapCheckResult(
                id: "here-transit",
                title: "HERE 公交路线",
                detail: L("未配置可用密钥", "No key configured"),
                reachable: false,
                statusText: "Missing API Key"
            )
        }
        let queryItems = [
            URLQueryItem(name: "origin", value: "35.681236,139.767125"),
            URLQueryItem(name: "destination", value: "35.658581,139.745433"),
            URLQueryItem(name: "return", value: "travelSummary"),
            URLQueryItem(name: "apiKey", value: apiKey)
        ]
        guard let req = VouserMapProxy.buildRequest(
            host: "transit.router.hereapi.com",
            path: "/v8/routes",
            items: queryItems,
            token: account.sessionToken
        ) else {
            return DeveloperMapCheckResult(id: "here-transit", title: "HERE 公交路线", detail: "URL 错误", reachable: false, statusText: "Invalid URL")
        }
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (200..<300).contains(code) {
                return DeveloperMapCheckResult(
                    id: "here-transit",
                    title: "HERE 公交路线",
                    detail: L("海外精准公交接口连接正常", "HERE Transit API reachable"),
                    reachable: true,
                    statusText: "HTTP \(code) OK (\(data.count) bytes)"
                )
            }
            let snippet = String(data: data.prefix(120), encoding: .utf8) ?? ""
            return DeveloperMapCheckResult(
                id: "here-transit",
                title: "HERE 公交路线",
                detail: L("HERE 接口返回异常状态", "HERE Transit API error"),
                reachable: false,
                statusText: "HTTP \(code): \(snippet)"
            )
        } catch {
            let ns = error as NSError
            return DeveloperMapCheckResult(
                id: "here-transit",
                title: "HERE 公交路线",
                detail: L("无法连接到 HERE 公交服务", "Connection failed"),
                reachable: false,
                statusText: "\(ns.domain) (\(ns.code)): \(ns.localizedDescription)"
            )
        }
    }
}
