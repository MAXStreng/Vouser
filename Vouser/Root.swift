import SwiftUI
import UIKit

enum VouserTab: String, Hashable, CaseIterable {
    case trips, home, map, checklist, profile

    var title: String {
        switch self {
        case .trips: L("旅行", "Trips")
        case .home: L("行程", "Itinerary")
        case .map: L("地图", "Map")
        case .checklist: L("清单", "Checklist")
        case .profile: L("我的", "Profile")
        }
    }

    var icon: String {
        switch self {
        case .trips: "suitcase.rolling"
        case .home: "point.topleft.down.to.point.bottomright.curvepath"
        case .map: "map"
        case .checklist: "checklist"
        case .profile: "person.crop.circle"
        }
    }
}

private enum VouserSheet: Identifiable {
    case assistant
    case tripEditor(UUID?)
    case stopEditor(UUID, TravelDay)
    case stopDetail(UUID, UUID)

    var id: String {
        switch self {
        case .assistant: "assistant"
        case .tripEditor(let id): "trip-\(id?.uuidString ?? "new")"
        case .stopEditor(let id, let day): "stop-new-\(id)-\(day)"
        case .stopDetail(let trip, let stop): "detail-\(trip)-\(stop)"
        }
    }
}

struct VouserRoot: View {
    @Environment(TripStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("selectedTrip") private var selectedTrip = ""
    @State private var tab = VouserTab(rawValue: UserDefaults.standard.string(forKey: "launchTab") ?? "") ?? .home
    @State private var sheet: VouserSheet?
    @State private var mapDay: TravelDay?
    @State private var tripMenuAnchor: CGRect?
    @State private var tripEntrance: UUID?
    @State private var notificationRoute = NotificationRoute.shared

    private var activeTrips: [Trip] { store.trips.filter { !$0.isHistorical } }

    private var tripSlideTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .move(edge: .trailing).combined(with: .opacity),
            removal: .move(edge: .leading).combined(with: .opacity)
        )
    }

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
        let lang = LanguageManager.shared.current
        let trips = activeTrips.sorted(by: Trip.comesBeforeInList)
        let history = store.trips.filter(\.isHistorical).sorted(by: Trip.comesBeforeInList)
        return TabView(selection: $tab) {
            Tab(VouserTab.trips.title, systemImage: VouserTab.trips.icon, value: VouserTab.trips) {
                NavigationStack {
                    Group {
                        if trips.isEmpty && history.isEmpty {
                            emptyTab(
                                icon: "suitcase.rolling",
                                messages: [
                                    L("下一段旅程，由此开始", "Your next journey starts here", language: lang),
                                    L("把心里的远方，变成下一站", "Turn distant dreams into your next stop", language: lang),
                                    L("每一次出发，都值得期待", "Every departure is worth looking forward to", language: lang)
                                ]
                            )
                            .transition(.opacity)
                        } else {
                            TripsPage(trips: trips, history: history, current: primaryTrip?.id, add: newTrip, select: openTripFromLibrary,
                                      edit: { sheet = .tripEditor($0.id) }, togglePin: togglePin,
                                      archive: archiveTrip, restore: restoreTrip, delete: deleteTrip,
                                      reorder: { store.reorderTrips($0, in: $1) })
                        }
                    }
                    .animation(reduceMotion ? nil : .smooth(duration: 0.36), value: trips.isEmpty && history.isEmpty)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .tabSlideTransition(activeTab: tab, ownTab: .trips, reduceMotion: reduceMotion)
                    .background { TravelBackground() }
                    .tabPageTitle(VouserTab.trips.title) { sheet = .assistant }
                    .toolbar {
                        if !trips.isEmpty || !history.isEmpty {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("新建旅行", systemImage: "plus", action: newTrip)
                            }
                        }
                    }
                }
            }

            Tab(VouserTab.home.title, systemImage: VouserTab.home.icon, value: VouserTab.home) {
                NavigationStack {
                    Group {
                        if let trip = primaryTrip {
                            Dashboard(trip: trip,
                                      addStop: { sheet = .stopEditor(trip.id, $0) },
                                      openStop: { sheet = .stopDetail(trip.id, $0) })
                                .id(trip.id)
                                .opacity(tripEntrance == nil ? 1 : 0.28)
                                .offset(y: tripEntrance == nil ? 0 : 18)
                                .transition(tripSlideTransition)
                        } else {
                            emptyTab(
                                icon: "point.topleft.down.to.point.bottomright.curvepath",
                                messages: [
                                    L("下一站，由你决定", "The next stop is yours to choose", language: lang),
                                    L("把想去的地方，排成一段旅程", "Line up the places you love into a trip", language: lang),
                                    L("一天的精彩，从第一站开始", "A great day begins with the first stop", language: lang)
                                ]
                            )
                            .transition(.opacity)
                        }
                    }
                    .animation(reduceMotion ? nil : .smooth(duration: 0.36), value: primaryTrip?.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .tabSlideTransition(activeTab: tab, ownTab: .home, reduceMotion: reduceMotion)
                    .background { TravelBackground() }
                    .tabPageTitle(VouserTab.home.title) { sheet = .assistant }
                    .toolbar {
                        if primaryTrip != nil {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("新建旅行", systemImage: "plus", action: newTrip)
                            }
                        }
                    }
                }
            }

            Tab(VouserTab.map.title, systemImage: VouserTab.map.icon, value: VouserTab.map) {
                NavigationStack {
                    Group {
                        if let trip = primaryTrip {
                            ItineraryMap(trip: trip, requestedDay: $mapDay) { stop in
                                sheet = .stopDetail(trip.id, stop)
                            }
                            .id(trip.id)
                            .transition(tripSlideTransition)
                        } else {
                            emptyTab(icon: "map",
                                     messages: [
                                         L("地图在等第一处风景", "The map awaits your first destination", language: lang),
                                         L("把想去的地方，留在旅途里", "Pin every place worth visiting", language: lang),
                                         L("下一段路，从添加地点开始", "Your next route begins with adding a stop", language: lang)
                                     ])
                                .transition(.opacity)
                        }
                    }
                    .animation(reduceMotion ? nil : .smooth(duration: 0.36), value: primaryTrip?.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .tabSlideTransition(activeTab: tab, ownTab: .map, reduceMotion: reduceMotion)
                    .background { TravelBackground() }
                    .tabPageTitle(VouserTab.map.title) { sheet = .assistant }
                }
            }

            Tab(VouserTab.checklist.title, systemImage: VouserTab.checklist.icon, value: VouserTab.checklist) {
                NavigationStack {
                    Group {
                        if let trip = primaryTrip {
                            ChecklistPage(trip: trip).id(trip.id)
                                .transition(tripSlideTransition)
                        } else {
                            emptyTab(icon: "checklist",
                                     messages: [
                                         L("准备好，就出发", "Pack well and set off with ease", language: lang),
                                         L("把重要的小事放进清单", "Keep every small essential organized", language: lang),
                                         L("从容启程，不错过细节", "Depart calmly without missing a detail", language: lang)
                                     ])
                                .transition(.opacity)
                        }
                    }
                    .animation(reduceMotion ? nil : .smooth(duration: 0.36), value: primaryTrip?.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .tabSlideTransition(activeTab: tab, ownTab: .checklist, reduceMotion: reduceMotion)
                    .background { TravelBackground() }
                    .tabPageTitle(VouserTab.checklist.title) { sheet = .assistant }
                }
            }

            Tab(VouserTab.profile.title, systemImage: VouserTab.profile.icon, value: VouserTab.profile) {
                ProfilePage(activeTab: tab, openAI: { sheet = .assistant })
            }
        }
        .background {
            ItineraryTabHold { anchor in
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.26)) { tripMenuAnchor = anchor }
            }
            .frame(width: 1, height: 1)
        }
        .overlay {
            if let anchor = tripMenuAnchor {
                ItineraryTripMenu(anchor: anchor, trips: trips, current: primaryTrip?.id, dismiss: dismissTripMenu,
                                   select: { trip in dismissTripMenu(); selectTrip(trip) },
                                   add: { dismissTripMenu(); newTrip() })
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .onChange(of: tab) { _, _ in if tripMenuAnchor != nil { dismissTripMenu() } }
        .sheet(item: $sheet) { route in
            switch route {
            case .assistant:
                VouserAIPage(current: primaryTrip, saved: selectTrip)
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
            if tripMenuAnchor != nil { dismissTripMenu() }
            if let trip = store.trip(containing: stopID) {
                if !trip.isHistorical {
                    selectedTrip = trip.id.uuidString
                    tab = .home
                }
                sheet = .stopDetail(trip.id, stopID)
            }
        }
    }

    private func emptyTab(icon: String, messages: [String]) -> some View {
        GeometryReader { viewport in
            ScrollView {
                AmbientTravelState(icon: icon, messages: messages, addTrip: newTrip)
                    .padding(.vertical, 12)
                    .frame(minHeight: viewport.size.height)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func newTrip() {
        if !VouserAccountStore.shared.canCreateTrip(currentTotalCount: store.trips.count) {
            VouserAccountStore.shared.presentMembershipGate(
                L("非会员最多拥有 2 个旅行卡片（包含历史旅程），升级 Vouser Pro 解锁无限旅行。",
                  "Free users can keep up to 2 trips (including archived). Upgrade to Pro for unlimited trips.")
            )
            return
        }
        sheet = .tripEditor(nil)
    }

    private func selectTrip(_ trip: Trip) {
        guard let latest = store.trip(trip.id), !latest.isHistorical else { return }
        selectedTrip = latest.id.uuidString
        tab = .home
    }

    private func openTripFromLibrary(_ trip: Trip) {
        guard !reduceMotion else { selectTrip(trip); return }
        let entrance = UUID()
        tripEntrance = entrance
        selectTrip(trip)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(32))
            guard tripEntrance == entrance else { return }
            withAnimation(.smooth(duration: 0.38)) { tripEntrance = nil }
        }
    }

    private func dismissTripMenu() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.17)) { tripMenuAnchor = nil }
    }

    private func deleteTrip(_ trip: Trip) -> Bool {
        guard store.delete(trip.id) else { return false }
        if UUID(uuidString: selectedTrip) == trip.id { selectedTrip = "" }
        return true
    }

    private func togglePin(_ trip: Trip) -> Bool {
        guard var latest = store.trip(trip.id), !latest.isHistorical else { return false }
        latest.pinnedAt = latest.pinnedAt == nil ? .now : nil
        latest.listPosition = nil
        return store.save(latest, placeFirstInList: latest.pinnedAt != nil)
    }

    private func archiveTrip(_ trip: Trip) -> Bool {
        guard var latest = store.trip(trip.id), !latest.isHistorical else { return false }
        latest.returnedAt = .now
        latest.listPosition = nil
        guard store.save(latest, placeFirstInList: true) else { return false }
        if UUID(uuidString: selectedTrip) == latest.id { selectedTrip = "" }
        return true
    }

    private func restoreTrip(_ trip: Trip) -> Bool {
        guard var latest = store.trip(trip.id), latest.isHistorical else { return false }
        latest.returnedAt = nil
        latest.listPosition = nil
        guard store.save(latest, placeFirstInList: true) else { return false }
        selectedTrip = latest.id.uuidString
        return true
    }
}


