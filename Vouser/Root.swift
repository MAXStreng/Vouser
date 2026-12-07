import SwiftUI

private enum VouserTab: Hashable { case home, trips, map, checklist }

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
    @State private var deleteConfirm = false
    @State private var notificationRoute = NotificationRoute.shared

    private var primaryTrip: Trip? {
        if let id = UUID(uuidString: selectedTrip), let trip = store.trip(id) { return trip }
        let realTrips = store.trips.filter { !$0.isExample }.sorted { $0.start < $1.start }
        return realTrips.first { $0.contains($0.today()) }
            ?? realTrips.first { $0.start > $0.today() }
            ?? realTrips.last
            ?? store.trips.first
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("行程", systemImage: "point.topleft.down.to.point.bottomright.curvepath", value: VouserTab.home) {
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
            }

            Tab("旅行", systemImage: "suitcase.rolling", value: VouserTab.trips) {
                TripsPage(trips: store.trips, current: primaryTrip?.id, add: newTrip) { id in
                    selectedTrip = id.uuidString
                    tab = .home
                } edit: { id in
                    sheet = .tripEditor(id)
                }
            }

            Tab("地图", systemImage: "map", value: VouserTab.map) {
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

            Tab("清单", systemImage: "checklist", value: VouserTab.checklist) {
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
                Button("删除旅行", role: .destructive) { deleteConfirm = true }
            }
            Button("查看全部旅行") { tab = .trips }
            Button("取消", role: .cancel) {}
        }
        .alert("删除这趟旅行？", isPresented: $deleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                if let trip = primaryTrip, store.delete(trip.id) { selectedTrip = "" }
            }
        } message: {
            Text("此旅行的行程、清单、票券和提醒都会从设备移除。")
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
                selectedTrip = trip.id.uuidString
                tab = .home
                sheet = .stopDetail(trip.id, stopID)
            }
        }
    }

    private func newTrip() { sheet = .tripEditor(nil) }

    private func selectTrip(_ trip: Trip) {
        selectedTrip = trip.id.uuidString
        tab = .home
    }
}

