import SwiftUI
import UIKit

struct TripsPage: View {
    let trips: [Trip]
    let history: [Trip]
    let current: UUID?
    var add: () -> Void
    var select: (Trip) -> Void
    var edit: (Trip) -> Void
    var togglePin: (Trip) -> Void
    var archive: (Trip) -> Bool
    var restore: (Trip) -> Void
    var delete: (Trip) -> Bool
    var reorder: ([UUID], Trip.ListGroup) -> Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var historyExpanded = false
    @State private var viewingHistory: Trip?
    @State private var showSharePlaceholder = false
    @State private var tripToDelete: Trip?
    @State private var revealedTrip: UUID?
    @State private var revealOffset: CGFloat = 0
    @State private var swipeOrigin: CGFloat = 0
    @State private var draggedTrip: UUID?
    @State private var settlingTrip: UUID?
    @State private var dragStart: CGFloat = 0
    @State private var dragOffset: CGFloat = 0

    private let cardHeight: CGFloat = 226
    private let cardSpacing: CGFloat = 22
    private let stackedHeight: CGFloat = 140
    private let stackedGap: CGFloat = 28

    private enum LibraryRow: Identifiable {
        enum ID: Hashable { case empty, historyShelf, trip(UUID) }
        case empty, historyShelf, card(Trip)

        var id: ID {
            switch self {
            case .empty: .empty
            case .historyShelf: .historyShelf
            case .card(let trip): .trip(trip.id)
            }
        }

        var trip: Trip? {
            if case .card(let trip) = self { return trip }
            return nil
        }
    }

