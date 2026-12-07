import SwiftUI

struct TripsPage: View {
    let trips: [Trip]
    let current: UUID?
    var add: () -> Void
    var select: (UUID) -> Void
    var edit: (UUID) -> Void

    private var sortedTrips: [Trip] {
        trips.sorted { lhs, rhs in
            if lhs.isExample != rhs.isExample { return !lhs.isExample }
            return lhs.start < rhs.start
        }
    }

    var body: some View {
        ZStack {
            TravelBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 21) {
                    HStack {
                        Text("我的旅行").font(.largeTitle.bold()).foregroundStyle(Palette.ink)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        GlassIconButton(icon: "plus", title: "新建旅行", action: add)
                    }
                    if trips.isEmpty {
                        EmptyTravelState(icon: "suitcase.rolling", title: "还没有旅行",
                                         message: "点按上方的加号开始计划。")
                    }
                    ForEach(sortedTrips) { trip in
                        VStack(alignment: .leading, spacing: 10) {
                            Button { select(trip.id) } label: {
                                TripCover(trip: trip)
                                    .contentShape(.rect(cornerRadius: 28))
                            }
                            .buttonStyle(.plain)
                            HStack {
                                Label("\(trip.stops.count) 项行程", systemImage: "calendar")
                                Spacer()
                                if current == trip.id {
                                    Label("当前显示", systemImage: "checkmark.circle.fill")
                                        .foregroundStyle(Palette.accent)
                                }
                                Button("编辑") { edit(trip.id) }
                                    .padding(.leading, 7)
                                    .accessibilityLabel("编辑 \(trip.title)")
                            }
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                            .padding(.horizontal, 4)
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 25)
                .frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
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

