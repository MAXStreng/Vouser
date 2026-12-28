import SwiftUI
import PhotosUI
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
    @State private var provider = AIProvider.load()
    @State private var status: AIMemberProxy.Status?
    @State private var account = VouserAccountStore.shared
    @State private var error: String?
    @State private var clear = false
    @State private var membership = false

    var body: some View {
        Form {
            Section {
                HStack {
                    Label("Vouser Pro", systemImage: "sparkles")
                    Spacer()
                    Text(account.isMember ? L("已开通", "Active") : L("会员专享", "Pro only")).foregroundStyle(.secondary)
                }
                if account.isMember || useMember {
                    Toggle(L("使用 Vouser 配置", "Use Vouser provider"), isOn: $useMember)
                    if let status { Text(status.label).font(.footnote).foregroundStyle(.secondary) }
                }
                if !account.isMember { Button(L("了解会员", "Explore Pro")) { membership = true } }
            } header: { Text(L("Vouser 配置", "Vouser provider")) }
              footer: { Text(L("通过 Vouser 服务器转发给配置的 AI 提供商。每次成功回复计 1 次，按账号共享，北京时间零点重置。切换服务会清空当前对话。", "Vouser forwards requests to its AI provider. Successful replies count once per account. Resets at midnight UTC+8. Switching services clears chat.")) }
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
                } header: { Text(L("自定义提供商", "Custom provider")) }
                  footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("填写兼容 OpenAI 的 HTTPS 基础地址（含版本路径）。联网搜索需要支持 web_search 的 Responses 模型。", "Use an OpenAI-compatible HTTPS base URL including the version path. Search requires Responses with web_search."))
                        if let url = provider.endpoint { Text(url.absoluteString).textSelection(.enabled) }
                        Text(L("密钥保存在本机钥匙串。消息、选中的行程摘要和文件文字将发给该提供商，可能产生费用。更改提供商将清空本次对话。", "Keys stay in Keychain. Messages, selected itinerary summaries and extracted text go to the provider and may incur fees. Changing providers clears the chat."))
                    }
                }
                Button(L("清除配置", "Clear configuration"), role: .destructive) { clear = true }
            }
            if let error { Text(error).foregroundStyle(Palette.danger) }
        }
        .settingsPage("Vouser AI")
        .task(id: useMember) {
            error = nil
            guard useMember else { return }
            do { status = try await AIMemberProxy.current.status() }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
        .onChange(of: provider.base) { old, new in
            if old.trimmed != new.trimmed { provider.key = "" }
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
            Button(L("删除", "Delete"), role: .destructive) { save(AIProvider()) }
        }
        .sheet(isPresented: $membership) { MembershipPromoSheet() }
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
    @State private var useTrip = false
    @State private var autoCreate = false
    @State private var search = false
    @State private var attachment: AIFile?
    @State private var reviewing = false
    @State private var importing = false
    @State private var photo: PhotosPickerItem?
    @State private var settings = false
    @State private var membership = false
    @State private var work: Task<Void, Never>?
    @State private var error: String?
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if messages.isEmpty { welcome }
                        ForEach(messages) { message in
                            bubble(message).id(message.id)
                        }
                        if work != nil { ProgressView(L("处理中…", "Working…")).id("working") }
                        if let error { Text(error).font(.callout).foregroundStyle(Palette.danger).id("error") }
                    }
                    .padding(18)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: messages.count) {
                    if let id = messages.last?.id { proxy.scrollTo(id, anchor: .top) }
                }
                .onChange(of: error) { if error != nil { proxy.scrollTo("error", anchor: .bottom) } }
            }
            .safeAreaInset(edge: .bottom) { composer }
            .background { TravelBackground() }
            .navigationTitle("Vouser AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭", "Close"), systemImage: "xmark") { work?.cancel(); dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button(L("新对话", "New chat"), systemImage: "square.and.pencil") { reset() }
                        .disabled(work != nil || messages.isEmpty)
                    Button(L("设置", "Settings"), systemImage: "gearshape") { settings = true }.disabled(work != nil)
                }
            }
            .navigationDestination(isPresented: $settings) { AISettingsPage() }
            .onChange(of: settings) {
                if !settings {
                    let latest = AIProvider.load()
                    if latest != provider {
                        if provider.ready { reset() }
                        provider = latest
                        search = false
                        error = nil
                    }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image, .text]) { result in
                do { let url = try result.get(); read { try await AIFile.read(url) } }
                catch { self.error = error.localizedDescription }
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
        }
        .onChange(of: useMember) { reset(); status = nil }
        .task(id: useMember && !settings) { await refreshQuota() }
        .onDisappear { work?.cancel() }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "sparkles").font(.largeTitle)
                .foregroundStyle(LinearGradient(colors: [Palette.aqua, Palette.violet], startPoint: .leading, endPoint: .trailing))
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
                    useTrip = true
                    draft = L("请检查当前行程的时间安排、路线和换乘，给出改进建议。", "Review my schedule, routes and transfers and suggest improvements.")
                }
            }
            suggestion("bubble.left.and.bubble.right", L("出行问答", "Travel questions")) { typing = true }
            Text(L("对话仅保留到关闭页面。发送时会附带最近的对话。请核实班次、开放时间和价格。", "Chat ends when closed. Recent turns are included with messages. Verify schedules, opening hours and prices."))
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

    private var composer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let file = attachment {
                HStack {
                    Button(file.name, systemImage: "doc.text") { reviewing = true }.lineLimit(1)
                    Spacer()
                    Button(L("移除", "Remove"), systemImage: "xmark.circle") { attachment = nil }.labelStyle(.iconOnly)
                }.font(.caption).disabled(work != nil)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Button(L("导入文件", "Attach file"), systemImage: "paperclip") { importing = true }
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label(L("照片", "Photo"), systemImage: "photo")
                    }
                    if let current {
                        Toggle(current.title, systemImage: "suitcase", isOn: $useTrip).toggleStyle(.button)
                    }
                    Button(L("联网搜索", "Web search"), systemImage: search ? "checkmark.circle.fill" : "globe") {
                        if (useMember ? status?.search == true : provider.api == .responses) { search.toggle(); error = nil }
                        else { error = L("请在设置中配置支持联网搜索的 Responses 接口。", "Configure a search-capable Responses model in settings.") }
                    }
                    .tint(search ? Palette.success : Palette.accent)
                }
                .buttonStyle(.bordered).controlSize(.small).disabled(work != nil)
            }
            Toggle(L("本次生成后自动创建旅行卡片", "Auto-create a trip with this reply"), isOn: $autoCreate)
                .font(.caption).controlSize(.mini).disabled(work != nil)
            if useTrip {
                Text(L("将发送旅行名称、目的地、日程时间、标题和地点。", "Includes trip title, destination, schedule, stop titles and places.")).font(.caption2)
            }
            HStack(alignment: .bottom) {
                TextField(L("询问 Vouser AI", "Ask Vouser AI"), text: $draft, axis: .vertical)
                    .lineLimit(1...5).focused($typing).disabled(work != nil).padding(.vertical, 8)
                if let work {
                    Button(L("停止", "Stop"), systemImage: "stop.circle.fill") { work.cancel() }
                } else {
                    Button(L("发送", "Send"), systemImage: "arrow.up.circle.fill") { send() }
                        .disabled(draft.trimmed.isEmpty && attachment == nil)
                }
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).font(.body)
            .imageScale(.large)
            if useMember {
                Text(status?.label ?? "Vouser Pro").font(.caption2).foregroundStyle(.secondary)
            } else if let host = provider.endpoint?.host {
                Text(host + " · " + provider.model + (search ? L(" · 联网搜索", " · Web search") : ""))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(14).background(.regularMaterial, in: .rect(cornerRadius: 24))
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
        VStack(alignment: .leading, spacing: 10) {
            Text(message.user ? L("你", "You") : "Vouser AI")
                .font(.caption.bold()).foregroundStyle(Palette.accent)
            if message.charged == false {
                Label(L("本次未扣额度", "No credit used"), systemImage: "checkmark.shield")
                    .font(.caption).foregroundStyle(Palette.success)
            }
            if !message.text.isEmpty {
                Text(message.displayText).textSelection(.enabled)
            }
            ForEach(message.sources.indices, id: \.self) { index in
                let url = message.sources[index]
                Link(destination: url) {
                    Label("\(index + 1). " + (url.host ?? url.absoluteString), systemImage: "link")
                }.font(.footnote.weight(.medium))
            }
            if let trip = message.trip { preview(trip) }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
        .travelPanel(radius: 21)
        .padding(.leading, message.user ? 34 : 0)
    }

    private func preview(_ trip: Trip) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(trip.title, systemImage: "suitcase.fill").font(.headline)
            Text(trip.destination + " · " + trip.zoneID).font(.caption).foregroundStyle(.secondary)
            Text(trip.start.display("yyyy-MM-dd") + " – " + trip.end.display("yyyy-MM-dd"))
                .font(.subheadline.monospacedDigit())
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
            Text(L("核对后创建新旅行，原有行程不会被修改。", "Creates a new trip and leaves existing itineraries unchanged."))
                .font(.caption).foregroundStyle(.secondary)
            Button(L("创建旅行卡片", "Create trip"), systemImage: "plus.circle.fill") {
                create(trip)
            }
            .buttonStyle(.glassProminent).disabled(work != nil)
        }
    }

    private func create(_ trip: Trip) {
        guard VouserAccountStore.shared.canCreateTrip(currentTotalCount: store.trips.count) else {
            membership = true
            return
        }
        guard store.trip(trip.id) == nil else { return }
        if store.save(trip, placeFirstInList: true) {
            saved(trip)
            dismiss()
        } else { error = store.storageError }
    }

    private func reset() {
        autoCreate = false
        messages = []
        attachment = nil
        draft = ""
        useTrip = false
        search = false
        error = nil
    }

    private func read(_ load: @escaping () async throws -> AIFile) {
        error = nil
        work = Task {
            defer { work = nil }
            do {
                let file = try await load()
                try Task.checkCancellation()
                attachment = file
                reviewing = true
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    private func refreshQuota() async {
        guard useMember, !settings else { return }
        do { status = try await AIMemberProxy.current.status() }
        catch { if !Task.isCancelled && self.error == nil { self.error = error.localizedDescription } }
    }

    private func send() {
        guard useMember || provider.ready else { settings = true; return }
        if useMember && !VouserAccountStore.shared.isMember { membership = true; return }
        let proxy = useMember ? AIMemberProxy.current : nil
        let question = draft.trimmed.isEmpty ? L("请从文件中提取旅行信息。", "Extract travel information from this file.") : draft.trimmed
        let context = useTrip ? current.map(AIPlan.context) : nil
        let shouldCreate = autoCreate
        let prior = messages
        let labels = [attachment?.name, useTrip ? current?.title : nil, search ? L("联网搜索", "Web search") : nil].compactMap { $0 }
        let requestText = shouldCreate ? question + "\n" + L("请生成完整旅行卡片。", "Generate a complete trip card.") : question
        let shown = ([requestText] + labels).joined(separator: "\n")
        messages.append(AIMessage(user: true, text: shown, history: requestText))
        typing = false
        error = nil
        draft = ""
        work = Task {
            defer { work = nil }
            do {
                let reply = try await provider.ask(question: requestText, history: prior, context: context,
                                                   document: attachment?.text, search: search, member: proxy)
                try Task.checkCancellation()
                messages.append(reply)
                autoCreate = false
                if let trip = reply.trip {
                    attachment = nil
                    if shouldCreate { create(trip) }
                }
            } catch {
                messages = prior
                draft = question
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            if !Task.isCancelled && useMember { await refreshQuota() }
        }
    }
}

private extension AIMessage {
    var displayText: AttributedString {
        guard !sources.isEmpty,
              var result = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
            return AttributedString(text)
        }
        let original = result
        for run in original.runs {
            if let url = run.link, !sources.contains(url) { result[run.range].link = nil }
        }
        return result
    }
}