    private var isFiltering: Bool { !query.trimmed.isEmpty }
    private var isHistoryOpen: Bool { historyExpanded || isFiltering }
    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.39) }
    var body: some View {
        let active = trips.filter(matchesSearch)
        let archived = history.filter(matchesSearch)
        let rows = rowsForDisplay(active: active, archived: archived)
        let stacked = isHistoryOpen ? [] : Array(archived.prefix(3).map(\.id))

        return ScrollView {
            VStack(spacing: 0) {
                header.padding(.top, 14).padding(.bottom, 13)
                ForEach(rows) { entry in
                    switch entry {
                    case .empty:
                        emptyState.padding(.vertical, 10)
                    case .historyShelf:
                        historyShelf(archived).padding(.top, 19).padding(.bottom, 16)
                    case .card(let trip):
                        let index = stacked.firstIndex(of: trip.id)
                        row(for: trip, stacked: index != nil, rows: rows)
                            .padding(.top, index.map { $0 == 0 ? 0 : stackedGap - stackedHeight } ?? 10)
                            .padding(.bottom, index == nil ? cardSpacing - 10 : 0)
                            .zIndex(draggedTrip == trip.id || settlingTrip == trip.id ? 5 : Double(3 - (index ?? 3)))
                    }
                }
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .contentMargins(.bottom, 24, for: .scrollContent)
        .background { TravelBackground() }
        .onChange(of: rows.map(\.id)) { _, ids in
            if let revealedTrip, !ids.contains(.trip(revealedTrip)) { closeSwipe() }
        }
        .onChange(of: history.isEmpty) { _, isEmpty in
            if isEmpty { historyExpanded = false }
        }
        .sheet(item: $viewingHistory) { trip in
            ArchivedTripPage(trip: trip)
        }
        .alert("删除这趟旅行？", isPresented: Binding(
            get: { tripToDelete != nil },
            set: { if !$0 { tripToDelete = nil } }
        ), presenting: tripToDelete) { trip in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { withAnimation(motion) { _ = delete(trip) } }
        } message: { trip in
            Text("「\(trip.title)」的行程、清单、票券和提醒都会从设备移除。")
        }
        .alert("分享旅行", isPresented: $showSharePlaceholder) {
            Button("好", role: .cancel) {}
        } message: {
            Text("分享功能尚未开放。")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("我的旅行").font(.largeTitle.bold()).foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                GlassIconButton(icon: "plus", title: "新建旅行", action: add)
            }
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
                TextField("搜索旅行、地点或行程", text: $query)
                    .font(.subheadline)
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .onSubmit { searchFocused = false }
                if !query.isEmpty {
                    Button("清除搜索", systemImage: "xmark.circle.fill") { query = "" }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(Palette.muted)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 43)
            .glassEffect(.regular, in: .capsule)
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
    }

    private var emptyState: some View {
        EmptyTravelState(icon: isFiltering ? "magnifyingglass" : "suitcase.rolling",
                         title: isFiltering ? "没有匹配的旅行" : "还没有当前旅行",
                         message: isFiltering ? "试试其他旅行名称或地点。"
                             : history.isEmpty ? "点按上方的加号开始计划。" : "可以新建旅行，或在下方恢复历史旅程。")
    }

    private func matchesSearch(_ trip: Trip) -> Bool {
        let keyword = query.trimmed
        guard !keyword.isEmpty else { return true }
        return trip.title.localizedStandardContains(keyword)
            || trip.destination.localizedStandardContains(keyword)
            || trip.overview?.origin.label.localizedStandardContains(keyword) == true
            || trip.stops.contains { $0.title.localizedStandardContains(keyword) || $0.place.localizedStandardContains(keyword) }
    }

    private func rowsForDisplay(active: [Trip], archived: [Trip]) -> [LibraryRow] {
        var rows = active.map(LibraryRow.card)
        if active.isEmpty && (!isFiltering || archived.isEmpty) { rows.append(.empty) }
        if !archived.isEmpty {
            rows.append(.historyShelf)
            rows.append(contentsOf: (isHistoryOpen ? archived : Array(archived.prefix(3))).map(LibraryRow.card))
        }
        return rows
    }

    private func move(_ trip: Trip, by delta: Int, among rows: [LibraryRow]) {
        var visible = rows.compactMap(\.trip).filter { $0.listGroup == trip.listGroup }.map(\.id)
        guard let index = visible.firstIndex(of: trip.id) else { return }
        let destination = min(max(index + delta, 0), visible.count - 1)
        guard destination != index else { return }
        let matching = Set(visible)
        visible.remove(at: index)
        visible.insert(trip.id, at: destination)
        var replacement = visible.makeIterator()
        let order = (trips + history).filter { $0.listGroup == trip.listGroup }.map {
            matching.contains($0.id) ? (replacement.next() ?? $0.id) : $0.id
        }
        _ = reorder(order, trip.listGroup)
    }

    private func historyShelf(_ archived: [Trip]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Divider().overlay(Palette.edge)
            Button {
                toggleHistory()
            } label: {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("历史旅程").font(.title2.bold()).foregroundStyle(Palette.ink)
                            Text("\(archived.count) 趟已回程")
                                .font(.subheadline).foregroundStyle(Palette.muted)
                        }
                        Spacer(minLength: 4)
                        if !isFiltering {
                            Image(systemName: "chevron.down")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.accent)
                                .rotationEffect(.degrees(isHistoryOpen ? 180 : 0))
                                .frame(width: 40, height: 40)
                                .background(Palette.panel, in: Circle())
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isFiltering || draggedTrip != nil)
            .accessibilityLabel("历史旅程，\(archived.count) 趟已回程")
            .accessibilityValue(isHistoryOpen ? "已展开" : "已折叠")
            .accessibilityHint(isHistoryOpen ? "收起卡片" : "展开卡片")
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
    }

    private func toggleHistory() {
        guard !isFiltering && draggedTrip == nil else { return }
        withAnimation(motion) {
            closeSwipe()
            historyExpanded.toggle()
        }
    }

    private func row(for trip: Trip, stacked: Bool, rows: [LibraryRow]) -> some View {
        let actionsWidth: CGFloat = trip.isHistorical ? 136 : 204
        let offset = revealedTrip == trip.id && !stacked ? revealOffset : 0
        let group = rows.compactMap(\.trip).filter { $0.listGroup == trip.listGroup }
        let canReorder = !stacked && group.count > 1
        let lifted = draggedTrip == trip.id
        let pinTitle = trip.pinnedAt == nil ? "置顶" : "取消置顶"
        let pinIcon = trip.pinnedAt == nil ? "pin" : "pin.slash"

        return ZStack(alignment: offset > 0 ? .leading : .trailing) {
            if offset != 0 {
                HStack(spacing: 0) {
                    if offset > 0 {
                        swipeButton(trip.isHistorical ? "重游" : "已回程",
                                    icon: trip.isHistorical ? "arrow.counterclockwise" : "archivebox",
                                    color: Palette.aqua) { changeHistory(for: trip) }
                    } else {
                        swipeButton("分享", icon: "square.and.arrow.up", color: Palette.aqua) {
                            withAnimation(motion) { closeSwipe() }
                            showSharePlaceholder = true
                        }
                        if !trip.isHistorical {
                            swipeButton(pinTitle, icon: pinIcon, color: Palette.accent) { changePin(for: trip) }
                        }
                        swipeButton("删除", icon: "trash", color: .red) {
                            withAnimation(motion) { closeSwipe() }
                            tripToDelete = trip
                        }
                    }
                }
                .frame(height: cardHeight - 14)
                .clipShape(.rect(cornerRadius: 22))
                .padding(.vertical, 7)
            }

            ZStack(alignment: .topTrailing) {
                Button {
                    if stacked { toggleHistory(); return }
                    if revealedTrip != nil {
                        withAnimation(motion) { closeSwipe() }
                        return
                    }
                    searchFocused = false
                    if trip.isHistorical { viewingHistory = trip }
                    else { select(trip) }
                } label: {
                    TripCover(trip: trip, showDates: !stacked, height: stacked ? stackedHeight : cardHeight,
                              showsTripInfo: !stacked, isCurrent: current == trip.id)
                        .contentShape(.rect(cornerRadius: 28))
                }
                .buttonStyle(.plain)

                if !trip.isHistorical {
                    GlassIconButton(icon: "pencil", title: "编辑 \(trip.title)") { edit(trip) }.padding(13)
                }
            }
            .contentShape(.rect(cornerRadius: 28))
            .scaleEffect(stacked ? 0.97 : lifted && !reduceMotion ? 1.02 : 1)
            .shadow(color: Palette.ink.opacity(lifted ? 0.22 : stacked ? 0.15 : 0),
                    radius: lifted ? 14 : 8, x: 0, y: lifted ? 7 : 3)
            .offset(x: offset)
            .gesture(HorizontalCardPan(enabled: !stacked && draggedTrip == nil) { pan in
                swipe(trip.id, pan: pan, actionsWidth: actionsWidth)
            })
            .gesture(CardHold(enabled: canReorder) { hold in
                drag(trip, hold: hold, rows: rows)
            })
        }
        .frame(height: stacked ? stackedHeight : cardHeight)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .offset(y: lifted ? dragOffset : 0)
        .accessibilityHidden(stacked)
        .accessibilityActions {
            if !stacked {
                Button(trip.isHistorical ? "重游" : "已回程") { changeHistory(for: trip) }
                if !trip.isHistorical { Button(pinTitle) { changePin(for: trip) } }
                Button("删除") { tripToDelete = trip }
                Button("分享") { showSharePlaceholder = true }
                if trip.id != group.first?.id {
                    Button("上移") { animateMove(trip.id) { move(trip, by: -1, among: rows) } }
                }
                if trip.id != group.last?.id {
                    Button("下移") { animateMove(trip.id) { move(trip, by: 1, among: rows) } }
                }
            }
        }
    }

    private func swipeButton(_ title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .labelStyle(.titleAndIcon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 68)
                .frame(maxHeight: .infinity)
                .background(color)
        }
        .buttonStyle(.plain)
    }

    private func swipe(_ id: UUID, pan: UIPanGestureRecognizer, actionsWidth: CGFloat) {
        let translation = pan.translation(in: pan.view?.window).x
        switch pan.state {
        case .began:
            swipeOrigin = revealedTrip == id ? revealOffset : 0
            revealedTrip = id
            revealOffset = swipeOrigin
        case .changed:
            guard revealedTrip == id else { return }
            revealOffset = min(68, max(-actionsWidth, swipeOrigin + translation))
        case .ended, .cancelled, .failed:
            guard revealedTrip == id else { return }
            withAnimation(motion) {
                let finalOffset = swipeOrigin + translation
                if pan.state != .ended || abs(finalOffset) < 34 { closeSwipe() }
                else { revealOffset = finalOffset > 0 ? 68 : -actionsWidth }
            }
        default: break
        }
    }

    private func closeSwipe() {
        revealedTrip = nil
        revealOffset = 0
    }

    private func drag(_ trip: Trip, hold: UILongPressGestureRecognizer, rows: [LibraryRow]) {
        let y = hold.location(in: hold.view?.window).y
        switch hold.state {
        case .began:
            withAnimation(motion) {
                closeSwipe()
                draggedTrip = trip.id
                dragStart = y
            }
        case .changed:
            if draggedTrip == trip.id { dragOffset = y - dragStart }
        case .ended, .cancelled, .failed:
            guard draggedTrip == trip.id else { return }
            let steps = Int(((y - dragStart) / (cardHeight + cardSpacing)).rounded())
            animateMove(trip.id) {
                if hold.state == .ended { move(trip, by: steps, among: rows) }
                dragOffset = 0
                draggedTrip = nil
            }
        default: break
        }
    }

    private func animateMove(_ id: UUID, changes: () -> Void) {
        settlingTrip = id
        withAnimation(motion, completionCriteria: .removed) {
            changes()
        } completion: {
            if settlingTrip == id { settlingTrip = nil }
        }
    }

    private func changePin(for trip: Trip) {
        animateMove(trip.id) {
            closeSwipe()
            togglePin(trip)
        }
    }

    private func changeHistory(for trip: Trip) {
        animateMove(trip.id) {
            closeSwipe()
            if trip.isHistorical { restore(trip) }
            else { _ = archive(trip) }
        }
    }
}