private struct ItineraryTabHold: UIViewControllerRepresentable {
    var onHold: (CGRect) -> Void

    func makeUIViewController(context: Context) -> Probe {
        let probe = Probe()
        probe.onHold = onHold
        return probe
    }

    func updateUIViewController(_ probe: Probe, context: Context) {
        probe.onHold = onHold
        probe.attachToTabBar()
    }

    static func dismantleUIViewController(_ probe: Probe, coordinator: ()) {
        probe.detachFromTabBar()
    }

    final class Probe: UIViewController, UIGestureRecognizerDelegate {
        var onHold: ((CGRect) -> Void)?
        private weak var attachedBar: UITabBar?
        private lazy var press: UILongPressGestureRecognizer = {
            let gesture = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
            gesture.minimumPressDuration = 0.44
            gesture.cancelsTouchesInView = true
            gesture.delegate = self
            return gesture
        }()

        override func loadView() {
            view = UIView(frame: .zero)
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            attachToTabBar()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            attachToTabBar()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent != nil {
                Task { @MainActor [weak self] in self?.attachToTabBar() }
            }
        }

        func attachToTabBar() {
            guard let window = viewIfLoaded?.window,
                  let bar = tabBarController?.tabBar
                    ?? window.rootViewController.flatMap({ nativeBar(in: $0, window: window) })
                    ?? nativeBar(in: window as UIView),
                  bar !== attachedBar else { return }

            detachFromTabBar()
            bar.addGestureRecognizer(press)
            attachedBar = bar
        }

