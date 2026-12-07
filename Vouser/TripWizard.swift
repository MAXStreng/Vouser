import SwiftUI

struct TripWizard: View {
    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let saved: (Trip) -> Void
    @State private var draft: TripWizardDraft
    @State private var showClose = false
    @State private var selectedDay: TravelDay?
    @State private var editing: EventSheet?
    @State private var warning: String?
    @State private var confirmConflicts = false
    @State private var direction: CGFloat = 1

    private struct EventSheet: Identifiable {
        let id = UUID()
        let day: TravelDay
        let stop: Stop?
        var seed: Stop? = nil
    }

    private enum Step: Int, CaseIterable {
        case details, places, mode, dates, days, review

        var title: String {
            switch self {
            case .details: "名称与封面"
            case .places: "从哪里出发？"
            case .mode: "怎么去？"
            case .dates: "什么时候出发？"
            case .days: "安排每一天"
            case .review: "确认旅行"
            }
        }

        var subtitle: String {
            switch self {
            case .details: "取一个容易找到的名字，选一张封面。"
            case .places: "填写始发地和目的地，也可以在地图上选择。"
            case .mode: "想清楚第一段怎么走，再添加途中其他交通。"
            case .dates: "旅行按天组织，班次按出发地和到达地的当地时间保存。"
            case .days: "先放进已确定的安排，没定时间的也可以记下。"
            case .review: "核对日期、交通与每日安排，之后仍可修改。"
            }
        }
    }

    init(draft: TripWizardDraft, saved: @escaping (Trip) -> Void) {
        _draft = State(initialValue: draft)
        self.saved = saved
    }

