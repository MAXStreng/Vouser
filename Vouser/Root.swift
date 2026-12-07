import SwiftUI

private enum VouserTab: Hashable, CaseIterable {
    case trips, home, map, checklist

    var title: String {
        switch self {
        case .trips: "旅行"
        case .home: "行程"
        case .map: "地图"
        case .checklist: "清单"
        }
    }

    var icon: String {
        switch self {
        case .trips: "suitcase.rolling"
        case .home: "point.topleft.down.to.point.bottomright.curvepath"
        case .map: "map"
        case .checklist: "checklist"
        }
    }
}

private enum VouserSheet: Identifiable {
    case tripEditor(UUID?)
    case stopEditor(UUID, TravelDay)
    case stopDetail(UUID, UUID)

    var id: String {
        switch self {
        case .tripEditor(let id): "trip-\(id?.uuidString ?? "new")"
        case .stopEditor(let id, let day): "stop-new-\(id)-\(day)"
        case .stopDetail(let trip, let stop): "detail-\(trip)-\(stop)"
        }
    }
}

struct VouserRoot: View {
    @Environment(TripStore.self) private var store
    @AppStorage("selectedTrip") private var selectedTrip = ""
    @State private var tab: VouserTab = .home
    @State private var sheet: VouserSheet?
    @State private var tripOptions = false
    @State private var mapDay: TravelDay?
    @State private var tripToDelete: Trip?
    @State private var notificationRoute = NotificationRoute.shared

    private var activeTrips: [Trip] { store.trips.filter { !$0.isHistorical } }

    private var primaryTrip: Trip? {
        if let id = UUID(uuidString: selectedTrip),
           let trip = activeTrips.first(where: { $0.id == id }) {
            return trip
        }
        let realTrips = activeTrips.filter { !$0.isExample }.sorted { $0.start < $1.start }
        return realTrips.first { $0.contains($0.today()) }
            ?? realTrips.first { $0.start > $0.today() }
            ?? realTrips.last
            ?? activeTrips.first
    }

    var body: some View {
        let trips = activeTrips.sorted(by: Trip.comesBeforeInList)
        let history = store.trips.filter(\.isHistorical).sorted {
            ($0.returnedAt ?? .distantPast, $0.id.uuidString) > ($1.returnedAt ?? .distantPast, $1.id.uuidString)
        }
        return TabView(selection: $tab) {
            Tab(VouserTab.trips.title, systemImage: VouserTab.trips.icon, value: VouserTab.trips) {
                TripsPage(trips: trips, history: history, current: primaryTrip?.id, add: newTrip, select: selectTrip,
                          edit: { sheet = .tripEditor($0.id) }, togglePin: togglePin,
                          archive: archiveTrip, restore: restoreTrip, requestDeletion: { tripToDelete = $0 })
                    .toolbarVisibility(.hidden, for: .tabBar)
            }

            Tab(VouserTab.home.title, systemImage: VouserTab.home.icon, value: VouserTab.home) {
                ZStack {
                    TravelBackground()
                    if let trip = primaryTrip {
                        Dashboard(trip: trip, addTrip: newTrip, showOptions: { tripOptions = true },
                                  showMap: { day in mapDay = day; tab = .map },
                                  addStop: { sheet = .stopEditor(trip.id, $0) },
                                  openStop: { sheet = .stopDetail(trip.id, $0) })
                            .id(trip.id)
                    } else {
                        VStack(spacing: 20) {
                            BrandMark()
                            EmptyTravelState(icon: "airplane", title: "安排第一趟旅行",
                                             message: "先选目的地和日期，再添加旅途中的每一站。")
                            Button("新建旅行", systemImage: "plus", action: newTrip)
                                .buttonStyle(.glassProminent)
                        }
                        .padding(22)
                    }
                }
                .toolbarVisibility(.hidden, for: .tabBar)
            }

            Tab(VouserTab.map.title, systemImage: VouserTab.map.icon, value: VouserTab.map) {
                Group {
                    if let trip = primaryTrip {
                        ItineraryMap(trip: trip, requestedDay: $mapDay) { stop in
                            sheet = .stopDetail(trip.id, stop)
                        }
                        .id(trip.id)
                    } else {
                        ZStack {
                            TravelBackground()
                            EmptyTravelState(icon: "map", title: "还没有可查看的地点",
                                             message: "创建旅行并添加地点后，即可在这里查看地图。")
                                .padding(22)
                        }
                    }
                }
                .toolbarVisibility(.hidden, for: .tabBar)
            }

            Tab(VouserTab.checklist.title, systemImage: VouserTab.checklist.icon, value: VouserTab.checklist) {
                Group {
                    if let trip = primaryTrip {
                        ChecklistPage(trip: trip).id(trip.id)
                    } else {
                        ZStack {
                            TravelBackground()
                            EmptyTravelState(icon: "checklist", title: "还没有行前清单",
                                             message: "新建一趟旅行即可开始准备。")
                                .padding(22)
                        }
                    }
                }
                .toolbarVisibility(.hidden, for: .tabBar)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VouserBottomBar(selection: $tab, trips: trips, current: primaryTrip?.id,
                            selectTrip: selectTrip, addTrip: newTrip)
        }
        .sheet(item: $sheet) { route in
            switch route {
            case .tripEditor(let id):
                if let id, let trip = store.trip(id) {
                    TripEditor(existing: trip, saved: selectTrip)
                } else {
                    TripWizard(draft: store.wizardDraft() ?? TripWizardDraft(), saved: selectTrip)
                }
            case .stopEditor(let id, let day):
                if let trip = store.trip(id) { StopEditor(trip: trip, day: day) }
            case .stopDetail(let tripID, let stopID):
                StopDetail(tripID: tripID, stopID: stopID)
            }
        }
        .confirmationDialog("旅行选项", isPresented: $tripOptions, titleVisibility: .visible) {
            if let trip = primaryTrip {
                Button("编辑旅行") { sheet = .tripEditor(trip.id) }
                Button("删除旅行", role: .destructive) { tripToDelete = trip }
            }
            Button("查看全部旅行") { tab = .trips }
            Button("取消", role: .cancel) {}
        }
        .alert("删除这趟旅行？", isPresented: Binding(
            get: { tripToDelete != nil },
            set: { if !$0 { tripToDelete = nil } }
        ), presenting: tripToDelete) { trip in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                if store.delete(trip.id), UUID(uuidString: selectedTrip) == trip.id {
                    selectedTrip = ""
                }
            }
        } message: { trip in
            Text("「\(trip.title)」的行程、清单、票券和提醒都会从设备移除。")
        }
        .alert("本机存储", isPresented: Binding(
            get: { store.storageError != nil },
            set: { if !$0 { store.storageError = nil } }
        )) {
            Button("好", role: .cancel) { store.storageError = nil }
        } message: {
            Text(store.storageError ?? "")
        }
        .onChange(of: primaryTrip?.id) { _, _ in mapDay = nil }
        .onOpenURL { url in
            guard url.scheme == "vouser", url.host == "stop",
                  let id = UUID(uuidString: url.lastPathComponent) else { return }
            notificationRoute.stopID = id
        }
        .onChange(of: notificationRoute.stopID, initial: true) { _, stopID in
            guard let stopID else { return }
            notificationRoute.stopID = nil
            if let trip = store.trip(containing: stopID) {
                if !trip.isHistorical {
                    selectedTrip = trip.id.uuidString
                    tab = .home
                }
                sheet = .stopDetail(trip.id, stopID)
            }
        }
    }