        func detachFromTabBar() {
            if let attachedBar { attachedBar.removeGestureRecognizer(press) }
            attachedBar = nil
        }

        private func nativeBar(in controller: UIViewController, window: UIWindow) -> UITabBar? {
            if let tabs = controller as? UITabBarController, tabs.viewIfLoaded?.window === window {
                return tabs.tabBar
            }
            for child in controller.children {
                if let bar = nativeBar(in: child, window: window) { return bar }
            }
            return nil
        }

        private func nativeBar(in view: UIView) -> UITabBar? {
            guard !view.isHidden, view.alpha > 0.01 else { return nil }
            if let bar = view as? UITabBar, bar.items?.contains(where: { $0.title == VouserTab.home.title }) == true {
                return bar
            }
            for child in view.subviews.reversed() {
                if let bar = nativeBar(in: child) { return bar }
            }
            return nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let bar = attachedBar else { return false }
            return itineraryRegion(in: bar)?.contains(touch.location(in: bar)) == true
        }

        @objc private func held(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let bar = attachedBar, let window = bar.window,
                  let region = itineraryRegion(in: bar), region.contains(gesture.location(in: bar)) else { return }
            onHold?(bar.convert(region, to: window))
        }

        private func itineraryRegion(in bar: UITabBar) -> CGRect? {
            guard let window = bar.window, !bar.bounds.isEmpty else { return nil }
            let items = bar.items ?? []
            let index = items.firstIndex { $0.title == VouserTab.home.title }
                ?? VouserTab.allCases.firstIndex(of: .home)
            let count = items.count == VouserTab.allCases.count ? items.count : VouserTab.allCases.count
            guard let index, count > index else { return nil }

            if items.indices.contains(index), items[index].title == VouserTab.home.title {
                let screenFrame = items[index].accessibilityFrame
                let windowFrame = window.convert(screenFrame, from: window.screen.coordinateSpace)
                let localFrame = bar.convert(windowFrame, from: window).intersection(bar.bounds)
                if !localFrame.isEmpty, localFrame.width < bar.bounds.width / 2 {
                    return localFrame
                }
            }

            let isRTL = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let column = isRTL ? count - 1 - index : index
            let columnWidth = bar.bounds.width / CGFloat(count)
            let itemHeight = max(min(44, bar.bounds.height), bar.bounds.height - bar.safeAreaInsets.bottom)
            return CGRect(x: bar.bounds.minX + CGFloat(column) * columnWidth,
                          y: bar.bounds.minY, width: columnWidth, height: itemHeight)
        }
    }
}

