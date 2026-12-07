import SwiftUI

struct TripsPage: View {
    let trips: [Trip]
    let history: [Trip]
    let current: UUID?
    var add: () -> Void
    var select: (Trip) -> Void
    var edit: (Trip) -> Void
    var togglePin: (Trip) -> Void
    var archive: (Trip) -> Void
    var restore: (Trip) -> Void
    var requestDeletion: (Trip) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var historyExpanded = false
    @State private var viewingHistory: Trip?
    @State private var showSharePlaceholder = false

    var body: some View {
        List {
            header
                .listRowInsets(EdgeInsets(top: 14, leading: 20, bottom: 10, trailing: 20))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            if trips.isEmpty {
                EmptyTravelState(icon: "suitcase.rolling", title: "还没有当前旅行",
                                 message: history.isEmpty ? "点按上方的加号开始计划。" : "可以新建旅行，或从历史旅程中恢复一趟。")
                    .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 12, trailing: 20))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                ForEach(trips) { trip in
                    row(for: trip)
                }
            }

            if !history.isEmpty {
                historyShelf
                    .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                if historyExpanded {
                    ForEach(history) { trip in
                        row(for: trip)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollIndicators(.hidden)
        .scrollContentBackground(.hidden)
        .background { TravelBackground() }
        .onChange(of: history.isEmpty) { _, isEmpty in
            if isEmpty { historyExpanded = false }
        }
        .sheet(item: $viewingHistory) { trip in
            ArchivedTripPage(trip: trip)
        }
        .alert("分享旅行", isPresented: $showSharePlaceholder) {
            Button("好", role: .cancel) {}
        } message: {
            Text("分享功能尚未开放。")
        }
    }

    private var header: some View {
        HStack {
            Text("我的旅行").font(.largeTitle.bold()).foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            GlassIconButton(icon: "plus", title: "新建旅行", action: add)
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
    }

    private var historyShelf: some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider().overlay(Palette.edge)
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.34)) { historyExpanded.toggle() }
            } label: {
                VStack(alignment: .leading, spacing: 13) {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("历史旅程").font(.title2.bold()).foregroundStyle(Palette.ink)
                            Text("\(history.count) 趟已回程")
                                .font(.subheadline).foregroundStyle(Palette.muted)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.down")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.accent)
                            .rotationEffect(.degrees(historyExpanded ? 180 : 0))
                            .frame(width: 40, height: 40)
                            .background(Palette.panel, in: Circle())
                    }
                    if !historyExpanded { historyStack }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("历史旅程，\(history.count) 趟已回程")
            .accessibilityValue(historyExpanded ? "已展开" : "已折叠")
            .accessibilityHint(historyExpanded ? "收起卡片" : "展开卡片")
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
    }