private struct ArchivedTripPage: View {
    @Environment(\.dismiss) private var dismiss
    let trip: Trip
    @State private var viewingStop: Stop?

    var body: some View {
        NavigationStack {
            List {
                TripCover(trip: trip, height: 172)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0))
                if trip.stops.isEmpty {
                    Text("这趟旅行没有记录安排行程。").foregroundStyle(Palette.muted)
                }
                ForEach(Array(Set(trip.stops.map(\.day))).sorted()) { day in
                    let scheduled = trip.stops(on: day, timed: true)
                    let unscheduled = trip.stops(on: day, timed: false)
                    Section(day.display("M月d日 EEE")) {
                        ForEach(scheduled + unscheduled) { stop in
                            Button { viewingStop = stop } label: {
                                HStack(spacing: 10) {
                                    KindIcon(kind: stop.kind, size: 32, icon: stop.displayIcon)
                                    Text(stop.title).foregroundStyle(Palette.ink)
                                    Spacer(minLength: 5)
                                    Text(stop.timeLabel).font(.caption.monospacedDigit())
                                        .foregroundStyle(Palette.muted)
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { TravelBackground() }
            .navigationTitle("历史旅程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .sheet(item: $viewingStop) { stop in
                StopDetail(tripID: trip.id, stopID: stop.id)
            }
        }
    }
}

struct ChecklistPage: View {
    @Environment(TripStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let trip: Trip
    @State private var scope: ChecklistScope
    @State private var groupsOpenByDefault: Bool
    @State private var groupOverrides: [GroupID: Bool] = [:]
    @State private var editor: EditorRoute?
    @State private var checklistOptions: ChecklistItem?
    @State private var completedFeedback = 0
    @State private var finishedFeedback = 0
    @State private var celebration: Date?

    private struct EditorRoute: Identifiable {
        let id = UUID()
        let item: ChecklistItem?
        let phase: ChecklistPhase
    }

    private struct GroupID: Hashable {
        var phase: ChecklistPhase
        var group: ChecklistGroup
        var title: String

        init(_ item: ChecklistItem) {
            phase = item.phase
            group = item.group
            title = item.groupTitle
        }
    }

    init(trip: Trip) {
        self.trip = trip
        let progress = ChecklistProgress(trip.checklist)
        _scope = State(initialValue: progress.suggestedScope)
        _groupsOpenByDefault = State(initialValue: !progress.allDone)
    }

    private var progress: ChecklistProgress { ChecklistProgress(trip.checklist) }
    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.36) }

    var body: some View {
        ZStack {
            TravelBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    progressCard
                    if progress.allDone {
                        completionCard
                            .transition(.scale(scale: 0.97, anchor: .top).combined(with: .opacity))
                    }
                    checklistSections
                }
                .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 26)
                .frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .contentMargins(.bottom, 20, for: .scrollContent)
            .scrollIndicators(.hidden)

            if let celebration, !reduceMotion {
                ChecklistConfetti(started: celebration)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .sensoryFeedback(.selection, trigger: completedFeedback)
        .sensoryFeedback(.success, trigger: finishedFeedback)
        .task(id: celebration) {
            guard let started = celebration else { return }
            do { try await Task.sleep(for: .milliseconds(2800)) }
            catch { return }
            if celebration == started { celebration = nil }
        }
        .confirmationDialog("清单项目", isPresented: Binding(
            get: { checklistOptions != nil },
            set: { if !$0 { checklistOptions = nil } }
        ), presenting: checklistOptions) { item in
            Button("编辑", systemImage: "pencil") { editItem(item) }
            Button("移除", systemImage: "trash", role: .destructive) { removeItem(item) }
        }
        .sheet(item: $editor) { route in
            ChecklistEntry(item: route.item, phase: route.phase) { item in
                updateChecklist(showing: item) { latest in
                    if let index = latest.checklist.firstIndex(where: { $0.id == item.id }) {
                        latest.checklist[index] = item
                    } else {
                        latest.checklist.append(item)
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 5) {
                Menu {
                    ForEach(ChecklistScope.allCases) { choice in
                        Button {
                            withAnimation(motion) { scope = choice }
                        } label: {
                            if choice == scope { Label(choice.label, systemImage: "checkmark") }
                            else { Text(choice.label) }
                        }
                    }
                } label: {
                    HStack(spacing: 9) {
                        Text(scope.label).font(.largeTitle.bold())
                        Image(systemName: "chevron.down").font(.footnote.weight(.semibold))
                    }
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                }
                .accessibilityLabel("切换清单，当前为\(scope.label)")
                Text(trip.title).font(.subheadline).foregroundStyle(Palette.muted)
            }
            Spacer()
            ChecklistAddMenu(
                add: { editor = EditorRoute(item: nil, phase: scope.phase ?? progress.suggestedScope.phase ?? .beforeDeparture) },
                useTemplate: { group in
                    updateChecklist(openTemplate: true) { $0.addPreparationTemplate(group) }
                }
            )
        }
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                completionMark(progress.allDone, size: 19)
                Text("清单进度")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                Spacer()
                Text("\(progress.completed) / \(progress.total)")
                    .font(.system(.subheadline, design: .monospaced, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: progress.completed)
            }
            GeometryReader { amount in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.accent.opacity(0.13))
                    Capsule()
                        .fill(LinearGradient(colors: [Palette.accent, Palette.aqua],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: amount.size.width * CGFloat(progress.fraction))
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.54), value: progress.fraction)
                }
            }
            .frame(height: 8)
            .accessibilityHidden(true)
        }
        .padding(16)
        .travelPanel()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("清单进度")
        .accessibilityValue("\(progress.total) 项中已完成 \(progress.completed) 项")
    }

    private var completionCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Palette.accent)
                .symbolEffect(.bounce, value: reduceMotion ? 0 : finishedFeedback)
                .accessibilityHidden(true)
            Text("这趟旅行的清单已全部完成。")
                .font(.headline).foregroundStyle(Palette.ink)
            Spacer(minLength: 0)
        }
        .padding(16).travelPanel()
    }

    @ViewBuilder private var checklistSections: some View {
        let phases = scope.phase.map { [$0] } ?? ChecklistPhase.allCases
        let hasItems = trip.checklist.contains { phases.contains($0.phase) }
        if hasItems {
            ForEach(phases) { phase in
                let items = trip.checklist.filter { $0.phase == phase }
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        if scope == .all {
                            Text(phase.label).font(.headline)
                                .foregroundStyle(Palette.muted)
                                .accessibilityAddTraits(.isHeader)
                        }
                        let groups = Dictionary(grouping: items, by: GroupID.init)
                        ForEach(orderedGroups(Array(groups.keys)), id: \.self) { group in
                            section(group, items: groups[group] ?? [])
                        }
                    }
                }
            }
        } else {
            EmptyTravelState(icon: "checklist", title: "还没有\(scope.phase?.label ?? "清单")项目",
                             message: "点按右上角的加号，新建项目或添加准备模板。")
        }
    }

    private func orderedGroups(_ keys: [GroupID]) -> [GroupID] {
        ChecklistGroup.allCases.flatMap { kind in
            keys.filter { $0.group == kind }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    private func section(_ group: GroupID, items: [ChecklistItem]) -> some View {
        let isExpanded = groupOverrides[group] ?? groupsOpenByDefault
        return VStack(spacing: 0) {
            Button {
                withAnimation(motion) { groupOverrides[group] = !isExpanded }
            } label: {
                HStack(spacing: 10) {
                    Label(group.title, systemImage: group.group.icon)
                        .font(.headline).foregroundStyle(Palette.ink)
                    Spacer(minLength: 4)
                    Text("\(items.filter(\.done).count) / \(items.count)")
                        .font(.caption.monospacedDigit()).foregroundStyle(Palette.muted)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold)).foregroundStyle(Palette.accent)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .frame(minHeight: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(isExpanded ? "已展开" : "已折叠")

            if isExpanded {
                Divider().padding(.leading, 13)
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        itemRow(item)
                        if item.id != items.last?.id { Divider().padding(.leading, 42) }
                    }
                }
                .transition(.opacity)
            }
        }
        .travelPanel(radius: 18)
    }

    private func itemRow(_ item: ChecklistItem) -> some View {
        Button { toggle(item) } label: {
            HStack(spacing: 12) {
                completionMark(item.done, size: 20)
                Text(item.title).font(.subheadline)
                    .strikethrough(item.done)
                    .foregroundStyle(item.done ? Palette.muted : Palette.ink)
                Spacer()
            }
            .padding(.horizontal, 14).frame(minHeight: 47)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(item.done ? "已完成" : "未完成")
        .gesture(CardHold { hold in
            if hold.state == .began { checklistOptions = item }
        })
        .accessibilityActions {
            Button("编辑") { editItem(item) }
            Button("移除") { removeItem(item) }
        }
    }

    private func editItem(_ item: ChecklistItem) {
        editor = EditorRoute(item: item, phase: item.phase)
    }

    private func removeItem(_ item: ChecklistItem) {
        updateChecklist { $0.checklist.removeAll { $0.id == item.id } }
    }

    @ViewBuilder
    private func completionMark(_ checked: Bool, size: CGFloat) -> some View {
        ZStack {
            if checked {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: size, weight: .semibold)).foregroundStyle(Palette.accent)
                    .transition(.scale(scale: 0.72).combined(with: .opacity))
            } else {
                Circle()
                    .stroke(Palette.muted, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2.4, 3.1]))
                    .padding(1)
                    .transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func toggle(_ item: ChecklistItem) {
        guard let current = store.trip(trip.id)?.checklist.first(where: { $0.id == item.id }) else { return }
        updateChecklist(completing: !current.done) { latest in
            if let index = latest.checklist.firstIndex(where: { $0.id == item.id }) {
                latest.checklist[index].done.toggle()
            }
        }
    }

    @discardableResult
    private func updateChecklist(completing: Bool = false, showing item: ChecklistItem? = nil,
                                 openTemplate: Bool = false, update: (inout Trip) -> Void) -> Bool {
        guard var latest = store.trip(trip.id) else { return false }
        let previous = ChecklistProgress(latest.checklist)
        update(&latest)
        let next = ChecklistProgress(latest.checklist)

        return withAnimation(motion) {
            guard store.save(latest) else { return false }
            if next.allDone && !previous.allDone {
                scope = .all
                groupsOpenByDefault = false
                groupOverrides.removeAll()
                if completing {
                    finishedFeedback += 1
                    if !reduceMotion { celebration = .now }
                }
            } else if completing && !previous.beforeDone && next.beforeDone {
                scope = .duringTrip
                groupsOpenByDefault = true
                groupOverrides.removeAll()
            } else if let item {
                if scope.phase != nil { scope = item.phase == .beforeDeparture ? .beforeDeparture : .duringTrip }
                groupOverrides[GroupID(item)] = true
            } else if openTemplate && next.total > previous.total {
                scope = .beforeDeparture
                groupsOpenByDefault = true
                groupOverrides.removeAll()
            }
            if completing && !next.allDone { completedFeedback += 1 }
            if !next.allDone { celebration = nil }
            return true
        }
    }
}