private struct ItineraryTripMenu: View {
    let anchor: CGRect
    let trips: [Trip]
    let current: UUID?
    var dismiss: () -> Void
    var select: (Trip) -> Void
    var add: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let bounds = proxy.frame(in: .global)
            let width = min(280, max(160, proxy.size.width - 32))
            let center = min(max(anchor.midX - bounds.minX, 16 + width / 2),
                             proxy.size.width - width / 2 - 16)
            let clearance = max(12, bounds.maxY - anchor.minY + 12)

            ZStack(alignment: .bottomLeading) {
                Color.clear.contentShape(Rectangle())
                    .onTapGesture(perform: dismiss)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    Text("切换旅行").font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.muted)
                        .padding(.horizontal, 12).padding(.top, 7)
                        .accessibilityAddTraits(.isHeader)

                    if trips.isEmpty {
                        Button("新建旅行", systemImage: "plus", action: add)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 12)
                    } else {
                        ScrollView {
                            VStack(spacing: 2) {
                                ForEach(trips) { trip in
                                    Button { select(trip) } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: trip.id == current ? "checkmark.circle.fill" : "suitcase.rolling")
                                                .foregroundStyle(trip.id == current ? Palette.success : Palette.muted)
                                                .frame(width: 24)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(trip.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                                Text(trip.dateRange).font(.caption2).foregroundStyle(Palette.muted)
                                            }
                                            Spacer(minLength: 2)
                                        }
                                        .foregroundStyle(Palette.ink)
                                        .frame(minHeight: 45)
                                        .padding(.horizontal, 8)
                                        .background(trip.id == current ? Palette.accent.opacity(0.09) : .clear,
                                                    in: RoundedRectangle(cornerRadius: 12))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(trip.id == current ? .isSelected : [])
                                }
                            }
                            .padding(.horizontal, 4)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(height: CGFloat(min(trips.count, 5)) * 47)
                    }
                }
                .padding(7)
                .frame(width: width)
                .glassEffect(.regular, in: .rect(cornerRadius: 23))
                .padding(.leading, center - width / 2)
                .padding(.bottom, clearance)
            }
        }
        .accessibilityAction(.escape, dismiss)
    }
}
