import SwiftUI
import UIKit

struct TripsPage: View {
    let trips: [Trip]
    let history: [Trip]
    let current: UUID?
    var add: () -> Void
    var select: (Trip) -> Void
    var edit: (Trip) -> Void
    var togglePin: (Trip) -> Bool
    var archive: (Trip) -> Bool
    var restore: (Trip) -> Bool
    var delete: (Trip) -> Bool
    var reorder: ([UUID], Trip.ListGroup) -> Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var historyExpanded = false
    @State private var viewingHistory: Trip?
    @State private var showSharePlaceholder = false
    @State private var tripToDelete: Trip?
    @State private var shrinkingTrip: UUID?
    @State private var hiddenTrip: UUID?
    @State private var viewportSize = CGSize.zero
    @State private var visibleCards: Set<UUID> = []
    @State private var layoutRevision = 0
    @State private var cardFrames: [UUID: MeasuredFrame] = [:]
    @State private var shelfFrame: MeasuredFrame?
    @State private var placement: CardPlacement?
    @State private var movingPoses: [UUID: CardPose] = [:]

    private struct MeasuredFrame: Equatable, Sendable {
        let revision: Int
        let rect: CGRect
    }

    private struct CardPose: Equatable {
        var frame: CGRect
        var scale: CGFloat = 1
        var shadowOpacity = 0.0
        var opacity = 1.0
        var depth = 0.0
    }

    private struct MovingCard: Identifiable {
        let trip: Trip
        let isCurrent: Bool
        let origin: CardPose
        var id: UUID { trip.id }
    }

    private struct CardPlacement {
        let revision: Int
        let movedID: UUID
        let exitsAbove: Bool
        let cards: [MovingCard]
    }

    private static let cardSpace = "tripLibraryCards"
    private static let stackHeight: CGFloat = 140
    private static let stackSpacing: CGFloat = 28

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
    private var busy: Bool { placement != nil || shrinkingTrip != nil || hiddenTrip != nil }