    private var step: Step { Step(rawValue: draft.step) ?? .details }
    private var day: TravelDay {
        selectedDay.flatMap { draft.trip.contains($0) ? $0 : nil } ?? draft.trip.start
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                heading
                ZStack {
                    stepForm
                        .id(step)
                        .transition(.travelStep(direction: direction, reduceMotion: reduceMotion))
                }
                .clipped()
            }
            .background { TravelBackground() }
            .navigationTitle("新建旅行")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") { showClose = true }.labelStyle(.iconOnly)
                }
            }
            .safeAreaInset(edge: .bottom) { navigation }
            .confirmationDialog("如何处理这趟旅行？", isPresented: $showClose, titleVisibility: .visible) {
                Button("保存草稿并关闭") { if store.saveWizardDraft(draft) { dismiss() } }
                Button("丢弃草稿", role: .destructive) { store.clearWizardDraft(); dismiss() }
                Button("继续填写", role: .cancel) {}
            }
            .alert("检查行程", isPresented: Binding(
                get: { warning != nil },
                set: { if !$0 { warning = nil } }
            )) {
                if confirmConflicts {
                    Button("仍然创建", action: commit)
                    Button("返回修改", role: .cancel) {}
                } else {
                    Button("继续编辑", role: .cancel) {}
                }
            } message: {
                Text(warning ?? "")
            }
            .sheet(item: $editing) { event in
                StopEditor(trip: draft.finishedTrip(), day: event.day, existing: event.stop, seed: event.seed) { stop in
                    draft.trip.save(stop)
                    return store.saveWizardDraft(draft)
                }
            }
        }
        .interactiveDismissDisabled()
        .sensoryFeedback(.selection, trigger: draft.step)
        .onChange(of: phase) { _, current in
            if current == .background { store.saveWizardDraft(draft) }
        }
    }

    private var stepForm: some View {
        Form {
            switch step {
            case .details: details
            case .places: places
            case .mode: transport
            case .dates: dates
            case .days: daily
            case .review: review
            }
        }
        .contentMargins(.top, 9, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private var heading: some View {
        VStack(spacing: 10) {
            WizardArtwork(step: step.rawValue, reduceMotion: reduceMotion)

            ZStack {
                VStack(spacing: 5) {
                    Text(step.title)
                        .font(.system(.title, design: .rounded, weight: .bold))
                        .foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(step.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .id(step)
                .transition(.travelStep(direction: direction, reduceMotion: reduceMotion, distance: 28))
            }
            .multilineTextAlignment(.center)

            HStack(spacing: 4) {
                ForEach(Step.allCases, id: \.rawValue) { item in
                    Capsule()
                        .fill(item.rawValue <= step.rawValue ? Palette.accent : Palette.accent.opacity(0.17))
                        .frame(width: item == step ? 24 : 11, height: 4)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("创建旅行进度")
            .accessibilityValue("\(step.rawValue + 1) / \(Step.allCases.count)")
        }
        .frame(maxWidth: 440)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    private var details: some View {
        Group {
            Section("旅行资料") {
                TextField("例如：东京周末", text: $draft.trip.title)
                    .accessibilityLabel("旅行名称")
                    .textInputAutocapitalization(.sentences)
                TextField("备注（选填）", text: overview(\.notes), axis: .vertical).lineLimit(2...5)
            }
            Section("封面") { CoverEditor(trip: $draft.trip) }
        }
    }

    private var places: some View {
        Group {
            Section("始发地") {
                PlaceEditor(title: "出发城市", place: overview(\.origin), supportsAddress: false)
                ZoneLink(title: "出发时区", zoneID: overview(\.originZoneID))
            }
            Section("目的地") {
                PlaceEditor(title: "目的地", place: overview(\.destination), supportsAddress: false)
                ZoneLink(title: "旅行时区", zoneID: $draft.trip.zoneID)
            }
        }
        .onChange(of: draft.origin.zoneID) { _, zone in
            if let zone { updateOverview { $0.originZoneID = zone } }
        }
        .onChange(of: draft.destination) { _, destination in
            draft.trip.destination = destination.label
            if let zone = destination.zoneID { draft.trip.zoneID = zone }
        }
        .onChange(of: draft.originZone.identifier) { previous, next in
            draft.departure = movingWallTime(draft.departure, from: previous.travelZone, to: next.travelZone)
        }
    }

    private var transport: some View {
        Group {
            Section("主要出行方式") {
                Picker("交通方式", selection: $draft.selectedMode) {
                    Text("稍后安排").tag(nil as TravelMode?)
                    ForEach(TravelMode.allCases) { mode in
                        Label(mode.label, systemImage: mode.icon).tag(Optional(mode))
                    }
                }
                .pickerStyle(.navigationLink)
            }
            if let mode = draft.selectedMode {
                Section("乘车或出发地点") {
                    PlaceEditor(title: "出发地点", place: alternatePlace(\.boardingOrigin, fallback: draft.origin))
                    PlaceEditor(title: "到达地点", place: alternatePlace(\.boardingDestination, fallback: draft.destination))
                }
                if let serviceLabel = mode.serviceLabel {
                    Section("班次资料") {
                        TextField("\(serviceLabel)（选填）", text: $draft.service)
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        TextField("航站楼、站台或检票口（选填）", text: $draft.boarding)
                    }
                }
            }
        }
        .onChange(of: draft.selectedMode) { _, mode in
            if let mode { draft.transportReminderMinutes = mode.suggestedLead }
            if mode?.serviceLabel == nil { draft.service = ""; draft.boarding = "" }
        }
        .onChange(of: draft.originZone.identifier) { previous, next in
            draft.departure = movingWallTime(draft.departure, from: previous.travelZone, to: next.travelZone)
        }
        .onChange(of: draft.destinationZone.identifier) { previous, next in
            if let arrival = draft.arrival {
                draft.arrival = movingWallTime(arrival, from: previous.travelZone, to: next.travelZone)
            }
        }
    }

    private var dates: some View {
        Group {
            Section("旅行日期") {
                DatePicker("开始日", selection: tripDate(\.start), displayedComponents: .date)
                DatePicker("结束日", selection: tripDate(\.end),
                           in: draft.trip.start.date(in: .gmt)..., displayedComponents: .date)
            }
            .environment(\.calendar, TravelDay.calendar(.gmt))
            .environment(\.timeZone, .gmt)
            if let mode = draft.selectedMode {
                Section("\(mode.label)时间") {
                    Toggle("已确定出发时间", isOn: $draft.planTransportTime)
                    if draft.planTransportTime {
                        DatePicker("出发 · \(draft.originZone.identifier.zoneLabel)", selection: $draft.departure,
                                   in: firstDeparture...lastDeparture, displayedComponents: [.date, .hourAndMinute])
                            .environment(\.timeZone, draft.originZone)
                            .environment(\.calendar, TravelDay.calendar(draft.originZone))
                        Toggle("添加到达时间", isOn: includesArrival)
                        if draft.arrival != nil {
                            DatePicker("到达 · \(draft.destinationZone.identifier.zoneLabel)", selection: arrivalDate,
                                       displayedComponents: [.date, .hourAndMinute])
                                .environment(\.timeZone, draft.destinationZone)
                                .environment(\.calendar, TravelDay.calendar(draft.destinationZone))
                        }
                    }
                }
                if draft.planTransportTime {
                    Section("出发提醒") {
                        Toggle("发送出发通知", isOn: $draft.transportReminderOn)
                        if draft.transportReminderOn {
                            LeadTimePicker(title: "通知提前", minutes: $draft.transportReminderMinutes,
                                           customMode: Binding(
                                            get: { draft.transportCustomReminder ?? !LeadTimePicker.standardPresets.contains(draft.transportReminderMinutes) },
                                            set: { draft.transportCustomReminder = $0 }
                                           ))
                        }
                        Toggle("用实时活动显示倒计时", isOn: $draft.enableLive)
                        if draft.enableLive {
                            LeadTimePicker(title: "倒计时提前", minutes: $draft.transportLiveMinutes,
                                           presets: [5, 15, 30, 45, 60, 90, 120, 180])
                        }
                    }
                }
            }
        }
    }

    private var daily: some View {
        Group {
            Section("选择一天") {
                Picker("第几天", selection: Binding(
                    get: { day },
                    set: { selectedDay = $0 }
                )) {
                    ForEach(Array(draft.trip.days.enumerated()), id: \.element.id) { number, date in
                        Text("第 \(number + 1) 天 · \(date.display("M月d日 EEE"))").tag(date)
                    }
                }
            }
            Section(day.display("M月d日 EEEE")) {
                if let first = draft.transportStop, first.day == day {
                    summaryRow(first)
                }
                let items = draft.trip.stops(on: day, timed: true) + draft.trip.stops(on: day, timed: false)
                ForEach(items) { stop in
                    Button {
                        editing = EventSheet(day: day, stop: stop)
                    } label: {
                        summaryRow(stop)
                    }
                    .swipeActions {
                        Button("移除", role: .destructive) {
                            draft.trip.stops.removeAll { $0.id == stop.id }
                            store.saveWizardDraft(draft)
                        }
                    }
                }
                Button("添加当天安排", systemImage: "plus.circle.fill") {
                    editing = EventSheet(day: day, stop: nil)
                }
                if day == draft.trip.end, let outgoing = draft.transportStop?.journey,
                   !items.contains(where: { $0.journey?.destination.label == outgoing.origin.label }) {
                    Button("添加返程", systemImage: "arrow.turn.up.left") { addReturn(outgoing, on: day) }
                }
                if items.isEmpty, draft.transportStop?.day != day {
                    Text("可以跳过，创建后再补行程。").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var review: some View {
        let travel = draft.finishedTrip()
        return Group {
            Section("旅行概览") {
                LabeledContent("名称", value: travel.title)
                LabeledContent("路线", value: "\(draft.origin.label) → \(draft.destination.label)")
                LabeledContent("日期", value: travel.dateRange)
                if let transport = draft.transportStop { summaryRow(transport) }
            }
            Section("每日安排") {
                ForEach(travel.days) { date in
                    let count = travel.stops.filter { $0.day == date }.count
                    LabeledContent(date.display("M月d日 EEE"), value: count == 0 ? "自由安排" : "\(count) 项")
                }
            }
            Section("额外准备") {
                Toggle("加入行前清单模板", isOn: $draft.includeChecklist)
            }
        }
    }

    private var navigation: some View {
        VStack(spacing: 9) {
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    if step != .details {
                        GlassIconButton(icon: "chevron.left", title: "上一步") { move(-1) }
                    }
                    Button {
                        if step == .review { finish() }
                        else if validateStep() { move(1) }
                    } label: {
                        Text(step == .review ? "创建旅行" : "继续")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 29)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background {
            LinearGradient(colors: [Palette.background.opacity(0.02), Palette.background.opacity(0.94)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private func addReturn(_ outgoing: JourneySegment, on day: TravelDay) {
        var stop = Stop(day: day, zoneID: draft.destinationZone.identifier)
        stop.kind = outgoing.mode.stopKind
        stop.title = "返程"
        stop.start = day.at(hour: 17, in: draft.destinationZone)
        stop.arrivalZoneID = draft.originZone.identifier
        stop.journey = JourneySegment(mode: outgoing.mode, origin: outgoing.destination, destination: outgoing.origin)
        editing = EventSheet(day: day, stop: nil, seed: stop)
    }

    private func summaryRow(_ stop: Stop) -> some View {
        HStack(spacing: 10) {
            Image(systemName: stop.displayIcon).foregroundStyle(Palette.kind(stop.kind))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(stop.title).foregroundStyle(.primary)
                if let route = stop.routeText { Text(route).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Text(stop.timeLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private func overview<Value>(_ key: WritableKeyPath<TripOverview, Value>) -> Binding<Value> {
        Binding(
            get: { (draft.trip.overview ?? TripOverview(originZoneID: draft.trip.zoneID))[keyPath: key] },
            set: { value in updateOverview { $0[keyPath: key] = value } }
        )
    }

    private func updateOverview(_ update: (inout TripOverview) -> Void) {
        var data = draft.trip.overview ?? TripOverview(originZoneID: draft.trip.zoneID)
        update(&data)
        draft.trip.overview = data
    }

    private func alternatePlace(_ key: WritableKeyPath<TripWizardDraft, TravelPlace?>,
                                fallback: TravelPlace) -> Binding<TravelPlace> {
        Binding(get: { draft[keyPath: key] ?? fallback }, set: { draft[keyPath: key] = $0 })
    }

    private var firstDeparture: Date { draft.trip.start.date(in: draft.originZone, hour: 0) }
    private var lastDeparture: Date {
        draft.trip.end.adding(1).date(in: draft.originZone, hour: 0).addingTimeInterval(-1)
    }

    private func tripDate(_ key: WritableKeyPath<Trip, TravelDay>) -> Binding<Date> {
        Binding(
            get: { draft.trip[keyPath: key].date(in: .gmt) },
            set: { date in
                draft.trip[keyPath: key] = TravelDay(date, in: .gmt)
                if draft.trip.end < draft.trip.start { draft.trip.end = draft.trip.start }
                if !(firstDeparture...lastDeparture).contains(draft.departure) {
                    draft.departure = draft.trip.start.at(hour: 9, in: draft.originZone)
                }
            }
        )
    }

    private var includesArrival: Binding<Bool> {
        Binding(
            get: { draft.arrival != nil },
            set: { draft.arrival = $0 ? draft.departure.addingTimeInterval(2 * 3600) : nil }
        )
    }

    private var arrivalDate: Binding<Date> {
        Binding(get: { draft.arrival ?? draft.departure }, set: { draft.arrival = $0 })
    }

    private func movingWallTime(_ date: Date, from previous: TimeZone, to next: TimeZone) -> Date {
        let details = TravelDay.calendar(previous).dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return TravelDay.calendar(next).date(from: details) ?? date
    }

    private func move(_ offset: Int) {
        guard Step(rawValue: draft.step + offset) != nil else { return }
        direction = offset > 0 ? 1 : -1
        let animation: Animation = reduceMotion ? .easeInOut(duration: 0.20) : .spring(duration: 0.62, bounce: 0.14)
        withAnimation(animation) { draft.step += offset }
        store.saveWizardDraft(draft)
    }

    private func validateStep() -> Bool {
        confirmConflicts = false
        switch step {
        case .details where draft.trip.title.trimmed.isEmpty:
            warning = "请为这趟旅行取个名字。"
        case .places where draft.origin.label.isEmpty || draft.destination.label.isEmpty:
            warning = "请填写始发地和目的地。"
        case .dates where draft.trip.end >= draft.trip.start.adding(366):
            warning = "一趟旅行最多安排 366 天。"
        case .dates where draft.selectedMode != nil && draft.planTransportTime
            && draft.arrival.map({ $0 <= draft.departure }) == true:
            warning = "到达时刻必须晚于出发。请检查日期和时区。"
        case .dates where draft.selectedMode != nil && draft.planTransportTime
            && draft.arrival.map({ TravelDay($0, in: draft.destinationZone) > draft.trip.end }) == true:
            warning = "当地到达日期晚于旅行结束日，请延长旅行日期或核对到达时间。"
        case .dates where draft.trip.stops.contains(where: { !draft.trip.contains($0.day) }):
            warning = "新日期范围外还有安排。请先恢复原日期并移动这些事项。"
        case .dates where draft.transportReminderOn
            && draft.selectedMode != nil && draft.planTransportTime
            && !(1...10080).contains(draft.transportReminderMinutes):
            warning = "请输入 1 至 10080 分钟的提前提醒时间。"
        case .dates where draft.enableLive && draft.selectedMode != nil && draft.planTransportTime
            && !(1...180).contains(draft.transportLiveMinutes):
            warning = "实时活动请设置为开始前 1 至 180 分钟。"
        default:
            return true
        }
        return false
    }

    private func finish() {
        let travel = draft.finishedTrip()
        let conflicts = travel.stops.contains { !travel.conflicts(with: $0).isEmpty }
        let expired = draft.transportStop?.reminders.contains {
            guard let transport = draft.transportStop, let date = $0.fireDate(for: transport) else { return false }
            return date <= .now
        } ?? false
        if conflicts || expired {
            confirmConflicts = true
            warning = conflicts ? "有安排的时间重叠。你可以返回调整日期和时间，也可以保留现有安排。"
                                : "首段交通的提醒时刻已过。可以调整出发时间或继续创建。"
        } else {
            commit()
        }
    }

    private func commit() {
        let trip = draft.finishedTrip()
        if store.save(trip, requestPermission: trip.stops.contains { !$0.reminders.isEmpty }) {
            store.clearWizardDraft()
            saved(trip)
            dismiss()
        }
    }
}

struct LeadTimePicker: View {
    static let standardPresets = [5, 15, 30, 45, 60, 90, 120, 180, 1440]

    let title: String
    @Binding private var minutes: Int
    private let presets: [Int]
    private let isDuration: Bool
    private let customMode: Binding<Bool>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var localCustom: Bool
    @State private var previousPreset: Int
    @State private var previousCustom: Int?
    @FocusState private var editingMinutes: Bool

    init(title: String, minutes: Binding<Int>, presets: [Int] = LeadTimePicker.standardPresets,
         isDuration: Bool = false, customMode: Binding<Bool>? = nil) {
        self.title = title
        _minutes = minutes
        self.presets = presets
        self.isDuration = isDuration
        self.customMode = customMode
        let value = minutes.wrappedValue
        _localCustom = State(initialValue: !presets.contains(value))
        _previousPreset = State(initialValue: presets.min {
            abs(Double($0) - Double(value)) < abs(Double($1) - Double(value))
        } ?? value)
    }

    private var isCustom: Bool { customMode?.wrappedValue ?? localCustom }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Toggle(isDuration ? "自定义分钟数" : "自定义提前",
                   isOn: Binding(get: { isCustom }, set: useCustom))
            if isCustom {
                HStack {
                    Text(title)
                    Spacer()
                    TextField("分钟数", value: $minutes, format: .number)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numberPad)
                        .focused($editingMinutes)
                        .accessibilityLabel("自定义分钟数")
                    Text("分钟").foregroundStyle(.secondary)
                }
                .transition(.opacity)
            } else {
                Picker(isDuration ? "常用时长" : "常用提前时间", selection: $minutes) {
                    ForEach(presets, id: \.self) { value in
                        Text(value == 1440 && !isDuration ? "1 天" : "\(value) 分钟").tag(value)
                    }
                }
                .pickerStyle(.menu)
                .transition(.opacity)
            }
        }
        .onChange(of: minutes) { _, value in
            if !isCustom && presets.contains(value) { previousPreset = value }
        }
    }

    private func useCustom(_ enabled: Bool) {
        if !enabled { editingMinutes = false }
        withAnimation(reduceMotion ? .easeOut(duration: 0.16) : .snappy(duration: 0.31)) {
            if let customMode { customMode.wrappedValue = enabled }
            else { localCustom = enabled }
            if enabled {
                if let previousCustom { minutes = previousCustom }
            } else {
                previousCustom = minutes
                minutes = previousPreset
            }
        }
        if enabled {
            Task { @MainActor in
                await Task.yield()
                if isCustom { editingMinutes = true }
            }
        }
    }
}
