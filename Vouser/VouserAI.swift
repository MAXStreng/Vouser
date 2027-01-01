import CoreLocation
import CryptoKit
import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

private extension AIMemberProxy {
    @MainActor static var current: Self {
        Self(server: VouserServerConfig.baseURL, token: VouserAccountStore.shared.sessionToken,
             build: VouserServerConfig.currentBuild)
    }
}

struct AISettingsPage: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("vouserAIUseMember") private var useMember = false
    @AppStorage("vouserAIUseMemberUserDisabled") private var userDisabledMemberAI = false
    @State private var provider = AIProvider.load()
    @State private var status: AIMemberProxy.Status?
    @State private var account = VouserAccountStore.shared
    @State private var error: String?
    @State private var testResult: (ok: Bool, text: String)?
    @State private var testing = false
    @State private var fetchingModels = false
    @State private var fetchedModels: [String] = []
    @State private var clear = false
    @State private var membership = false

    private var memberStatusText: String {
        guard account.isMember else { return L("会员专享", "Pro only") }
        if let status, status.enabled {
            return L("已开通 · 剩余 \(status.remaining)/\(status.daily_limit)",
                     "Active · \(status.remaining)/\(status.daily_limit) left")
        }
        return L("已开通", "Active")
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    Label("Vouser Pro", systemImage: "sparkles")
                    Spacer()
                    Text(memberStatusText)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if account.isMember || useMember {
                    Toggle(L("使用 Vouser 配置", "Use Vouser provider"), isOn: Binding(
                        get: { useMember },
                        set: { enabled in
                            useMember = enabled
                            userDisabledMemberAI = !enabled
                            testResult = nil
                            error = nil
                        }
                    ))
                    Button {
                        testMemberConnection()
                    } label: {
                        HStack {
                            Label(L("测试连接", "Test connection"), systemImage: "bolt.horizontal.circle")
                            Spacer()
                            if testing { ProgressView() }
                        }
                    }
                    .disabled(testing || !useMember)
                }
                if !account.isMember { Button(L("了解会员", "Explore Pro")) { membership = true } }
            } header: { Text(L("Vouser 配置", "Vouser provider")) }
            if !useMember {
                Section {
                    Picker(L("接口格式", "API"), selection: $provider.api) {
                        Text("Chat Completions").tag(AIProvider.API.chat)
                        Text("Responses").tag(AIProvider.API.responses)
                    }
                    FormInputField(title: L("接口地址", "Base URL"), hint: "https://…/v1", text: $provider.base,
                                   keyboard: .URL, autocapitalization: .never, disableAutocorrection: true)
                    FormInputField(title: L("模型", "Model"), hint: "Model ID", text: $provider.model,
                                   autocapitalization: .never, disableAutocorrection: true)
                    FormInputField(title: "API Key", text: $provider.key, isSecure: true,
                                   autocapitalization: .never, disableAutocorrection: true)
                    Button {
                        loadModels()
                    } label: {
                        HStack {
                            Label(L("拉取模型", "Fetch models"), systemImage: "square.stack.3d.down.right")
                            Spacer()
                            if fetchingModels { ProgressView() }
                        }
                    }
                    .disabled(fetchingModels || provider.modelsEndpoint == nil || provider.key.trimmed.isEmpty)
                    if !fetchedModels.isEmpty {
                        Picker(L("选择模型", "Choose model"), selection: $provider.model) {
                            ForEach(fetchedModels, id: \.self) { id in
                                Text(id).tag(id)
                            }
                        }
                    }
                    Button {
                        testCustomConnection()
                    } label: {
                        HStack {
                            Label(L("测试连接", "Test connection"), systemImage: "bolt.horizontal.circle")
                            Spacer()
                            if testing { ProgressView() }
                        }
                    }
                    .disabled(testing || !provider.ready)
                } header: { Text(L("自定义提供商", "Custom provider")) }
                Button(L("清除配置", "Clear configuration"), role: .destructive) { clear = true }
            }
            if let testResult {
                Label(testResult.text, systemImage: testResult.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(testResult.ok ? Palette.success : Palette.danger)
            }
            if let error { Text(error).font(.footnote).foregroundStyle(Palette.danger) }
        }
        .settingsPage("Vouser AI")
        .onAppear {
            if account.isMember && !userDisabledMemberAI && !useMember {
                useMember = true
            }
        }
        .task(id: useMember) {
            error = nil
            testResult = nil
            guard useMember else { return }
            do { status = try await AIMemberProxy.current.status() }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
        .onChange(of: provider.base) { old, new in
            if old.trimmed != new.trimmed {
                provider.key = ""
                fetchedModels = []
                testResult = nil
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if useMember {
                    Button(L("完成", "Done")) { dismiss() }
                } else {
                    Button(L("保存", "Save")) { save(provider) }.disabled(!provider.ready)
                }
            }
        }
        .confirmationDialog(L("删除本机 AI 配置和密钥？", "Clear local AI settings and key?"), isPresented: $clear) {
            Button(L("删除", "Delete"), role: .destructive) {
                fetchedModels = []
                testResult = nil
                save(AIProvider())
            }
        }
        .sheet(isPresented: $membership) { MembershipPromoSheet() }
    }

    private func testMemberConnection() {
        testing = true
        testResult = nil
        error = nil
        Task {
            defer { testing = false }
            let started = ContinuousClock.now
            do {
                let s = try await AIMemberProxy.current.status()
                status = s
                let elapsed = started.duration(to: .now)
                let ms = max(1, Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000))
                DeveloperLog.shared.record("Vouser AI", "会员测试连接 enabled=\(s.enabled) latency=\(ms)ms")
                testResult = (s.enabled, s.enabled
                    ? L("连接正常 · \(ms) ms", "Connected · \(ms) ms")
                    : L("会员 AI 暂未开启", "Pro AI is disabled"))
            } catch {
                DeveloperLog.shared.failure("Vouser AI", "会员测试连接失败", error)
                testResult = (false, error.localizedDescription)
            }
        }
    }

    private func testCustomConnection() {
        testing = true
        testResult = nil
        error = nil
        let snapshot = provider
        Task {
            defer { testing = false }
            do {
                let ms = try await snapshot.testConnection()
                DeveloperLog.shared.record("Vouser AI", "自定义提供商测试连接成功 latency=\(ms)ms")
                testResult = (true, L("连接成功 · \(ms) ms", "Connected · \(ms) ms"))
            } catch {
                DeveloperLog.shared.failure("Vouser AI", "自定义提供商测试连接失败", error)
                testResult = (false, error.localizedDescription)
            }
        }
    }

    private func loadModels() {
        fetchingModels = true
        error = nil
        testResult = nil
        let snapshot = provider
        Task {
            defer { fetchingModels = false }
            do {
                let ids = try await snapshot.fetchModels()
                fetchedModels = ids
                if provider.model.trimmed.isEmpty, let first = ids.first {
                    provider.model = first
                }
                DeveloperLog.shared.record("Vouser AI", "自定义提供商拉取模型成功 count=\(ids.count)")
                testResult = (true, L("已拉取 \(ids.count) 个模型", "Fetched \(ids.count) models"))
            } catch {
                DeveloperLog.shared.failure("Vouser AI", "自定义提供商拉取模型失败", error)
                testResult = (false, error.localizedDescription)
            }
        }
    }

    private func save(_ value: AIProvider) {
        do { try value.save(); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}

struct VouserAIPage: View {
    let current: Trip?
    let saved: (Trip) -> Void
    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("vouserAIUseMember") private var useMember = false
    @State private var provider = AIProvider.load()
    @State private var status: AIMemberProxy.Status?
    @State private var messages: [AIMessage] = []
    @State private var draft = ""
    @State private var search = false
    @State private var attachment: AIFile?
    @State private var reviewing = false
    @State private var importing = false
    @State private var isDropTargeted = false
    @State private var photo: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var cameraIssue: CameraPermission.Issue?
    @StateObject private var locator = MapLocationAccess()
    @State private var requestingLocation = false
    @State private var currentLocationText: String?
    @State private var settings = false
    @State private var membership = false
    @State private var work: Task<Void, Never>?
    @State private var error: String?
    @FocusState private var typing: Bool

    @AppStorage("profileAvatar") private var avatar = Data()
    @AppStorage("profileName") private var name = ""
    @State private var chats: [AIConversation] = []
    @State private var active = UUID()
    @State private var loadedScope = ""
    @State private var failedSave = false
    @State private var sidebar = false
    @State private var photos = false
    @State private var deleteChat: UUID?
    @State private var deleteMessage: UUID?
    @State private var tripID: UUID?
    @State private var progress = AIWorkProgress()
    @State private var closing = false
    @State private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private var displayName: String {
        let account = VouserAccountStore.shared.currentUser?.username.trimmed ?? ""
        return account.isEmpty ? (name.trimmed.isEmpty ? L("游客", "Guest") : name.trimmed) : account
    }

    private var scope: String {
        let source = useMember ? "member" : "custom:" + provider.base.trimmed + ":" + provider.api.rawValue
        let key = VouserAccountStore.shared.uid + "|" + source
        return SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func archive(_ key: String) throws -> URL {
        var folder = URL.applicationSupportDirectory.appending(path: "AIChats", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        return folder.appending(path: key + ".json")
    }

    private func restore() {
        guard loadedScope != scope else { return }
        work?.cancel()
        work = nil
        chats = []
        loadedScope = ""
        reset()
        do {
            let url = try archive(scope)
            if FileManager.default.fileExists(atPath: url.path) {
                chats = try JSONDecoder().decode([AIConversation].self, from: Data(contentsOf: url))
            }
            loadedScope = scope
            failedSave = false
            let last = UserDefaults.standard.string(forKey: "recentAI." + scope)
            if let chat = chats.first(where: { $0.id.uuidString == last }) ?? chats.first { open(chat) }
        } catch {
            failedSave = true
            self.error = L("无法读取本机对话，已保留原文件。", "Cannot read local chats. Original file preserved.")
        }
    }

    private func persist() {
        guard loadedScope == scope else { return }
        do {
            try JSONEncoder().encode(chats).write(to: archive(scope), options: [.atomic, .completeFileProtection])
            failedSave = false
        } catch { failedSave = true }
    }

    private func record() {
        chats.removeAll { $0.id == active }
        if !messages.isEmpty {
            chats.insert(AIConversation(id: active, messages: messages), at: 0)
            UserDefaults.standard.set(active.uuidString, forKey: "recentAI." + scope)
        }
        persist()
    }

    private func open(_ chat: AIConversation) {
        withAnimation(motion) {
            reset(animated: false)
            active = chat.id
            UserDefaults.standard.set(active.uuidString, forKey: "recentAI." + scope)
            messages = chat.messages
        }
    }

    private func closeAssistant() {
        savePendingJob(nil)
        work?.cancel()
        endBackgroundExecution()
        if reduceMotion {
            dismiss()
            return
        }
        withAnimation(.easeOut(duration: 0.2)) {
            sidebar = false
            closing = true
        }
        Task {
            try? await Task.sleep(for: .milliseconds(160))
            await MainActor.run { dismiss() }
        }
    }

    private var selectedTrip: Trip? { tripID.flatMap { store.trip($0) } }
    private var currentMarkdownURL: URL? {
        AIConversation(id: active, messages: messages).markdownFileURL(name: displayName)
    }
    private var motion: Animation? { reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86) }
    private var panelTransition: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .move(edge: .leading).combined(with: .opacity),
            removal: .move(edge: .leading).combined(with: .opacity)
        )
    }

    private static let supportedFileTypes: [UTType] = {
        var types: [UTType] = [
            .pdf,
            .image,
            .jpeg,
            .png,
            .heic,
            .webP,
            .plainText,
            .utf8PlainText,
            .text,
            .rtf,
            .json,
            .commaSeparatedText,
            .html,
            .xml
        ]
        if let md = UTType(filenameExtension: "md") {
            types.append(md)
        }
        return types
    }()

    var body: some View {
        ZStack(alignment: .leading) {
            NavigationStack {
                timeline
                    .safeAreaInset(edge: .bottom) { composer }
                    .background { TravelBackground() }
                    .navigationTitle("Vouser AI")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItemGroup(placement: .topBarLeading) {
                            Button(L("关闭", "Close"), systemImage: "xmark") { closeAssistant() }
                            Button(L("对话记录", "Chats"), systemImage: "sidebar.left") {
                                typing = false
                                withAnimation(motion) { sidebar = true }
                            }.disabled(work != nil)
                        }
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            if !messages.isEmpty, let mdURL = currentMarkdownURL {
                                ShareLink(item: mdURL) {
                                    Image(systemName: "square.and.arrow.up")
                                }
                                .accessibilityLabel(L("导出 Markdown", "Export Markdown"))
                                .disabled(work != nil)
                            }
                            Button(L("新对话", "New chat"), systemImage: "square.and.pencil") { reset() }
                                .disabled(work != nil)
                            Button(L("设置", "Settings"), systemImage: "gearshape") { settings = true }.disabled(work != nil)
                        }
                    }
                    .navigationDestination(isPresented: $settings) { AISettingsPage() }
            }
            .scaleEffect(sidebar && !reduceMotion ? 0.96 : 1)
            .opacity(closing ? 0 : 1)
            .scaleEffect(closing && !reduceMotion ? 0.97 : 1)
            .accessibilityHidden(sidebar)
            if sidebar {
                Color.black.opacity(0.24).ignoresSafeArea().onTapGesture { withAnimation(motion) { sidebar = false } }
                    .transition(.opacity)
                historyPanel
                    .shadow(color: .black.opacity(0.14), radius: 24, x: 6, y: 0)
                    .transition(panelTransition)
            }
        }
        .animation(motion, value: sidebar)
        .animation(motion, value: error != nil)
        .animation(motion, value: attachment?.name)
        .animation(motion, value: selectedTrip?.id)
        .animation(motion, value: currentLocationText)
        .animation(motion, value: search)
        .animation(motion, value: work != nil)
        .nativeCameraCapture(isPresented: $showingCamera, issue: $cameraIssue) { image in
            guard let data = image.jpegData(compressionQuality: 0.85) else {
                withAnimation(motion) { self.error = L("无法读取拍摄的照片。", "Could not read captured photo.") }
                return
            }
            read { try await AIFile.extract(data, type: .image, name: L("拍摄照片", "Captured Photo")) }
        }
        .onChange(of: locator.fix) { _, location in
            guard requestingLocation, let location else { return }
            requestingLocation = false
            let coordText = String(format: "%.4f, %.4f", location.coordinate.latitude, location.coordinate.longitude)
            Task { @MainActor in
                var label = coordText
                if let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first {
                    let parts = [placemark.administrativeArea, placemark.locality, placemark.subLocality, placemark.name]
                        .compactMap { $0?.trimmed }.filter { !$0.isEmpty }
                    var unique: [String] = []
                    for part in parts where !unique.contains(part) { unique.append(part) }
                    if !unique.isEmpty {
                        label = unique.joined(separator: " ") + " (\(coordText))"
                    }
                }
                withAnimation(motion) { currentLocationText = label }
            }
        }
        .onChange(of: locator.message) { _, msg in
            if requestingLocation, let msg, !msg.isEmpty {
                requestingLocation = false
                withAnimation(motion) { self.error = msg }
            }
        }
        .onChange(of: scope, initial: true) { restore() }
        .onChange(of: settings) { if !settings { provider = AIProvider.load() } }
        .photosPicker(isPresented: $photos, selection: $photo, matching: .images)
        .alert(L("删除这段对话？", "Delete conversation?"), isPresented: Binding(
            get: { deleteChat != nil }, set: { if !$0 { deleteChat = nil } })) {
            Button(L("删除", "Delete"), role: .destructive) {
                chats.removeAll { $0.id == deleteChat }
                if active == deleteChat { reset() }
                persist()
            }
            Button(L("取消", "Cancel"), role: .cancel) {}
        }
        .alert(L("删除这条消息？", "Delete message?"), isPresented: Binding(
            get: { deleteMessage != nil }, set: { if !$0 { deleteMessage = nil } })) {
            Button(L("删除", "Delete"), role: .destructive) {
                withAnimation(motion) { messages.removeAll { $0.id == deleteMessage } }
                record()
            }
            Button(L("取消", "Cancel"), role: .cancel) {}
        }
        .sheet(isPresented: $importing) {
            NativeDocumentPicker(contentTypes: [.item]) { url in
                importing = false
                read { try await AIFile.read(url) }
            } onCancel: {
                importing = false
            }
            .ignoresSafeArea()
        }
        .onDrop(of: DropFileLoader.acceptedTypes, isTargeted: $isDropTargeted) { providers in
            DropFileLoader.load(
                providers,
                onFile: { copyURL, displayName in
                    read {
                        defer { try? FileManager.default.removeItem(at: copyURL) }
                        return try await AIFile.read(copyURL, displayName: displayName)
                    }
                },
                onImage: { image in
                    guard let data = image.jpegData(compressionQuality: 0.85) else {
                        withAnimation(motion) { self.error = L("无法读取拖入的图片。", "Could not read dropped image.") }
                        return
                    }
                    read { try await AIFile.extract(data, type: .image, name: L("拖入图片", "Dropped Image") + ".jpg") }
                },
                onError: { message in
                    DeveloperLog.shared.record("Vouser AI", "拖拽文件失败: \(message)")
                    withAnimation(motion) { self.error = message }
                }
            )
        }
        .onChange(of: photo) {
            guard let photo else { return }
            self.photo = nil
            read {
                guard let data = try await photo.loadTransferable(type: Data.self) else {
                    throw AIProblem(L("无法读取照片。", "Could not read photo."))
                }
                return try await AIFile.extract(data, type: .image, name: L("相册图片", "Photo"))
            }
        }
        .sheet(isPresented: $reviewing) { fileReview }
        .sheet(isPresented: $membership) { MembershipPromoSheet() }
        .onChange(of: useMember) { status = nil }
        .task(id: useMember && !settings) { await refreshQuota() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, work != nil {
                beginBackgroundExecution()
            } else if phase == .active {
                endBackgroundExecution()
                resumePendingMemberJobIfNeeded()
            }
        }
        .onAppear {
            resumePendingMemberJobIfNeeded()
        }
    }

    private struct PendingMemberJob: Codable {
        let requestID: String
        let conversationID: UUID
        let question: String
        let search: Bool
        let document: Bool
        let itinerary: Bool
        let planning: Bool
        let started: Date
    }

    private var pendingJobKey: String { "pendingAI." + scope }

    private func savePendingJob(_ job: PendingMemberJob?) {
        if let job, let data = try? JSONEncoder().encode(job) {
            UserDefaults.standard.set(data, forKey: pendingJobKey)
        } else {
            UserDefaults.standard.removeObject(forKey: pendingJobKey)
        }
    }

    private func loadPendingJob() -> PendingMemberJob? {
        guard let data = UserDefaults.standard.data(forKey: pendingJobKey) else { return nil }
        return try? JSONDecoder().decode(PendingMemberJob.self, from: data)
    }

    private func beginBackgroundExecution() {
        guard backgroundTaskID == .invalid else { return }
        DeveloperLog.shared.record("Vouser AI", "进入后台，申请继续执行时间")
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "VouserAI") {
            // System is about to suspend the app: end the task cleanly without clearing PendingMemberJob
            // so returning to the foreground seamlessly resumes polling the same request_id.
            Task { @MainActor in
                DeveloperLog.shared.record("Vouser AI", "系统即将挂起，保留 pending 任务等待回前台续接")
                endBackgroundExecution()
            }
        }
    }

    private func endBackgroundExecution() {
        guard backgroundTaskID != .invalid else { return }
        let id = backgroundTaskID
        backgroundTaskID = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    private func resumePendingMemberJobIfNeeded() {
        guard work == nil, loadedScope == scope, useMember,
              let job = loadPendingJob() else { return }
        // Server keeps completed jobs in memory for ~90s; don't infinitely retry very old entries.
        guard Date().timeIntervalSince(job.started) < 360 else {
            savePendingJob(nil)
            return
        }
        if job.conversationID != active {
            if let chat = chats.first(where: { $0.id == job.conversationID }) {
                open(chat)
            } else {
                savePendingJob(nil)
                return
            }
        }
        let proxy = AIMemberProxy.current
        let thread = active
        var stepTitles = [L("理解", "Understand"), L("审核", "Review")]
        if job.search { stepTitles.append(L("检索", "Search")) }
        stepTitles.append(L("生成", "Generate"))
        if job.planning { stepTitles.append(L("定位", "Locate")) }

        DeveloperLog.shared.record("Vouser AI", "回到前台续接 id=\(String(job.requestID.prefix(8))) search=\(job.search) planning=\(job.planning)")
        progress = AIWorkProgress(
            started: job.started,
            stage: L("正在取回后台生成的答复", "Resuming background reply"),
            detail: L("已自动续接原任务（不会重复扣额度）", "Reconnecting without double charging"),
            stepIndex: max(0, stepTitles.firstIndex(of: L("生成", "Generate")) ?? 0),
            steps: stepTitles
        )
        beginBackgroundExecution()
        work = Task {
            defer {
                if thread == active {
                    withAnimation(motion) { work = nil }
                }
                endBackgroundExecution()
            }
            do {
                let generateIndex = max(0, stepTitles.firstIndex(of: L("生成", "Generate")) ?? (stepTitles.count - 1))
                let locateIndex = stepTitles.firstIndex(of: L("定位", "Locate"))
                var reply = try await proxy.resume(
                    requestID: job.requestID,
                    search: job.search,
                    planning: job.planning
                ) { stage, detail in
                    Task { @MainActor in
                        guard thread == active else { return }
                        withAnimation(motion) {
                            progress.stage = stage
                            progress.detail = detail
                            progress.stepIndex = max(progress.stepIndex, generateIndex)
                        }
                    }
                }
                try Task.checkCancellation()
                guard thread == active else { return }
                savePendingJob(nil)
                if let trip = reply.trip, AIPlaceResolver.needsResolution(trip) {
                    withAnimation(motion) {
                        if let locateIndex { progress.stepIndex = locateIndex }
                        progress.completed = 0
                        progress.total = max(1, trip.stops.count)
                        progress.stage = L("正在定位行程地点", "Locating trip places")
                        progress.detail = trip.destination
                    }
                    reply.trip = await AIPlaceResolver.resolve(trip) { done, total, name in
                        guard thread == active else { return }
                        withAnimation(motion) {
                            progress.completed = done
                            progress.total = total
                            progress.stage = L("正在定位地点（\(done)/\(total)）", "Locating places (\(done)/\(total))")
                            progress.detail = name
                        }
                    }
                    try Task.checkCancellation()
                    guard thread == active else { return }
                }
                reply.prepare(question: job.question, document: job.document, itinerary: job.itinerary, search: job.search)
                DeveloperLog.shared.record("Vouser AI", "续接回复完成 sources=\(reply.sources.count) trip=\(reply.trip != nil) charged=\(reply.charged.map(String.init) ?? "nil") fallback=\(reply.searchFallback == true)")
                withAnimation(motion) {
                    messages.append(reply)
                    if reply.trip != nil { attachment = nil }
                    work = nil
                }
                record()
            } catch {
                guard thread == active else { return }
                if !Task.isCancelled {
                    savePendingJob(nil)
                    withAnimation(motion) {
                        draft = job.question
                        self.error = error.localizedDescription
                    }
                }
            }
        }
    }

    private var historyPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(L("对话记录", "Chats")).font(.title2.bold())
                Spacer()
                Button(L("收起", "Close"), systemImage: "sidebar.left") {
                    withAnimation(motion) { sidebar = false }
                }.labelStyle(.iconOnly).buttonStyle(.glass)
            }
            Button(L("新对话", "New chat"), systemImage: "square.and.pencil") {
                reset()
                withAnimation(motion) { sidebar = false }
            }.buttonStyle(.glassProminent)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    if chats.isEmpty {
                        Text(L("暂无对话", "No chats yet")).foregroundStyle(.secondary).padding()
                    }
                    ForEach(chats) { chat in
                        Button {
                            open(chat)
                            withAnimation(motion) { sidebar = false }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(chat.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text(chat.updated, style: .relative).font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(active == chat.id ? Palette.accent.opacity(0.14) : Color.clear, in: .rect(cornerRadius: 15))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if let mdURL = chat.markdownFileURL(name: displayName) {
                                ShareLink(item: mdURL) {
                                    Label(L("分享 Markdown（.md）", "Share Markdown (.md)"), systemImage: "square.and.arrow.up")
                                }
                            } else {
                                ShareLink(item: chat.markdownTranscript(name: displayName))
                            }
                            Button(L("删除对话", "Delete chat"), systemImage: "trash", role: .destructive) { deleteChat = chat.id }
                        }
                    }
                }
            }
            Text(L("仅保存在本机 · 长按分享或删除", "On this device · Hold to share or delete"))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20).frame(maxWidth: 312, maxHeight: .infinity)
        .background(.regularMaterial, in: .rect(cornerRadius: 28))
        .padding(.trailing, 42)
    }

    private var timeline: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if messages.isEmpty {
                        welcome
                            .transition(reduceMotion ? .opacity : .asymmetric(
                                insertion: .opacity.combined(with: .move(edge: .bottom)),
                                removal: .opacity.combined(with: .scale(scale: 0.98))
                            ))
                    }
                    ForEach(messages) { message in
                        bubble(message).id(message.id)
                            .transition(reduceMotion ? .opacity : .asymmetric(
                                insertion: .move(edge: message.user ? .trailing : .leading).combined(with: .opacity),
                                removal: .opacity.combined(with: .scale(scale: 0.96))))
                    }
                    if work != nil {
                        AIActivity(progress: progress)
                            .id("working")
                            .transition(reduceMotion ? .opacity : .asymmetric(
                                insertion: .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.97, anchor: .leading)),
                                removal: .opacity.combined(with: .scale(scale: 0.97, anchor: .leading))))
                    }
                    if let error {
                        Text(error)
                            .font(.callout)
                            .foregroundStyle(Palette.danger)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .travelPanel(radius: 14)
                            .id("error")
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .id(active)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985)))
                .padding(.horizontal, 14).padding(.vertical, 18)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: active, initial: true) { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: messages.last?.id) {
                guard let last = messages.last else { return }
                withAnimation(motion) {
                    if last.user { proxy.scrollTo("end", anchor: .bottom) }
                    else { proxy.scrollTo(last.id, anchor: .top) }
                }
            }
            .onChange(of: work != nil) { if work != nil { withAnimation(motion) { proxy.scrollTo("end", anchor: .bottom) } } }
            .onChange(of: progress.stage) { if work != nil { withAnimation(motion) { proxy.scrollTo("end", anchor: .bottom) } } }
            .onChange(of: error) { if error != nil { withAnimation(motion) { proxy.scrollTo("error", anchor: .bottom) } } }
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image("VouserBrand").resizable().scaledToFit().frame(width: 54, height: 54).clipShape(.circle)
            Text(L("旅行与生活智能助手", "Travel & lifestyle assistant"))
                .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.accent)
            Text(L("这次想去哪里？", "Where to next?")).font(.title.bold())
            Text(L("告诉我目的地、日期和偏好，或导入攻略生成旅行卡片。", "Share a destination, dates and preferences, or import a guide to build a trip."))
                .foregroundStyle(.secondary)
            if !useMember && !provider.ready {
                Button(L("配置 AI 提供商", "Set up AI provider"), systemImage: "gearshape") { settings = true }
                    .buttonStyle(.glassProminent)
            }
            suggestion("calendar.badge.plus", L("生成旅行计划", "Plan a trip")) {
                draft = L("请帮我规划旅行并生成旅行卡片。目的地、日期和偏好：", "Plan a trip and create a trip card. Destination, dates and preferences: ")
                typing = true
            }
            suggestion("doc.viewfinder", L("从攻略创建旅行", "Import a travel guide")) {
                importing = true
                if draft.isEmpty { draft = L("请根据攻略生成旅行卡片，缺少的日期先问我。", "Turn this guide into a trip card. Ask for missing dates.") }
            }
            if current != nil {
                suggestion("point.topleft.down.to.point.bottomright.curvepath", L("检查当前行程", "Review my itinerary")) {
                    tripID = current?.id
                    draft = L("请检查当前行程的时间安排、路线和换乘，给出改进建议。", "Review my schedule, routes and transfers and suggest improvements.")
                }
            }
            suggestion("bubble.left.and.bubble.right", L("出行问答", "Travel questions")) { typing = true }
            Text(L("对话保存在本机，可从侧边栏管理。发送时会附带最近的对话。请核实班次、开放时间和价格。", "Manage on-device chats in the sidebar. Recent turns are included with messages. Verify schedules, opening hours and prices."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .disabled(work != nil)
    }

    private func suggestion(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: icon).foregroundStyle(Palette.accent).frame(width: 26)
                Text(title).font(.subheadline.weight(.medium))
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .padding(14).travelPanel(radius: 18)
        }
        .buttonStyle(.plain)
    }

    private var tools: some View {
        Menu {
            Button(L("导入文件", "Attach file"), systemImage: "doc") {
                typing = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(180))
                    importing = true
                }
            }
            Button(L("拍照", "Take photo"), systemImage: "camera") {
                typing = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(180))
                    CameraPermission.requestAndPresent(
                        onReady: { showingCamera = true },
                        onIssue: { cameraIssue = $0 }
                    )
                }
            }
            Button(L("照片", "Photo"), systemImage: "photo") {
                typing = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(180))
                    photos = true
                }
            }
            Button(L("发送当前位置", "Share current location"), systemImage: "location.fill") {
                typing = false
                error = nil
                requestingLocation = true
                locator.locate()
            }
            Menu {
                Button(L("不附带行程", "No itinerary"), systemImage: "minus.circle") { tripID = nil }
                ForEach(store.trips) { trip in
                    Button(trip.title, systemImage: tripID == trip.id ? "checkmark" : "suitcase") { tripID = trip.id }
                }
            } label: { Label(L("选择行程", "Choose itinerary"), systemImage: "suitcase") }
            Button(L("联网搜索", "Web search"), systemImage: search ? "checkmark.circle.fill" : "globe") {
                if search || (useMember ? status?.search == true : provider.api == .responses) {
                    search.toggle()
                    error = nil
                } else { error = L("请在设置中配置支持联网搜索的 Responses 接口。", "Configure search in settings.") }
            }
        } label: {
            Image(systemName: "plus").font(.title3.weight(.medium)).frame(width: 38, height: 38)
                .background(.thinMaterial, in: .circle)
        }.accessibilityLabel(L("添加内容", "Add content")).disabled(work != nil)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if failedSave {
                Text(L("本机记录不可用，请检查设备存储。", "Local history unavailable. Check device storage."))
                    .font(.caption).foregroundStyle(Palette.danger)
            }
            if let file = attachment {
                HStack {
                    Button(file.name, systemImage: "doc.text") { reviewing = true }.lineLimit(1)
                    Spacer()
                    Button(L("移除", "Remove"), systemImage: "xmark.circle") { attachment = nil }.labelStyle(.iconOnly)
                }.font(.subheadline).padding(.horizontal, 9).disabled(work != nil)
            }
            if selectedTrip != nil || search || currentLocationText != nil {
                HStack {
                    if let trip = selectedTrip {
                        Button(trip.title, systemImage: "xmark.circle.fill") { tripID = nil }.lineLimit(1)
                    }
                    if let loc = currentLocationText {
                        Button(L("当前位置", "Location") + ": " + loc, systemImage: "location.fill") {
                            currentLocationText = nil
                        }.lineLimit(1).tint(Palette.accent)
                    }
                    if search {
                        Button(L("联网搜索", "Web search"), systemImage: "xmark.circle.fill") { search = false }
                            .tint(Palette.success)
                    }
                }.font(.caption.weight(.medium)).buttonStyle(.bordered).disabled(work != nil)
            }
            if selectedTrip != nil {
                Text(L("将发送行程名称、目的地、日程时间、标题和地点。", "Includes itinerary name, destination, times, titles and places."))
                    .font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 9)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(L("询问 Vouser", "Ask Vouser"), text: $draft, axis: .vertical)
                    .lineLimit(1...6).focused($typing).disabled(work != nil)
                    .padding(.leading, 10).padding(.vertical, 9)
                tools
                Button {
                    if let work {
                        savePendingJob(nil)
                        work.cancel()
                        endBackgroundExecution()
                    } else { send() }
                } label: {
                    Image(systemName: work == nil ? "arrow.up" : "stop.fill")
                        .font(.body.bold()).foregroundStyle(.white).frame(width: 38, height: 38)
                        .background(Palette.accent, in: .circle)
                }
                .accessibilityLabel(work == nil ? L("发送", "Send") : L("停止", "Stop"))
                .disabled(work == nil && draft.trimmed.isEmpty && attachment == nil && currentLocationText == nil)
                .opacity(work == nil && draft.trimmed.isEmpty && attachment == nil && currentLocationText == nil ? 0.38 : 1)
            }.buttonStyle(.plain)
            if !useMember, let host = provider.endpoint?.host {
                Text(host + " · " + provider.model).font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1).padding(.horizontal, 10)
            }
        }
        .padding(10)
        .glassEffect(.regular, in: .rect(cornerRadius: 29))
        .padding(.horizontal, 12).padding(.bottom, 6)
    }

    private var fileReview: some View {
        NavigationStack {
            VStack(alignment: .leading) {
                Text(L("发送前请核对识别结果并删除敏感信息。只发送这里的文字，附件会保留到移除或生成卡片。", "Review and redact sensitive details. Only this text is sent. The attachment stays until removed or a card is generated."))
                    .font(.footnote).foregroundStyle(.secondary)
                TextEditor(text: Binding(get: { attachment?.text ?? "" }, set: { attachment?.text = $0 }))
            }
            .padding()
            .navigationTitle(attachment?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("移除", "Remove")) { attachment = nil; reviewing = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("完成", "Done")) { reviewing = false }
                }
            }
        }
    }

    private func bubble(_ message: AIMessage) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if message.user { Spacer(minLength: 28) }
            else { Image("VouserBrand").resizable().scaledToFill().frame(width: 34, height: 34).clipShape(.circle) }
            VStack(alignment: message.user ? .trailing : .leading, spacing: 6) {
                Text(message.user ? displayName : "Vouser")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 10) {
                    if let summary = message.summary {
                        Label(summary, systemImage: "sparkles").font(.caption).foregroundStyle(.secondary)
                    }
                    if message.charged == false {
                        Label(L("本次未扣额度", "No credit used"), systemImage: "checkmark.shield")
                            .font(.caption).foregroundStyle(Palette.success)
                    }
                    if !message.text.isEmpty { Text(message.displayText).lineSpacing(4) }
                    ForEach(message.sources.indices, id: \.self) { index in
                        let url = message.sources[index]
                        Link(destination: url) {
                            Label("\(index + 1). " + (url.host ?? url.absoluteString), systemImage: "link")
                        }.font(.footnote.weight(.medium))
                    }
                    if let trip = message.trip { preview(trip) }
                    if message.trip != nil || message.offer { invitation(message) }
                }
                .padding(.horizontal, 15).padding(.vertical, 12)
                .foregroundStyle(message.user ? Color.white : Color.primary)
                .background {
                    let shape = UnevenRoundedRectangle(topLeadingRadius: message.user ? 20 : 5,
                        bottomLeadingRadius: 20, bottomTrailingRadius: 20, topTrailingRadius: message.user ? 5 : 20)
                    if message.user { shape.fill(Palette.accent.gradient) }
                    else { shape.fill(.regularMaterial).overlay(shape.stroke(.white.opacity(0.38), lineWidth: 0.6)) }
                }
                .contextMenu {
                    ShareLink(item: message.shareText)
                    Button(L("复制", "Copy"), systemImage: "doc.on.doc") { UIPasteboard.general.string = message.shareText }
                    Button(L("删除消息", "Delete message"), systemImage: "trash", role: .destructive) {
                        deleteMessage = message.id
                    }.disabled(work != nil)
                }
                if !message.user && message.id == messages.last?.id && work == nil {
                    ForEach(message.suggestions, id: \.self) { prompt in
                        Button {
                            if draft.trimmed.isEmpty { draft = prompt; send() }
                            else { draft += "\n" + prompt; typing = true }
                        } label: {
                            HStack(spacing: 6) {
                                Text(prompt).multilineTextAlignment(.leading)
                                Image(systemName: "arrow.up.right").font(.caption2)
                            }
                        }.font(.subheadline).buttonStyle(.glass).tint(Palette.accent)
                    }
                }
            }
            if message.user { ProfileAvatar(data: avatar, name: displayName, size: 34) }
            else { Spacer(minLength: 2) }
        }
    }

    @ViewBuilder private func invitation(_ message: AIMessage) -> some View {
        if message.trip.map({ store.trip($0.id) != nil }) == true || message.decision == true && message.trip != nil {
            Label(L("已保存到旅行", "Trip saved"), systemImage: "checkmark.circle.fill").foregroundStyle(Palette.success)
        } else if message.decision == false {
            Text(L("暂不创建", "Skipped")).font(.caption).foregroundStyle(.secondary)
        } else if message.decision == nil && (message.trip != nil || messages.last?.id == message.id) {
            Divider()
            Text(message.trip == nil
                ? L("需要我把这次旅行整理成旅行卡片吗？", "Would you like a trip card for this journey?")
                : L("要把这份行程保存为旅行卡片吗？", "Save this itinerary as a trip card?"))
                .font(.subheadline.weight(.medium))
            HStack {
                Button(message.trip == nil ? L("帮我整理", "Prepare it") : L("确认保存", "Save")) {
                    if let trip = message.trip { create(trip, messageID: message.id) }
                    else {
                        draft = L("请根据上文整理完整旅行卡片，缺少目的地或日期时先询问我。", "Prepare a trip card from our chat. Ask for missing dates or destination.")
                        send()
                    }
                }.buttonStyle(.glassProminent)
                Button(L("暂不用", "Not now")) {
                    if let i = messages.firstIndex(where: { $0.id == message.id }) {
                        messages[i].decision = false
                        record()
                    }
                }.buttonStyle(.glass)
            }.controlSize(.small).disabled(work != nil || (message.trip == nil && !draft.trimmed.isEmpty))
        }
    }

    private func preview(_ trip: Trip) -> some View {
        let location = AIPlaceResolver.summary(for: trip)
        return VStack(alignment: .leading, spacing: 9) {
            Label(trip.title, systemImage: "suitcase.fill").font(.headline)
            Text(trip.destination + " · " + trip.zoneID).font(.caption).foregroundStyle(.secondary)
            Text(trip.start.display("yyyy-MM-dd") + " – " + trip.end.display("yyyy-MM-dd"))
                .font(.subheadline.monospacedDigit())
            if location.total > 0 {
                Label(
                    location.missing == 0
                        ? L("已定位全部 \(location.total) 个地点", "All \(location.total) places located")
                        : L("已定位 \(location.resolved)/\(location.total) 个地点，其余可稍后选点",
                            "\(location.resolved)/\(location.total) places located; others can be pinned later"),
                    systemImage: location.missing == 0 ? "mappin.circle.fill" : "mappin.and.ellipse"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(location.missing == 0 ? Palette.success : Palette.amber)
            }
            ForEach(trip.stops) { stop in
                Divider()
                HStack(alignment: .firstTextBaseline) {
                    Text(stop.day.display("MM/dd") + " " + stop.timeLabel)
                        .font(.caption.monospacedDigit()).foregroundStyle(Palette.accent)
                    Text(stop.title).font(.subheadline.weight(.medium))
                }
                if stop.zoneID != trip.zoneID { Text(stop.zoneID).font(.caption) }
                if let service = stop.journey?.service, !service.isEmpty { Text(service).font(.caption) }
                if let route = stop.routeText {
                    Text(route).font(.caption)
                } else if !stop.navigablePlace.label.isEmpty {
                    Text(stop.navigablePlace.label).font(.caption)
                }
                if !stop.address.isEmpty { Text(stop.address).font(.caption).foregroundStyle(.secondary) }
                if let destination = stop.journey?.destination, !destination.address.isEmpty {
                    Text(destination.address).font(.caption).foregroundStyle(.secondary)
                }
                if !stop.notes.isEmpty { Text(stop.notes).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private func create(_ trip: Trip, messageID: UUID) {
        guard VouserAccountStore.shared.canCreateTrip(currentTotalCount: store.trips.count) else {
            membership = true
            return
        }
        guard store.trip(trip.id) == nil else { return }
        if AIPlaceResolver.needsResolution(trip), work == nil {
            let thread = active
            let totalStops = max(1, trip.stops.count)
            progress = AIWorkProgress(
                stage: L("正在定位行程地点", "Locating trip places"),
                detail: L("准备解析 \(totalStops) 个地点坐标", "Preparing \(totalStops) place lookups"),
                completed: 0,
                total: totalStops,
                stepIndex: 1,
                steps: [L("检查草案", "Check"), L("定位地点", "Locate"), L("保存旅行", "Save")]
            )
            work = Task {
                defer { if thread == active { withAnimation(motion) { work = nil } } }
                let resolvedTrip = await AIPlaceResolver.resolve(trip) { done, total, name in
                    guard thread == active else { return }
                    withAnimation(motion) {
                        progress.completed = done
                        progress.total = total
                        progress.stage = L("正在定位地点（\(done)/\(total)）", "Locating places (\(done)/\(total))")
                        progress.detail = name
                    }
                }
                guard !Task.isCancelled, thread == active else { return }
                withAnimation(motion) {
                    progress.stepIndex = 2
                    progress.stage = L("正在保存旅行", "Saving trip")
                    progress.detail = resolvedTrip.title
                }
                if let i = messages.firstIndex(where: { $0.id == messageID }) {
                    messages[i].trip = resolvedTrip
                    record()
                }
                persistTrip(resolvedTrip, messageID: messageID)
            }
            return
        }
        persistTrip(trip, messageID: messageID)
    }

    private func persistTrip(_ trip: Trip, messageID: UUID) {
        if store.save(trip, placeFirstInList: true) {
            if let i = messages.firstIndex(where: { $0.id == messageID }) {
                messages[i].trip = trip
                messages[i].decision = true
                record()
            }
            saved(trip)
            closeAssistant()
        } else { error = store.storageError }
    }

    private func reset(animated: Bool = true) {
        let perform = {
            active = UUID()
            tripID = nil
            currentLocationText = nil
            requestingLocation = false
            messages = []
            attachment = nil
            draft = ""
            search = false
            error = nil
            progress = AIWorkProgress()
        }
        if animated { withAnimation(motion) { perform() } }
        else { perform() }
    }

    private func read(_ load: @escaping () async throws -> AIFile) {
        error = nil
        let thread = active
        progress = AIWorkProgress(
            stage: L("正在识别文件内容", "Reading file content"),
            detail: L("提取文字与关键信息", "Extracting text and key details"),
            stepIndex: 0,
            steps: [L("读取识别", "OCR"), L("整理预览", "Preview")]
        )
        work = Task {
            defer { if thread == active { withAnimation(motion) { work = nil } } }
            do {
                let file = try await load()
                try Task.checkCancellation()
                guard thread == active else { return }
                DeveloperLog.shared.record("Vouser AI", "文件识别成功 chars=\(file.text.count)")
                withAnimation(motion) {
                    progress.stepIndex = 1
                    progress.stage = L("识别完成，正在打开预览", "Done, opening preview")
                    progress.detail = file.name
                    attachment = file
                    reviewing = true
                }
            } catch {
                if !Task.isCancelled {
                    DeveloperLog.shared.failure("Vouser AI", "文件读取失败", error)
                    withAnimation(motion) { self.error = error.localizedDescription }
                }
            }
        }
    }

    private func refreshQuota() async {
        guard useMember, !settings else { return }
        do { status = try await AIMemberProxy.current.status() }
        catch { if !Task.isCancelled && self.error == nil { self.error = error.localizedDescription } }
    }

    private func send() {
        guard work == nil, loadedScope == scope else { return }
        guard useMember || provider.ready else { settings = true; return }
        if useMember && !VouserAccountStore.shared.isMember { membership = true; return }
        let proxy = useMember ? AIMemberProxy.current : nil
        let rawQuestion = draft.trimmed.isEmpty
            ? (attachment != nil
                ? L("请从文件中提取旅行信息。", "Extract travel information from this file.")
                : L("请根据我的当前位置提供周边出行与美食建议。", "Suggest nearby places and dining based on my current location."))
            : draft.trimmed
        let locationNote = currentLocationText.map { L("\n[当前位置：\($0)]", "\n[Current location: \($0)]") } ?? ""
        let question = rawQuestion + locationNote
        let context = selectedTrip.map(AIPlan.context)
        let document = attachment?.text
        let prior = messages
        let thread = active
        let wantsAutoSearch = !search && AIMessage.needsWebSearch(question)
        let knownCanAutoSearch = useMember ? (status?.search == true) : (provider.api == .responses)
        let shouldAutoSearch = wantsAutoSearch && knownCanAutoSearch
        let needsStatusCheckForSearch = useMember && wantsAutoSearch && status == nil
        let effectiveSearch = search || shouldAutoSearch
        let labels = [
            attachment?.name,
            selectedTrip?.title,
            currentLocationText.map { L("位置：\($0)", "Location: \($0)") },
            effectiveSearch ? (shouldAutoSearch ? L("已自动联网检索", "Auto web search") : L("联网搜索", "Web search")) : nil
        ].compactMap { $0 }
        let shown = ([rawQuestion] + labels).joined(separator: "\n")
        let isPlanning = context != nil || AIMessage.planning(question)
        var stepTitles = [L("理解", "Understand")]
        if useMember { stepTitles.append(L("审核", "Review")) }
        if effectiveSearch || needsStatusCheckForSearch { stepTitles.append(L("检索", "Search")) }
        stepTitles.append(L("生成", "Generate"))
        if isPlanning { stepTitles.append(L("定位", "Locate")) }

        progress = AIWorkProgress(
            stage: shouldAutoSearch ? L("已自动开启联网检索", "Auto-enabled web search") : L("正在理解提问", "Understanding request"),
            detail: labels.isEmpty ? nil : labels.joined(separator: " · "),
            stepIndex: 0,
            steps: stepTitles
        )
        withAnimation(motion) { messages.append(AIMessage(user: true, text: shown, history: question)) }
        record()
        typing = false
        error = nil
        draft = ""
        currentLocationText = nil
        let requestID = proxy != nil ? UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "") : nil
        beginBackgroundExecution()
        work = Task {
            defer {
                if thread == active { withAnimation(motion) { work = nil } }
                endBackgroundExecution()
            }
            do {
                var activeSearch = effectiveSearch
                var activeAutoSearch = shouldAutoSearch
                if needsStatusCheckForSearch {
                    if let fetched = try? await AIMemberProxy.current.status() {
                        status = fetched
                        if fetched.search {
                            activeSearch = true
                            activeAutoSearch = true
                            withAnimation(motion) {
                                progress.stage = L("已自动开启联网检索", "Auto-enabled web search")
                            }
                        }
                    }
                }
                if let requestID {
                    DeveloperLog.shared.record("Vouser AI", "发起会员请求 id=\(String(requestID.prefix(8))) search=\(activeSearch) autoSearch=\(activeAutoSearch) planning=\(isPlanning) doc=\(document != nil)")
                    savePendingJob(PendingMemberJob(
                        requestID: requestID,
                        conversationID: thread,
                        question: question,
                        search: activeSearch,
                        document: document != nil,
                        itinerary: context != nil,
                        planning: isPlanning,
                        started: Date()
                    ))
                }
                let generateIndex = max(0, stepTitles.firstIndex(of: L("生成", "Generate")) ?? (stepTitles.count - 1))
                let locateIndex = stepTitles.firstIndex(of: L("定位", "Locate"))
                var reply = try await provider.ask(
                    question: question,
                    history: prior,
                    context: context,
                    document: document,
                    search: activeSearch,
                    member: proxy,
                    requestID: requestID
                ) { stage, detail in
                    Task { @MainActor in
                        guard thread == active else { return }
                        withAnimation(motion) {
                            progress.stage = stage
                            progress.detail = detail
                            if stage.contains("检索") || stage.contains("搜索") || stage.localizedCaseInsensitiveContains("search"),
                               let idx = stepTitles.firstIndex(of: L("检索", "Search")) {
                                progress.stepIndex = max(progress.stepIndex, idx)
                            } else if stage.contains("审核") || stage.localizedCaseInsensitiveContains("review"),
                                      let idx = stepTitles.firstIndex(of: L("审核", "Review")) {
                                progress.stepIndex = max(progress.stepIndex, idx)
                            } else if stage.contains("生成") || stage.contains("编排") || stage.contains("解析")
                                || stage.localizedCaseInsensitiveContains("draft") || stage.localizedCaseInsensitiveContains("generat")
                                || stage.localizedCaseInsensitiveContains("pars") {
                                progress.stepIndex = max(progress.stepIndex, generateIndex)
                            }
                        }
                    }
                }
                try Task.checkCancellation()
                guard thread == active else { return }
                savePendingJob(nil)
                if let trip = reply.trip, AIPlaceResolver.needsResolution(trip) {
                    withAnimation(motion) {
                        if let locateIndex { progress.stepIndex = locateIndex }
                        progress.completed = 0
                        progress.total = max(1, trip.stops.count)
                        progress.stage = L("正在定位行程地点", "Locating trip places")
                        progress.detail = trip.destination
                    }
                    reply.trip = await AIPlaceResolver.resolve(trip) { done, total, name in
                        guard thread == active else { return }
                        withAnimation(motion) {
                            progress.completed = done
                            progress.total = total
                            progress.stage = L("正在定位地点（\(done)/\(total)）", "Locating places (\(done)/\(total))")
                            progress.detail = name
                        }
                    }
                    try Task.checkCancellation()
                    guard thread == active else { return }
                }
                reply.prepare(question: question, document: document != nil, itinerary: context != nil, search: activeSearch)
                DeveloperLog.shared.record("Vouser AI", "回复完成 mode=\(proxy != nil ? "member" : "custom") sources=\(reply.sources.count) trip=\(reply.trip != nil) charged=\(reply.charged.map(String.init) ?? "nil") fallback=\(reply.searchFallback == true)")
                withAnimation(motion) {
                    messages.append(reply)
                    if reply.trip != nil { attachment = nil }
                    work = nil
                }
                record()
            } catch {
                guard thread == active else { return }
                if !Task.isCancelled {
                    savePendingJob(nil)
                    DeveloperLog.shared.failure("Vouser AI", "请求失败", error)
                    withAnimation(motion) {
                        messages = prior
                        draft = question
                        self.error = error.localizedDescription
                    }
                    record()
                }
            }
        }
    }
}

private struct AIWorkProgress: Equatable {
    var started = Date()
    var stage = L("正在思考", "Thinking")
    var detail: String? = nil
    var completed: Int? = nil
    var total: Int? = nil
    var stepIndex = 0
    var steps: [String] = []
}

private struct AIActivity: View {
    let progress: AIWorkProgress
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image("VouserBrand").resizable().scaledToFill().frame(width: 34, height: 34).clipShape(.circle)
            VStack(alignment: .leading, spacing: 8) {
                TimelineView(.animation(paused: reduceMotion)) { tick in
                    let elapsed = max(0, Int(tick.date.timeIntervalSince(progress.started)))
                    let waveTime = tick.date.timeIntervalSince(progress.started)
                    let title = "Vouser " + progress.stage
                    HStack(spacing: 8) {
                        HStack(spacing: 0) {
                            ForEach(Array(title.enumerated()), id: \.offset) { index, character in
                                Text(String(character))
                                    .offset(y: reduceMotion ? 0 : -2.6 * max(0, sin(waveTime * 5.2 - Double(index) * 0.48)))
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                        Spacer(minLength: 4)

                        Text(String(format: "%02d:%02d", elapsed / 60, elapsed % 60))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(title)
                }

                if let detail = progress.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .transition(.opacity)
                }

                if let completed = progress.completed, let total = progress.total, total > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: Double(min(completed, total)), total: Double(total))
                            .tint(Palette.accent)
                        Text(L("进度 \(completed)/\(total)", "Progress \(completed)/\(total)"))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if !progress.steps.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(progress.steps.enumerated()), id: \.offset) { index, step in
                            let done = index < progress.stepIndex
                            let current = index == progress.stepIndex
                            HStack(spacing: 3) {
                                Image(systemName: done ? "checkmark.circle.fill" : (current ? "record.circle.fill" : "circle"))
                                    .font(.system(size: 10))
                                Text(step).font(.caption2.weight(current ? .semibold : .regular))
                            }
                            .foregroundStyle(done ? Palette.success : (current ? Palette.accent : Color.secondary.opacity(0.6)))
                            if index < progress.steps.count - 1 {
                                Rectangle()
                                    .fill(done ? Palette.success.opacity(0.5) : Color.secondary.opacity(0.2))
                                    .frame(width: 10, height: 1)
                            }
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let shape = UnevenRoundedRectangle(topLeadingRadius: 5, bottomLeadingRadius: 20,
                                                   bottomTrailingRadius: 20, topTrailingRadius: 20)
                shape.fill(.regularMaterial).overlay(shape.stroke(.white.opacity(0.38), lineWidth: 0.6))
            }
        }
        .padding(.vertical, 4)
    }
}

private extension AIMessage {
    var displayText: AttributedString {
        guard !user else { return AttributedString(text) }
        var rendered = AttributedString()
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            if index > 0 { rendered += AttributedString("\n") }
            let hashes = line.prefix(while: { $0 == "#" }).count
            let heading = (1...6).contains(hashes) && line.dropFirst(hashes).first == " "
            var value = heading ? String(line.dropFirst(hashes + 1)) : line
            if value.hasPrefix("- ") || value.hasPrefix("* ") { value = "• " + value.dropFirst(2) }
            var item = (try? AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(value)
            if heading { item.font = Font.headline }
            let original = item
            for run in original.runs {
                if let url = run.link, !sources.contains(url) { item[run.range].link = nil }
            }
            rendered += item
        }
        return rendered
    }
}