    var body: some View {
        let active = trips.filter(matchesSearch)
        let archived = history.filter(matchesSearch)
        let rows = rowsForDisplay(active: active, archived: archived)
        let targets = placement.map { self.destinations(for: $0, rows: rows, archived: archived) } ?? [:]

        return List {
            header
                .listRowInsets(EdgeInsets(top: 14, leading: 20, bottom: 13, trailing: 20))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            ForEach(rows) { entry in
                switch entry {
                case .empty:
                    emptyState
                        .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 12, trailing: 20))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .moveDisabled(true)
                case .historyShelf:
                    historyShelf(archived, showsDivider: !active.isEmpty)
                        .listRowInsets(EdgeInsets(top: active.isEmpty ? 4 : 19, leading: 20, bottom: 16, trailing: 20))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .moveDisabled(true)
                case .card(let trip):
                    row(for: trip)
                        .moveDisabled(busy || (active + archived).filter { $0.listGroup == trip.listGroup }.count < 2)
                }
            }
            .onMove { offsets, destination in
                moveRows(rows, from: offsets, to: destination)
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.interactively)
        .animation(placement == nil ? motion : nil, value: rows.map(\.id))
        .scrollDisabled(placement != nil)
        .scrollIndicators(.hidden)
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, 24, for: .scrollContent)
        .background { TravelBackground() }
        .overlay(alignment: .topLeading) {
            GeometryReader { _ in
                if let placement {
                    ForEach(placement.cards) { card in
                        let pose = movingPoses[card.id] ?? card.origin
                        cardFace(card.trip, isCurrent: card.isCurrent, height: pose.frame.height)
                            .frame(width: pose.frame.width, height: pose.frame.height)
                            .scaleEffect(pose.scale, anchor: .top)
                            .shadow(color: Palette.ink.opacity(pose.shadowOpacity), radius: 9, x: 0, y: 4)
                            .opacity(pose.opacity)
                            .position(x: pose.frame.midX, y: pose.frame.midY)
                            .zIndex(card.id == placement.movedID ? 10 : card.origin.depth)
                    }
                    .transition(.identity)
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .coordinateSpace(name: Self.cardSpace)
        .onChange(of: targets) { _, targets in
            beginFlight(to: targets)
        }
        .task(id: placement?.revision) {
            guard let revision = placement?.revision else { return }
            // An offscreen List row may never be realized. Leave through the viewport edge in that case.
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled, let placement, placement.revision == revision else { return }
            beginFlight(to: self.destinations(for: placement, rows: rows, archived: archived), allowOffscreen: true)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewportSize = $0 }
        .onChange(of: history.isEmpty) { _, isEmpty in
            if isEmpty {
                withAnimation(motion) { historyExpanded = false }
            }
        }
        .sheet(item: $viewingHistory) { trip in
            ArchivedTripPage(trip: trip)
        }
        .alert("删除这趟旅行？", isPresented: Binding(
            get: { tripToDelete != nil },
            set: { if !$0 { tripToDelete = nil } }
        ), presenting: tripToDelete) { trip in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { animateDeletion(trip) }
        } message: { trip in
            Text(L("「\(trip.title)」的行程、清单、票券和提醒都会从设备移除。",
                   "All stops, checklists, passes, and alerts for \"\(trip.title)\" will be removed."))
        }
        .alert("分享旅行", isPresented: $showSharePlaceholder) {
            Button("好", role: .cancel) {}
        } message: {
            Text("分享功能尚未开放。")
        }
    }

    private var header: some View {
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
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
    }

    private var emptyState: some View {
        EmptyTravelState(icon: "magnifyingglass",
                         message: "没有匹配的旅行",
                         actionTitle: "清除搜索") { query = "" }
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
        if active.isEmpty && archived.isEmpty { rows.append(.empty) }
        if !archived.isEmpty {
            rows.append(.historyShelf)
            if isHistoryOpen { rows.append(contentsOf: archived.map(LibraryRow.card)) }
        }
        return rows
    }

    private func moveRows(_ rows: [LibraryRow], from offsets: IndexSet, to destination: Int) {
        guard !busy, let index = offsets.first, rows.indices.contains(index),
              let group = rows[index].trip?.listGroup,
              offsets.allSatisfy({ rows.indices.contains($0) && rows[$0].trip?.listGroup == group }),
              (0...rows.count).contains(destination) else { return }

        var proposed = rows
        proposed.move(fromOffsets: offsets, toOffset: destination)
        let visibleBefore = rows.compactMap(\.trip).filter { $0.listGroup == group }.map(\.id)
        let visibleAfter = proposed.compactMap(\.trip).filter { $0.listGroup == group }.map(\.id)
        guard visibleBefore != visibleAfter else { return }
        let visible = Set(visibleBefore)
        var replacement = visibleAfter.makeIterator()
        let order = (trips + history).filter { $0.listGroup == group }.map { trip in
            visible.contains(trip.id) ? (replacement.next() ?? trip.id) : trip.id
        }
        // List already animates the interactive drop. Persist its order without reanimating the cells.
        withoutListAnimation { _ = reorder(order, group) }
    }

    private func historyShelf(_ archived: [Trip], showsDivider: Bool) -> some View {
        return VStack(alignment: .leading, spacing: 18) {
            if showsDivider {
                Divider().overlay(Palette.edge)
            }
            Button {
                guard !isFiltering && !busy else { return }
                withAnimation(motion) { historyExpanded.toggle() }
            } label: {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("历史旅程").font(.title2.bold()).foregroundStyle(Palette.ink)
                            Text(L("\(archived.count) 趟已回程", "\(archived.count) past trips"))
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
                    if !isHistoryOpen && !archived.isEmpty {
                        historyStack(archived)
                            .transition(placement == nil ? .offset(y: -10).combined(with: .opacity) : .identity)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isFiltering || busy)
            .accessibilityLabel(L("历史旅程，\(archived.count) 趟已回程", "Past trips, \(archived.count) archived"))
            .accessibilityValue(isHistoryOpen ? L("已展开", "Expanded") : L("已折叠", "Collapsed"))
            .accessibilityHint(isHistoryOpen ? L("收起卡片", "Collapse deck") : L("展开卡片", "Expand deck"))
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
    }

    private func historyStack(_ archived: [Trip]) -> some View {
        let visible = Array(archived.prefix(3))
        let revision = layoutRevision

        return ZStack(alignment: .top) {
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, trip in
                let pose = Self.stackPose(in: .zero, index: index, count: visible.count)
                cardFace(trip, isCurrent: false, height: Self.stackHeight)
                    .opacity(isInFlight(trip.id) ? 0 : 1)
                    .scaleEffect(pose.scale, anchor: .top)
                    .offset(y: pose.frame.minY)
                    .shadow(color: Palette.ink.opacity(pose.shadowOpacity), radius: 9, x: 0, y: 4)
                    .zIndex(pose.depth)
            }
        }
        .frame(height: Self.stackHeight + CGFloat(max(0, visible.count - 1)) * Self.stackSpacing)
        .onGeometryChange(for: MeasuredFrame.self) { proxy in
            MeasuredFrame(revision: revision, rect: proxy.frame(in: .named(Self.cardSpace)))
        } action: { frame in
            if frame.revision == layoutRevision { shelfFrame = frame }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private static func stackPose(in shelf: CGRect, index: Int, count: Int) -> CardPose {
        CardPose(frame: CGRect(x: shelf.minX, y: shelf.minY + CGFloat(count - 1 - index) * stackSpacing,
                               width: shelf.width, height: stackHeight),
                 scale: 1 - CGFloat(index) * 0.047, shadowOpacity: 0.16, depth: Double(count - index))
    }

    private func isInFlight(_ id: UUID) -> Bool {
        placement?.cards.contains { $0.id == id } == true
    }

    private func row(for trip: Trip) -> some View {
        let historical = trip.isHistorical
        let revision = layoutRevision
        let pinTitle = trip.pinnedAt == nil ? L("置顶", "Pin") : L("取消置顶", "Unpin")
        let pinIcon = trip.pinnedAt == nil ? "pin" : "pin.slash"

        return cardFace(trip, isCurrent: current == trip.id)
            .frame(maxWidth: 640)
            .onGeometryChange(for: MeasuredFrame.self) { proxy in
                MeasuredFrame(revision: revision, rect: proxy.frame(in: .named(Self.cardSpace)))
            } action: { frame in
                if frame.revision == layoutRevision { cardFrames[trip.id] = frame }
            }
            .frame(maxWidth: .infinity)
            .onAppear { visibleCards.insert(trip.id) }
            .onDisappear { visibleCards.remove(trip.id) }
            .scaleEffect(x: 1, y: shrinkingTrip == trip.id ? 0.009 : 1)
            .opacity(hiddenTrip == trip.id || isInFlight(trip.id) ? 0 : 1)
            .allowsHitTesting(!busy)
        .contentShape(.dragPreview, .rect(cornerRadius: 28))
        .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 12, trailing: 20))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if historical {
                Button("重游", systemImage: "arrow.counterclockwise") {
                    animatePlacement(trip, exitsAbove: true) { restore(trip) }
                }
                .tint(Palette.accent)
            } else {
                Button("已回程", systemImage: "archivebox") {
                    animatePlacement(trip, exitsAbove: false) { archive(trip) }
                }
                .tint(Palette.aqua)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("删除", systemImage: "trash") { if !busy { tripToDelete = trip } }
                .tint(.red)
            if !historical {
                Button(pinTitle, systemImage: pinIcon) {
                    animatePlacement(trip, exitsAbove: trip.pinnedAt == nil) { togglePin(trip) }
                }
                .tint(Palette.accent)
                Button("分享", systemImage: "square.and.arrow.up") { showSharePlaceholder = true }
                    .tint(Palette.aqua)
            }
        }
    }

    private func cardFace(_ trip: Trip, isCurrent: Bool, height: CGFloat = 226) -> some View {
        ZStack(alignment: .topTrailing) {
            Button {
                searchFocused = false
                if trip.isHistorical { viewingHistory = trip }
                else { select(trip) }
            } label: {
                TripCover(trip: trip, height: height, showsTripInfo: true, isCurrent: isCurrent)
                    .contentShape(.rect(cornerRadius: 28))
            }
            .buttonStyle(.plain)

            if !trip.isHistorical && trip.canEdit {
                GlassIconButton(icon: "pencil", title: L("编辑 \(trip.title)", "Edit \(trip.title)")) { edit(trip) }
                    .padding(13)
            }
        }
    }

    private func withoutListAnimation<Result>(_ change: () -> Result) -> Result {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        return withTransaction(transaction, change)
    }

    private func animatePlacement(_ trip: Trip, exitsAbove: Bool, change: () -> Bool) {
        guard !busy else { return }
        let viewport = CGRect(origin: .zero, size: viewportSize)
        let active = trips.filter(matchesSearch)
        let archived = history.filter(matchesSearch)
        let rows = rowsForDisplay(active: active, archived: archived)
        let poses = measuredPoses(rows: rows, archived: archived, revision: layoutRevision)
        let cards = (active + archived).compactMap { item -> MovingCard? in
            guard var pose = poses[item.id],
                  pose.depth > 0 || visibleCards.contains(item.id),
                  !pose.frame.isEmpty, viewport.intersects(pose.frame) else { return nil }
            // The native swipe action can still be closing. Start at the row’s resting horizontal position.
            pose.frame.origin.x = (viewport.width - pose.frame.width) / 2
            return MovingCard(trip: item, isCurrent: current == item.id, origin: pose)
        }
        guard !reduceMotion, cards.contains(where: { $0.id == trip.id }) else {
            withAnimation(motion) { _ = change() }
            return
        }

        withoutListAnimation {
            guard change() else { return }
            layoutRevision += 1
            placement = CardPlacement(revision: layoutRevision, movedID: trip.id, exitsAbove: exitsAbove, cards: cards)
        }
    }

    private func measuredPoses(rows: [LibraryRow], archived: [Trip], revision: Int) -> [UUID: CardPose] {
        var poses: [UUID: CardPose] = [:]
        for trip in rows.compactMap(\.trip) {
            guard let measured = cardFrames[trip.id], measured.revision == revision, !measured.rect.isEmpty else { continue }
            poses[trip.id] = CardPose(frame: measured.rect)
        }
        if !isHistoryOpen, let shelfFrame, shelfFrame.revision == revision, !shelfFrame.rect.isEmpty {
            let count = min(3, archived.count)
            for (index, trip) in archived.prefix(count).enumerated() {
                poses[trip.id] = Self.stackPose(in: shelfFrame.rect, index: index, count: count)
            }
        }
        return poses
    }

    private func destinations(for move: CardPlacement, rows: [LibraryRow], archived: [Trip]) -> [UUID: CardPose] {
        var targets = measuredPoses(rows: rows, archived: archived, revision: move.revision)
        if !isHistoryOpen, let shelfFrame, shelfFrame.revision == move.revision {
            for card in move.cards where card.origin.depth > 0 && targets[card.id] == nil {
                guard archived.contains(where: { $0.id == card.id }) else { continue }
                // A fourth card slips behind the three-card preview.
                var pose = Self.stackPose(in: shelfFrame.rect, index: 2, count: 3)
                pose.frame.origin.y -= 12
                pose.scale *= 0.96
                pose.opacity = 0
                targets[card.id] = pose
            }
        }
        return targets
    }

    private func beginFlight(to targets: [UUID: CardPose], allowOffscreen: Bool = false) {
        guard let placement, movingPoses.isEmpty,
              allowOffscreen || placement.cards.allSatisfy({ targets[$0.id] != nil }) else { return }
        let poses = Dictionary(uniqueKeysWithValues: placement.cards.map { card in
            if let target = targets[card.id] { return (card.id, target) }
            var pose = card.origin
            if card.id == placement.movedID {
                pose.frame.origin.y = placement.exitsAbove ? -pose.frame.height : viewportSize.height
            } else {
                pose.opacity = 0
            }
            return (card.id, pose)
        })

        withAnimation(.smooth(duration: 0.50), completionCriteria: .removed) {
            movingPoses = poses
        } completion: {
            withoutListAnimation {
                self.placement = nil
                movingPoses = [:]
            }
        }
    }

    private func animateDeletion(_ trip: Trip) {
        guard !busy else { return }
        if reduceMotion {
            _ = delete(trip)
            return
        }

        withAnimation(.easeInOut(duration: 0.26)) { shrinkingTrip = trip.id }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(260))
            withAnimation(.easeOut(duration: 0.23)) { hiddenTrip = trip.id }
            try? await Task.sleep(for: .milliseconds(230))
            let removed = withAnimation(.smooth(duration: 0.39)) { delete(trip) }
            if removed { try? await Task.sleep(for: .milliseconds(390)) }
            withoutListAnimation {
                shrinkingTrip = nil
                hiddenTrip = nil
            }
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
        .overlay {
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
                            if choice == scope {
                                Label {
                                    Text(choice.label)
                                } icon: {
                                    if let checkmark = UIImage(systemName: "checkmark") {
                                        Image(uiImage: checkmark.withTintColor(UIColor(Palette.success),
                                                                               renderingMode: .alwaysOriginal))
                                            .renderingMode(.original)
                                    }
                                }
                            } else {
                                Text(choice.label)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 9) {
                        Text(scope.label).font(.headline)
                        Image(systemName: "chevron.down").font(.footnote.weight(.semibold))
                    }
                    .foregroundStyle(Palette.ink)
                }
                .accessibilityLabel(L("切换清单，当前为\(scope.label)", "Switch checklist, current: \(scope.label)"))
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
        .accessibilityValue(L("\(progress.total) 项中已完成 \(progress.completed) 项", "\(progress.completed) of \(progress.total) completed"))
    }

    private var completionCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Palette.success)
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
            let scopeTitle = scope.phase?.label ?? L("清单", "Checklist")
            EmptyTravelState(icon: "checklist",
                             message: L("还没有\(scopeTitle)项目", "No \(scopeTitle) Items"),
                             actionTitle: "添加项目",
                             actionIcon: "plus") {
                editor = EditorRoute(item: nil, phase: scope.phase ?? progress.suggestedScope.phase ?? .beforeDeparture)
            }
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
        .contentShape(.contextMenuPreview, .rect(cornerRadius: 14))
        .contextMenu {
            Button("编辑", systemImage: "pencil") {
                editor = EditorRoute(item: item, phase: item.phase)
            }
            Button("移除", systemImage: "trash", role: .destructive) {
                updateChecklist { $0.checklist.removeAll { $0.id == item.id } }
            }
        }
    }

    @ViewBuilder
    private func completionMark(_ checked: Bool, size: CGFloat) -> some View {
        ZStack {
            if checked {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: size, weight: .semibold)).foregroundStyle(Palette.success)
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
                FormInputField(title: "项目名称", text: $item.title)
                Picker("清单属性", selection: $item.phase) {
                    ForEach(ChecklistPhase.allCases) { Text($0.label).tag($0) }
                }
                Picker("分类", selection: $item.group) {
                    ForEach(ChecklistGroup.allCases) { Text($0.label).tag($0) }
                }
                if item.group == .custom {
                    FormInputField(title: "自定义分类标题", text: Binding(
                        get: { item.customGroupTitle ?? "" },
                        set: { item.customGroupTitle = $0 }
                    ))
                }
            }
            .scrollContentBackground(.hidden)
            .background { TravelBackground() }
            .navigationTitle(LocalizedStringKey(isNew ? "添加清单项目" : "编辑清单项目"))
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