    private var historyStack: some View {
        let visible = Array(history.prefix(3))
        let gap: CGFloat = 14
        let height: CGFloat = 124

        return ZStack(alignment: .top) {
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, trip in
                TripCover(trip: trip, showDates: false, height: height)
                    .scaleEffect(1 - CGFloat(index) * 0.055, anchor: .top)
                    .offset(y: CGFloat(visible.count - 1 - index) * gap)
                    .shadow(color: Palette.ink.opacity(0.14), radius: 7, x: 0, y: 3)
                    .zIndex(Double(visible.count - index))
            }
        }
        .frame(height: height + CGFloat(max(0, visible.count - 1)) * gap)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func row(for trip: Trip) -> some View {
        let historical = trip.isHistorical
        let pinTitle = trip.pinnedAt == nil ? "置顶" : "取消置顶"
        let pinIcon = trip.pinnedAt == nil ? "pin" : "pin.slash"

        return VStack(alignment: .leading, spacing: 10) {
            Button {
                if historical { viewingHistory = trip }
                else { select(trip) }
            } label: {
                TripCover(trip: trip)
                    .contentShape(.rect(cornerRadius: 28))
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                if !historical && trip.pinnedAt != nil {
                    Image(systemName: "pin.fill")
                        .foregroundStyle(Palette.accent)
                        .accessibilityLabel("已置顶")
                }
                Label("\(trip.stops.count) 项行程", systemImage: "calendar")
                Spacer(minLength: 4)
                if let returned = trip.returnedAt {
                    Label("\(returned.travelText("M月d日", in: trip.zone)) 归档",
                          systemImage: "archivebox")
                } else {
                    if current == trip.id {
                        Label("当前显示", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Palette.accent)
                    }
                    Button("编辑") { edit(trip) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("编辑 \(trip.title)")
                }
            }
            .font(.footnote)
            .foregroundStyle(Palette.muted)
            .padding(.horizontal, 4)
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 12, trailing: 20))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if historical {
                Button("重游", systemImage: "arrow.counterclockwise") { restore(trip) }
                    .tint(Palette.accent)
            } else {
                Button("已回程", systemImage: "archivebox") { archive(trip) }
                    .tint(Palette.aqua)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("删除", systemImage: "trash") { requestDeletion(trip) }
                .tint(.red)
            if !historical {
                Button(pinTitle, systemImage: pinIcon) { togglePin(trip) }
                    .tint(Palette.accent)
            }
            Button("分享", systemImage: "square.and.arrow.up") { showSharePlaceholder = true }
                .tint(Palette.aqua)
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
    let trip: Trip
    @State private var editingItem: ChecklistItem?
    @State private var showEntry = false

    private var done: Int { trip.checklist.filter(\.done).count }

    var body: some View {
        ZStack {
            TravelBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("行前清单").font(.largeTitle.bold()).foregroundStyle(Palette.ink)
                                .accessibilityAddTraits(.isHeader)
                            Text(trip.title).font(.subheadline).foregroundStyle(Palette.muted)
                        }
                        Spacer()
                        GlassIconButton(icon: "plus", title: "添加清单项目") {
                            editingItem = nil
                            showEntry = true
                        }
                    }
                    progress
                    if trip.checklist.isEmpty {
                        EmptyTravelState(icon: "checklist", title: "准备从这里开始",
                                         message: "添加模板，或创建自己的清单项目。")
                    }
                    ForEach(ChecklistGroup.allCases) { group in
                        let items = trip.checklist.filter { $0.group == group }
                        if !items.isEmpty { section(group, items: items) }
                    }
                    Menu {
                        ForEach(ChecklistGroup.allCases) { group in
                            Button(group.label, systemImage: group.icon) { addTemplate(group) }
                        }
                    } label: {
                        Label("使用准备模板", systemImage: "list.bullet.clipboard")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                }
                .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 25)
                .frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .sheet(isPresented: $showEntry) {
            ChecklistEntry(item: editingItem) { item in
                guard var latest = store.trip(trip.id) else { return false }
                if let index = latest.checklist.firstIndex(where: { $0.id == item.id }) {
                    latest.checklist[index] = item
                } else {
                    latest.checklist.append(item)
                }
                return store.save(latest)
            }
        }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("准备进度", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                Spacer()
                Text("\(done) / \(trip.checklist.count)")
                    .font(.system(.subheadline, design: .monospaced, weight: .semibold))
                    .foregroundStyle(Palette.accent)
            }
            ProgressView(value: Double(done), total: Double(max(trip.checklist.count, 1)))
                .tint(Palette.accent)
                .accessibilityLabel("准备进度")
        }
        .padding(16)
        .travelPanel()
    }

    private func section(_ group: ChecklistGroup, items: [ChecklistItem]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(group.label, systemImage: group.icon)
                .font(.headline).foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(items) { item in
                    Button {
                        guard var latest = store.trip(trip.id),
                              let index = latest.checklist.firstIndex(where: { $0.id == item.id }) else { return }
                        latest.checklist[index].done.toggle()
                        store.save(latest)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(item.done ? Palette.accent : Palette.muted)
                                .accessibilityHidden(true)
                            Text(item.title).font(.subheadline)
                                .strikethrough(item.done).foregroundStyle(item.done ? Palette.muted : Palette.ink)
                            Spacer()
                        }
                        .padding(.horizontal, 13).frame(minHeight: 47)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(item.done ? "已完成" : "未完成")
                    .contextMenu {
                        Button("编辑", systemImage: "pencil") {
                            editingItem = item
                            showEntry = true
                        }
                        Button("移除", systemImage: "trash", role: .destructive) {
                            guard var latest = store.trip(trip.id) else { return }
                            latest.checklist.removeAll { $0.id == item.id }
                            store.save(latest)
                        }
                    }
                    if item.id != items.last?.id { Divider().padding(.leading, 43) }
                }
            }
            .travelPanel(radius: 18)
        }
    }

    private func addTemplate(_ group: ChecklistGroup) {
        guard var latest = store.trip(trip.id) else { return }
        let existing = Set(latest.checklist.filter { $0.group == group }.map(\.title))
        latest.checklist.append(contentsOf: (ChecklistItem.titles[group] ?? []).filter {
            !existing.contains($0)
        }.map { ChecklistItem(title: $0, group: group) })
        store.save(latest)
    }
}

private struct ChecklistEntry: View {
    @Environment(\.dismiss) private var dismiss
    @State private var item: ChecklistItem
    private let isNew: Bool
    var save: (ChecklistItem) -> Bool

    init(item: ChecklistItem?, save: @escaping (ChecklistItem) -> Bool) {
        isNew = item == nil
        _item = State(initialValue: item ?? ChecklistItem(title: "", group: .preparation))
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("项目名称", text: $item.title)
                Picker("分类", selection: $item.group) {
                    ForEach(ChecklistGroup.allCases) { Text($0.label).tag($0) }
                }
            }
            .scrollContentBackground(.hidden)
            .background { TravelBackground() }
            .navigationTitle(isNew ? "添加清单项目" : "编辑清单项目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        item.title = item.title.trimmed
                        if save(item) { dismiss() }
                    }
                    .disabled(item.title.trimmed.isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