    private func newTrip() { sheet = .tripEditor(nil) }

    private func selectTrip(_ trip: Trip) {
        guard let latest = store.trip(trip.id), !latest.isHistorical else { return }
        selectedTrip = latest.id.uuidString
        tab = .home
    }

    private func togglePin(_ trip: Trip) {
        guard var latest = store.trip(trip.id), !latest.isHistorical else { return }
        latest.pinnedAt = latest.pinnedAt == nil ? .now : nil
        store.save(latest)
    }

    private func archiveTrip(_ trip: Trip) {
        guard var latest = store.trip(trip.id), !latest.isHistorical else { return }
        latest.returnedAt = .now
        if store.save(latest), UUID(uuidString: selectedTrip) == latest.id {
            selectedTrip = ""
        }
    }

    private func restoreTrip(_ trip: Trip) {
        guard var latest = store.trip(trip.id), latest.isHistorical else { return }
        latest.returnedAt = nil
        if store.save(latest) {
            selectedTrip = latest.id.uuidString
        }
    }
}


private struct VouserBottomBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var indicator
    @Binding var selection: VouserTab
    let trips: [Trip]
    let current: UUID?
    var selectTrip: (Trip) -> Void
    var addTrip: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(VouserTab.allCases, id: \.self) { item in
                if item == .home {
                    tabButton(item)
                        .contextMenu { tripMenu }
                        .accessibilityHint("长按可切换旅行")
                } else {
                    tabButton(item)
                }
            }
        }
        .padding(5)
        .frame(maxWidth: 460)
        .glassEffect(.regular, in: .capsule)
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: selection)
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 5)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("标签栏")
    }

    private func tabButton(_ item: VouserTab) -> some View {
        let selected = selection == item
        return Button { selection = item } label: {
            VStack(spacing: 3) {
                Image(systemName: item.icon)
                    .font(.body.weight(selected ? .semibold : .medium))
                    .accessibilityHidden(true)
                Text(item.title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(selected ? Palette.accent : Palette.ink)
            .frame(maxWidth: .infinity, minHeight: 49)
            .background {
                if selected {
                    Capsule()
                        .fill(Palette.accent.opacity(0.14))
                        .matchedGeometryEffect(id: "selected", in: indicator)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var tripMenu: some View {
        if trips.isEmpty {
            Button("新建旅行", systemImage: "plus", action: addTrip)
        } else {
            Section("切换旅行") {
                ForEach(trips) { trip in
                    let icon = trip.id == current ? "checkmark" : (trip.pinnedAt == nil ? "suitcase.rolling" : "pin.fill")
                    let title = trips.filter { $0.title == trip.title }.count > 1
                        ? "\(trip.title) · \(trip.dateRange)" : trip.title
                    Button(title, systemImage: icon) { selectTrip(trip) }
                        .accessibilityAddTraits(trip.id == current ? .isSelected : [])
                }
            }
        }
    }
}