struct ChecklistAddMenu: View {
    var add: () -> Void
    var useTemplate: (ChecklistGroup?) -> Void

    var body: some View {
        Menu {
            Button("新建清单项目", systemImage: "plus", action: add)
            Menu("使用准备模板", systemImage: "list.bullet.clipboard") {
                Button("全部行前模板", systemImage: "checklist") { useTemplate(nil) }
                ForEach(ChecklistItem.templateGroups) { group in
                    Button(group.label, systemImage: group.icon) { useTemplate(group) }
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("添加清单项目")
    }
}

struct ChecklistEntry: View {
    @Environment(\.dismiss) private var dismiss
    @State private var item: ChecklistItem
    private let isNew: Bool
    var save: (ChecklistItem) -> Bool

    init(item: ChecklistItem?, phase: ChecklistPhase = .beforeDeparture, save: @escaping (ChecklistItem) -> Bool) {
        isNew = item == nil
        _item = State(initialValue: item ?? ChecklistItem(title: "", group: .preparation, savedPhase: phase))
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("项目名称", text: $item.title)
                Picker("清单属性", selection: $item.phase) {
                    ForEach(ChecklistPhase.allCases) { Text($0.label).tag($0) }
                }
                Picker("分类", selection: $item.group) {
                    ForEach(ChecklistGroup.allCases) { Text($0.label).tag($0) }
                }
                if item.group == .custom {
                    TextField("自定义分类标题", text: Binding(
                        get: { item.customGroupTitle ?? "" },
                        set: { item.customGroupTitle = $0 }
                    ))
                }
            }
            .scrollContentBackground(.hidden)
            .background { TravelBackground() }
            .navigationTitle(isNew ? "添加清单项目" : "编辑清单项目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: saveItem).disabled(!canSave)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var canSave: Bool {
        !item.title.trimmed.isEmpty && (item.group != .custom || !(item.customGroupTitle ?? "").trimmed.isEmpty)
    }

    private func saveItem() {
        guard canSave else { return }
        item.title = item.title.trimmed
        item.customGroupTitle = item.group == .custom ? item.customGroupTitle?.trimmed : nil
        if save(item) { dismiss() }
    }
}

private struct ChecklistConfetti: View {
    let started: Date
    private let colors: [Color] = [Palette.accent, Palette.aqua, Palette.blush, Palette.amber, Palette.violet, Palette.ice]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { clock in
            let elapsed = clock.date.timeIntervalSince(started)
            Canvas { context, size in
                guard elapsed >= 0 && elapsed < 2.8 else { return }
                for index in 0..<72 {
                    draw(index, elapsed: elapsed, in: context, size: size)
                }
            }
        }
    }

    private func draw(_ index: Int, elapsed: Double, in context: GraphicsContext, size: CGSize) {
        let side = index.isMultiple(of: 2) ? 1.0 : -1.0
        let time = elapsed - Double((index * 13) % 21) / 100
        guard time >= 0 else { return }
        let direction = (0.16 + Double((index * 17) % 63) / 100) * side
        let speed = 0.35 + Double((index * 23) % 45) / 100
        let x = (side > 0 ? 0.13 : 0.87) + direction * time + sin(time * 7 + Double(index)) * 0.025
        let y = 0.37 - speed * time + (0.34 + Double(index % 4) * 0.03) * time * time
        let length = CGFloat(4 + index % 7)

        var piece = context
        piece.opacity = max(0, min(1, (2.8 - elapsed) / 0.9))
        piece.translateBy(x: CGFloat(x) * size.width, y: CGFloat(y) * size.height)
        piece.rotate(by: .radians(Double(index) + time * side * 5))
        let rect = CGRect(x: -2, y: -length / 2, width: 4, height: length)
        piece.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(colors[index % colors.count]))
    }
}
