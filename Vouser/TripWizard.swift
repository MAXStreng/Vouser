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
    @State private var checklistEditor: ChecklistRoute?
    @State private var warning: String?
    @State private var confirmConflicts = false
    @State private var direction: CGFloat = 1

    private struct EventSheet: Identifiable {
        let id = UUID()
        let day: TravelDay
        let stop: Stop?
        var seed: Stop? = nil
    }

    private struct ChecklistRoute: Identifiable {
        let id = UUID()
        let item: ChecklistItem?
    }

    private enum Step: String, Hashable {
        case name, cover, origin, destination, mode, boardingOrigin, boardingDestination, service
        case dates, departure, arrival, reminder, liveActivity, days, review, checklist

        var title: String {
            switch self {
            case .name: L("给旅行取个名字", "Name Your Trip")
            case .cover: L("选择旅行封面", "Choose a Cover")
            case .origin: L("从哪里出发？", "Departing From?")
            case .destination: L("去哪里旅行？", "Where Are You Going?")
            case .mode: L("怎么去？", "How Will You Travel?")
            case .boardingOrigin: L("在哪里出发？", "Departure Point?")
            case .boardingDestination: L("在哪里到达？", "Arrival Point?")
            case .service: L("补充班次信息", "Add Service Details")
            case .dates: L("安排旅行日期", "Pick Travel Dates")
            case .departure: L("什么时候出发？", "When Do You Depart?")
            case .arrival: L("什么时候到达？", "When Do You Arrive?")
            case .reminder: L("设置出发通知", "Departure Alert")
            case .liveActivity: L("设置出发倒计时", "Live Countdown")
            case .days: L("安排每一天", "Plan Each Day")
            case .review: L("核对旅行计划", "Review Your Trip")
            case .checklist: L("添加旅行清单", "Add a Checklist")
            }
        }

        var subtitle: String {
            switch self {
            case .name: L("填写一个旅行名称，也可以留一句备注。", "Give this trip a title and an optional note.")
            case .cover: L("选一个配色，或从相册选张照片。", "Pick a color theme or a photo from your library.")
            case .origin: L("选择出发城市，并核对出发地时区。", "Choose your departure city and confirm its time zone.")
            case .destination: L("选择目的地，并核对行程使用的时区。", "Choose your destination and confirm its local time zone.")
            case .mode: L("选择第一段交通方式，或之后再安排。", "Pick your first leg of travel, or skip for later.")
            case .boardingOrigin: L("可以沿用出发城市，也可以改成具体机场、车站或地址。", "Keep the city or enter the exact airport, station, or address.")
            case .boardingDestination: L("可以沿用目的地，也可以填写具体到达地点。", "Keep the destination or enter the arrival terminal/station.")
            case .service: L("班次、航站楼或站台都可以稍后补充。", "Flight/train numbers, terminals, or gates can be added anytime.")
            case .dates: L("只需要确定旅行的第一天和最后一天。", "Just pick your start and return dates.")
            case .departure: L("出发时间使用出发地的当地日期和时刻。", "Uses your departure city's local date and time.")
            case .arrival: L("到达时间可留空，跨日抵达时请选择当地日期。", "Optional — choose destination local date for overnight trips.")
            case .reminder: L("决定是否在出发前收到通知。", "Decide whether to receive an alert before departure.")
            case .liveActivity: L("可以在锁屏和灵动岛显示出发倒计时。", "Show a departure countdown on Lock Screen and Dynamic Island.")
            case .days: L("选一天添加安排，时间未定也可以先记下。", "Pick any day to add stops — even unscheduled ones.")
            case .review: L("确认路线、时间和每日安排。", "Review routes, dates, and daily plans.")
            case .checklist: L("为这趟旅行添加行前或途中项目。也可以创建后再补。", "Add pre-trip or on-trip tasks now or after creating the trip.")
            }
        }

        var artwork: Int {
            switch self {
            case .name, .cover: 0
            case .origin, .destination: 1
            case .mode, .boardingOrigin, .boardingDestination, .service: 2
            case .dates, .departure, .arrival, .reminder, .liveActivity: 3
            case .days, .checklist: 4
            case .review: 5
            }
        }

        static func fromLegacyIndex(_ index: Int) -> Self {
            switch index {
            case 1: .origin
            case 2: .mode
            case 3: .dates
            case 4: .days
            case 5: .review
            default: .name
            }
        }
    }

    init(draft: TripWizardDraft, saved: @escaping (Trip) -> Void) {
        _draft = State(initialValue: draft)
        self.saved = saved
    }

    private var steps: [Step] {
        var result: [Step] = [.name, .cover, .origin, .destination, .mode]
        if let mode = draft.selectedMode {
            result.append(contentsOf: [.boardingOrigin, .boardingDestination])
            if mode.serviceLabel != nil { result.append(.service) }
        }
        result.append(.dates)
        if draft.selectedMode != nil {
            result.append(.departure)
            if draft.planTransportTime { result.append(contentsOf: [.arrival, .reminder, .liveActivity]) }
        }
        result.append(contentsOf: [.days, .review, .checklist])
        return result
    }

    private var step: Step {
        let requested = draft.flowStep.flatMap { Step(rawValue: $0) } ?? Step.fromLegacyIndex(draft.step)
        return steps.contains(requested) ? requested : .mode
    }

    private var stepIndex: Int { steps.firstIndex(of: step) ?? 0 }
    private var day: TravelDay {
        selectedDay.flatMap { draft.trip.contains($0) ? $0 : nil } ?? draft.trip.start
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                heading
                ZStack {
                    stepBody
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
                    var updated = draft
                    updated.trip.save(stop)
                    guard store.saveWizardDraft(updated) else { return false }
                    draft = updated
                    return true
                }
            }
            .sheet(item: $checklistEditor) { route in
                ChecklistEntry(item: route.item) { item in
                    updateDraftChecklist { trip in
                        if let index = trip.checklist.firstIndex(where: { $0.id == item.id }) {
                            trip.checklist[index] = item
                        } else {
                            trip.checklist.append(item)
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled()
        .sensoryFeedback(.selection, trigger: draft.flowStep)
        .onChange(of: draft.origin) { _, origin in
            if let zone = origin.zoneID { updateOverview { $0.originZoneID = zone } }
        }
        .onChange(of: draft.destination) { _, destination in
            draft.trip.destination = destination.label
            if let zone = destination.zoneID { draft.trip.zoneID = zone }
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
        .onChange(of: step, initial: true) { _, current in
            if current == .checklist, draft.includeChecklist {
                updateDraftChecklist { $0.addPreparationTemplate() }
            }
        }
        .onChange(of: phase) { _, current in
            if current == .background { store.saveWizardDraft(draft) }
        }
    }

    private var stepForm: some View {
        Form {
            switch step {
            case .name: namePage
            case .cover: coverPage
            case .origin: originPage
            case .destination: destinationPage
            case .mode: modePage
            case .boardingOrigin: boardingOriginPage
            case .boardingDestination: boardingDestinationPage
            case .service: servicePage
            case .dates: EmptyView()
            case .departure: departurePage
            case .arrival: arrivalPage
            case .reminder: reminderPage
            case .liveActivity: liveActivityPage
            case .days: daily
            case .review: review
            case .checklist: checklistPage
            }
        }
        .contentMargins(.top, 9, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder private var stepBody: some View {
        if step == .dates {
            WizardDateRangePage(start: draft.trip.start, end: draft.trip.end, onChange: applyDateRange)
        } else {
            stepForm
        }
    }

    private var heading: some View {
        VStack(spacing: 10) {
            WizardArtwork(step: step.artwork, reduceMotion: reduceMotion)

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
                ForEach(Array(steps.enumerated()), id: \.element) { index, item in
                    Capsule()
                        .fill(index <= stepIndex ? Palette.accent : Palette.accent.opacity(0.17))
                        .frame(width: item == step ? 18 : 7, height: 4)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("创建旅行进度")
            .accessibilityValue("\(stepIndex + 1) / \(steps.count)")
        }
        .frame(maxWidth: 440)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    private var namePage: some View {
        Section("旅行资料") {
            TextField("例如：东京周末", text: $draft.trip.title)
                .accessibilityLabel("旅行名称")
                .textInputAutocapitalization(.sentences)
            TextField("备注（选填）", text: overview(\.notes), axis: .vertical).lineLimit(2...5)
        }
    }

    private var coverPage: some View {
        Section("封面") { CoverEditor(trip: $draft.trip) }
    }

    private var originPage: some View {
        Section("始发地") {
            PlaceEditor(title: "出发城市", place: overview(\.origin), supportsAddress: false)
            ZoneLink(title: "出发时区", zoneID: overview(\.originZoneID), date: draft.departure)
        }
    }

    private var destinationPage: some View {
        Section("目的地") {
            PlaceEditor(title: "目的地", place: overview(\.destination), supportsAddress: false)
            ZoneLink(title: "旅行时区", zoneID: $draft.trip.zoneID, date: draft.trip.start.date(in: draft.trip.zone))
        }
    }

    private var modePage: some View {
        Section("主要出行方式") {
            Picker("交通方式", selection: $draft.selectedMode) {
                Text("稍后安排").tag(nil as TravelMode?)
                ForEach(TravelMode.allCases) { mode in
                    Label(mode.label, systemImage: mode.icon).tag(Optional(mode))
                }
            }
            .pickerStyle(.navigationLink)
        }
    }

    private var boardingOriginPage: some View {
        Section("出发地点") {
            PlaceEditor(title: "出发地点", place: alternatePlace(\.boardingOrigin, fallback: draft.origin))
        }
    }

    private var boardingDestinationPage: some View {
        Section("到达地点") {
            PlaceEditor(title: "到达地点", place: alternatePlace(\.boardingDestination, fallback: draft.destination))
        }
    }

    private var servicePage: some View {
        let baseService = draft.selectedMode?.serviceLabel ?? L("班次", "Service No.")
        return Section("班次资料") {
            TextField(L("\(baseService)（选填）", "\(baseService) (Optional)"), text: $draft.service)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
            TextField("航站楼、站台或检票口（选填）", text: $draft.boarding)
        }
    }

    private var departurePage: some View {
        Section("出发时间") {
            Toggle("已确定出发时间", isOn: $draft.planTransportTime)
            if draft.planTransportTime {
                DatePicker(L("出发 · \(draft.originZone.identifier.zoneLabel)", "Depart · \(draft.originZone.identifier.zoneLabel)"),
                           selection: $draft.departure,
                           in: firstDeparture...lastDeparture, displayedComponents: [.date, .hourAndMinute])
                    .environment(\.timeZone, draft.originZone)
                    .environment(\.calendar, TravelDay.calendar(draft.originZone))
            }
        }
    }

    private var arrivalPage: some View {
        Section("到达时间") {
            Toggle("添加到达时间", isOn: includesArrival)
            if draft.arrival != nil {
                DatePicker(L("到达 · \(draft.destinationZone.identifier.zoneLabel)", "Arrive · \(draft.destinationZone.identifier.zoneLabel)"),
                           selection: arrivalDate,
                           displayedComponents: [.date, .hourAndMinute])
                    .environment(\.timeZone, draft.destinationZone)
                    .environment(\.calendar, TravelDay.calendar(draft.destinationZone))
            }
        }
    }

    private var reminderPage: some View {
        Section("出发通知") {
            Toggle("发送出发通知", isOn: $draft.transportReminderOn)
            if draft.transportReminderOn {
                LeadTimePicker(title: "通知提前", minutes: $draft.transportReminderMinutes,
                               customMode: Binding(
                                get: { draft.transportCustomReminder ?? !LeadTimePicker.standardPresets.contains(draft.transportReminderMinutes) },
                                set: { draft.transportCustomReminder = $0 }
                               ))
            }
        }
    }

    private var liveActivityPage: some View {
        Section("实时活动") {
            Toggle("用实时活动显示倒计时", isOn: $draft.enableLive)
            if draft.enableLive {
                LeadTimePicker(title: "倒计时提前", minutes: $draft.transportLiveMinutes,
                               presets: [5, 15, 30, 45, 60, 90, 120, 180])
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
                        Text(L("第 \(number + 1) 天 · \(date.display("M月d日 EEE"))",
                               "Day \(number + 1) · \(date.display("M月d日 EEE"))")).tag(date)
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
        return Section("旅行概览") {
            LabeledContent("名称", value: travel.title)
            LabeledContent("路线", value: "\(draft.origin.label) → \(draft.destination.label)")
            LabeledContent("日期", value: travel.dateRange)
            LabeledContent("安排", value: L("\(travel.stops.count) 项", "\(travel.stops.count) stops"))
            if let transport = draft.transportStop { summaryRow(transport) }
        }
    }

    private var checklistPage: some View {
        Group {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("清单项目").font(.headline)
                        Text(L("\(draft.trip.checklist.count) 项", "\(draft.trip.checklist.count) items")).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    ChecklistAddMenu(
                        add: { checklistEditor = ChecklistRoute(item: nil) },
                        useTemplate: { group in
                            updateDraftChecklist { $0.addPreparationTemplate(group) }
                        }
                    )
                }
                if draft.trip.checklist.isEmpty {
                    Text("点按加号添加项目或使用准备模板。").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            ForEach(ChecklistPhase.allCases) { phase in
                let items = draft.trip.checklist.filter { $0.phase == phase }
                if !items.isEmpty {
                    Section(phase.label) {
                        ForEach(items) { item in
                            Button {
                                checklistEditor = ChecklistRoute(item: item)
                            } label: {
                                LabeledContent(item.title, value: item.groupTitle)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button("移除", role: .destructive) {
                                    updateDraftChecklist { $0.checklist.removeAll { $0.id == item.id } }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @discardableResult
    private func updateDraftChecklist(_ update: (inout Trip) -> Void) -> Bool {
        var next = draft
        update(&next.trip)
        next.includeChecklist = false
        guard store.saveWizardDraft(next) else { return false }
        draft = next
        return true
    }

    private var navigation: some View {
        VStack(spacing: 9) {
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    if stepIndex > 0 {
                        GlassIconButton(icon: "chevron.left", title: "上一步") { move(-1) }
                    }
                    Button {
                        if step == .checklist { finish() }
                        else if validateStep() { move(1) }
                    } label: {
                        Text(LocalizedStringKey(step == .checklist ? "创建旅行" : "继续"))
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

    private func applyDateRange(_ newStart: TravelDay, _ newEnd: TravelDay) {
        draft.trip.start = min(newStart, newEnd)
        draft.trip.end = max(newStart, newEnd)
        if !(firstDeparture...lastDeparture).contains(draft.departure) {
            draft.departure = draft.trip.start.at(hour: 9, in: draft.originZone)
        }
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
        let flow = steps
        let next = stepIndex + offset
        guard flow.indices.contains(next) else { return }
        direction = offset > 0 ? 1 : -1
        let animation: Animation = reduceMotion ? .easeInOut(duration: 0.20) : .spring(duration: 0.62, bounce: 0.14)
        withAnimation(animation) { draft.flowStep = flow[next].rawValue }
        store.saveWizardDraft(draft)
    }

    private func validateStep() -> Bool {
        confirmConflicts = false
        switch step {
        case .name where draft.trip.title.trimmed.isEmpty:
            warning = L("请为这趟旅行取个名字。", "Please enter a name for this trip.")
        case .origin where draft.origin.coordinates == nil:
            warning = L("请在地图上选择始发地，以便计算路线与时区。", "Select a departure location on the map for routing & time zone.")
        case .destination where draft.destination.coordinates == nil:
            warning = L("请在地图上选择目的地，以便计算路线与时区。", "Select a destination on the map for routing & time zone.")
        case .boardingOrigin where (draft.boardingOrigin ?? draft.origin).coordinates == nil:
            warning = L("请在地图上选择出发地点。", "Select a departure point on the map.")
        case .boardingDestination where (draft.boardingDestination ?? draft.destination).coordinates == nil:
            warning = L("请在地图上选择到达地点。", "Select an arrival point on the map.")
        case .dates where draft.trip.end >= draft.trip.start.adding(366):
            warning = L("一趟旅行最多安排 366 天。", "Trips can span up to 366 days.")
        case .dates where draft.trip.stops.contains(where: { !draft.trip.contains($0.day) }):
            warning = L("新日期范围外还有安排。请先恢复原日期并移动这些事项。", "Some stops fall outside the new dates. Move them before shortening the trip.")
        case .arrival where draft.arrival.map({ $0 <= draft.departure }) == true:
            warning = L("到达时刻必须晚于出发。请检查日期和时区。", "Arrival must be after departure. Check dates and time zones.")
        case .arrival where draft.arrival.map({ TravelDay($0, in: draft.destinationZone) > draft.trip.end }) == true:
            warning = L("当地到达日期晚于旅行结束日，请延长旅行日期或核对到达时间。", "Local arrival date is after the trip end date. Extend the trip or adjust arrival.")
        case .reminder where draft.transportReminderOn && !(1...10080).contains(draft.transportReminderMinutes):
            warning = L("请输入 1 至 10080 分钟的提前提醒时间。", "Enter a reminder lead time between 1 and 10080 minutes.")
        case .liveActivity where draft.enableLive && !(1...180).contains(draft.transportLiveMinutes):
            warning = L("实时活动请设置为开始前 1 至 180 分钟。", "Live Activity lead time must be 1 to 180 minutes.")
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
            warning = conflicts
                ? L("有安排的时间重叠。你可以返回调整日期和时间，也可以保留现有安排。", "Some stops overlap in time. You can adjust dates or keep as is.")
                : L("首段交通的提醒时刻已过。可以调整出发时间或继续创建。", "The departure alert is already in the past. Adjust departure or continue anyway.")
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

private struct WizardDateRangePage: View {
    let start: TravelDay
    let end: TravelDay
    var onChange: (TravelDay, TravelDay) -> Void

    @State private var anchor: TravelDay?
    @State private var windowStart: Date

    private static let calendar = TravelDay.calendar(.gmt)
    private static let weekdays = ["一", "二", "三", "四", "五", "六", "日"]

    init(start: TravelDay, end: TravelDay, onChange: @escaping (TravelDay, TravelDay) -> Void) {
        self.start = start
        self.end = end
        self.onChange = onChange
        let calendar = TravelDay.calendar(.gmt)
        let now = Date()
        let currentMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        _windowStart = State(initialValue: currentMonth)
    }

    private var months: [Date] {
        (0..<36).compactMap { Self.calendar.date(byAdding: .month, value: $0, to: windowStart) }
    }

    private var startMonth: Date? {
        let source = start.date(in: .gmt)
        return Self.calendar.date(from: Self.calendar.dateComponents([.year, .month], from: source))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    rangeHeader
                    LazyVStack(alignment: .leading, spacing: 24, pinnedViews: [.sectionHeaders]) {
                        Section {
                            ForEach(months, id: \.self) { month in
                                monthView(month).id(month)
                            }
                        } header: {
                            weekdayHeader
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity)
                                .background(.ultraThinMaterial, in: .rect(cornerRadius: 12))
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .onAppear {
                let today = TravelDay(Date(), in: .current)
                if end < today {
                    onChange(today, today.adding(2))
                    anchor = nil
                } else if start < today {
                    onChange(today, max(today, end))
                    anchor = nil
                }
                guard let startMonth else { return }
                Task { @MainActor in
                    await Task.yield()
                    proxy.scrollTo(startMonth, anchor: .top)
                }
            }
        }
    }

    private var rangeHeader: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("已选日期")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                Text(start.display("yyyy年M月d日"))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Palette.ink)
                Text("→ " + end.display("yyyy年M月d日"))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Palette.ink)
            }
            Spacer(minLength: 8)
            Text(L("\(dayCount) 天", "\(dayCount) days"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Palette.accent.opacity(0.12), in: .capsule)
        }
        .padding(14)
        .background(Palette.surface.opacity(0.72), in: .rect(cornerRadius: 19))
        .overlay {
            RoundedRectangle(cornerRadius: 19).strokeBorder(Palette.edge)
        }
        .accessibilityElement(children: .combine)
    }

    private var weekdayHeader: some View {
        let symbols = [
            L("一", "M"), L("二", "T"), L("三", "W"),
            L("四", "T"), L("五", "F"), L("六", "S"), L("日", "S")
        ]
        return HStack(spacing: 0) {
            ForEach(Array(symbols.enumerated()), id: \.offset) { _, weekday in
                Text(weekday)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    private func monthView(_ month: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(month.travelText("yyyy年M月", in: .gmt))
                .font(.headline)
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 2) {
                ForEach(Array(grid(for: month).enumerated()), id: \.offset) { _, row in
                    weekRow(row)
                }
            }
        }
    }

    private func grid(for month: Date) -> [[TravelDay?]] {
        let calendar = Self.calendar
        let components = calendar.dateComponents([.year, .month], from: month)
        guard let first = calendar.date(from: DateComponents(year: components.year, month: components.month, day: 1, hour: 12)),
              let range = calendar.range(of: .day, in: .month, for: first) else { return [] }
        let weekday = calendar.component(.weekday, from: first)
        let leading = (weekday + 5) % 7
        var cells: [TravelDay?] = Array(repeating: nil, count: leading)
        for day in 1...range.count {
            if let date = calendar.date(from: DateComponents(year: components.year, month: components.month, day: day, hour: 12)) {
                cells.append(TravelDay(date, in: .gmt))
            } else {
                cells.append(nil)
            }
        }
        while !cells.isEmpty && cells.count % 7 != 0 { cells.append(nil) }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<min($0 + 7, cells.count)]) }
    }

    private func weekRow(_ row: [TravelDay?]) -> some View {
        let today = TravelDay(Date(), in: .current)
        let selected = row.indices.filter { index in
            guard let day = row[index] else { return false }
            return day >= start && day <= end
        }
        let firstSelected = selected.first
        let lastSelected = selected.last
        return GeometryReader { proxy in
            let cellWidth = proxy.size.width / 7
            ZStack(alignment: .leading) {
                if let firstSelected, let lastSelected, firstSelected != lastSelected {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Palette.accent.opacity(0.16))
                        .frame(width: CGFloat(lastSelected - firstSelected + 1) * cellWidth, height: 38)
                        .offset(x: CGFloat(firstSelected) * cellWidth)
                }
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        dayCell(row[column], width: cellWidth, today: today)
                    }
                }
            }
        }
        .frame(height: 44)
    }

    @ViewBuilder
    private func dayCell(_ day: TravelDay?, width: CGFloat, today: TravelDay) -> some View {
        if let day {
            let isAvailable = day >= today
            let isEndpoint = day == start || day == end
            let isToday = day == today
            ZStack {
                if isEndpoint {
                    Circle().fill(Palette.accent).frame(width: 34, height: 34)
                }
                VStack(spacing: 2) {
                    Text("\(day.day)")
                        .font(.system(size: 16, weight: isEndpoint ? .semibold : .regular))
                        .foregroundStyle(isEndpoint ? Palette.background : (isAvailable ? Palette.ink : Palette.muted.opacity(0.55)))
                    Circle()
                        .fill(isEndpoint ? Palette.background.opacity(0.9) : Palette.accent)
                        .frame(width: 4, height: 4)
                        .opacity(isToday ? 1 : 0)
                }
            }
            .frame(width: width, height: 44)
            .opacity(isAvailable ? 1 : 0.48)
            .contentShape(Rectangle())
            .onTapGesture { if isAvailable { tap(day) } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(day.display("M月d日"))
            .accessibilityValue(isEndpoint ? L("已选", "Selected") : (isAvailable ? "" : L("不可选择", "Unavailable")))
            .accessibilityAddTraits(.isButton)
        } else {
            Color.clear.frame(width: width, height: 44)
        }
    }

    private var dayCount: Int {
        let calendar = Self.calendar
        let from = start.date(in: .gmt)
        let to = end.date(in: .gmt)
        return (calendar.dateComponents([.day], from: from, to: to).day ?? 0) + 1
    }

    private func tap(_ day: TravelDay) {
        guard day >= TravelDay(Date(), in: .current) else { return }
        if let anchor {
            onChange(min(anchor, day), max(anchor, day))
            self.anchor = nil
        } else {
            onChange(day, day)
            anchor = day
        }
    }
}

struct LeadTimePicker: View {
    static let standardPresets = [5, 15, 30, 45, 60, 90, 120, 180, 1440]

    let title: String
    @Binding private var minutes: Int
    private let presets: [Int]
    private let isDuration: Bool
    private let customTitle: String
    private let customMode: Binding<Bool>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var localCustom: Bool
    @State private var previousPreset: Int
    @State private var previousCustom: Int?
    @FocusState private var editingMinutes: Bool

    init(title: String, minutes: Binding<Int>, presets: [Int] = LeadTimePicker.standardPresets,
         isDuration: Bool = false, customTitle: String? = nil, customMode: Binding<Bool>? = nil) {
        self.title = title
        _minutes = minutes
        self.presets = presets
        self.isDuration = isDuration
        self.customTitle = customTitle ?? L(isDuration ? "自定义分钟数" : "自定义提前", isDuration ? "Custom Minutes" : "Custom Lead Time")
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
            Toggle(customTitle,
                   isOn: Binding(get: { isCustom }, set: useCustom))
            if isCustom {
                HStack {
                    Text(title)
                    Spacer()
                    TextField("分钟数", value: $minutes, format: .number)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numberPad)
                        .focused($editingMinutes)
                        .accessibilityLabel(customTitle)
                    Text("分钟").foregroundStyle(.secondary)
                }
                .transition(.opacity)
            } else {
                Picker(LocalizedStringKey(isDuration ? "常用时长" : "常用提前时间"), selection: $minutes) {
                    ForEach(presets, id: \.self) { value in
                        Text(value == 1440 && !isDuration ? L("1 天", "1 day") : L("\(value) 分钟", "\(value) min")).tag(value)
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
