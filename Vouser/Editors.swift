import PhotosUI
import SwiftUI
import UIKit

struct TripEditor: View {
    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Trip
    @State private var validation: String?
    var saved: (Trip) -> Void

    init(existing: Trip, saved: @escaping (Trip) -> Void) {
        var copy = existing
        if copy.overview == nil {
            copy.overview = TripOverview(
                destination: TravelPlace(name: copy.destination, zoneID: copy.zoneID),
                originZoneID: copy.zoneID
            )
        }
        _draft = State(initialValue: copy)
        self.saved = saved
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("旅行信息") {
                    FloatingLabelField(title: "旅行名称", text: $draft.title)
                    ZoneLink(title: "旅行时区", zoneID: $draft.zoneID, date: draft.start.date(in: draft.zone))
                }
                Section("旅行路线") {
                    PlaceEditor(title: "始发地", place: plan(\.origin), supportsAddress: false)
                    PlaceEditor(title: "目的地", place: plan(\.destination), supportsAddress: false)
                    FloatingLabelField(title: "备注", text: plan(\.notes), axis: .vertical, lineLimit: 2...5)
                }
                Section("封面") { CoverEditor(trip: $draft) }
                Section("旅行日期") {
                    DatePicker("出发日期", selection: dayBinding(\.start), displayedComponents: .date)
                    DatePicker("结束日期", selection: dayBinding(\.end),
                               in: draft.start.date(in: .gmt)..., displayedComponents: .date)
                }
                .environment(\.calendar, TravelDay.calendar(.gmt))
                .environment(\.timeZone, .gmt)

            }
            .scrollContentBackground(.hidden)
            .background { TravelBackground() }
            .navigationTitle("编辑旅行")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .disabled(draft.title.trimmed.isEmpty)
                }
            }
            .onChange(of: draft.overview?.origin) { _, place in
                if let zone = place?.zoneID { draft.overview?.originZoneID = zone }
            }
            .onChange(of: draft.overview?.destination) { _, place in
                if let zone = place?.zoneID { draft.zoneID = zone }
            }
            .alert("请检查旅行资料", isPresented: Binding(
                get: { validation != nil },
                set: { if !$0 { validation = nil } }
            )) {
                Button("好", role: .cancel) { validation = nil }
            } message: {
                Text(validation ?? "")
            }
        }
    }

    private func plan<Value>(_ key: WritableKeyPath<TripOverview, Value>) -> Binding<Value> {
        Binding(
            get: { (draft.overview ?? TripOverview(originZoneID: draft.zoneID))[keyPath: key] },
            set: { value in
                var overview = draft.overview ?? TripOverview(originZoneID: draft.zoneID)
                overview[keyPath: key] = value
                draft.overview = overview
            }
        )
    }

    private func dayBinding(_ field: WritableKeyPath<Trip, TravelDay>) -> Binding<Date> {
        Binding {
            draft[keyPath: field].date(in: .gmt)
        } set: { date in
            draft[keyPath: field] = TravelDay(date, in: .gmt)
            if draft.end < draft.start { draft.end = draft.start }
        }
    }

    private func save() {
        if let origin = draft.overview?.origin, !origin.label.isEmpty, origin.coordinates == nil {
            validation = L("请在地图上选定始发地位置。", "Select the origin on the map.")
            return
        }
        guard draft.overview?.destination.coordinates != nil else {
            validation = L("请在地图上选定目的地位置，以便计算路线与时区。", "Select the destination on the map for routing & time zone.")
            return
        }
        guard draft.end < draft.start.adding(366) else {
            validation = L("一趟旅行最多安排 366 天。", "Trips can span up to 366 days.")
            return
        }
        guard draft.stops.allSatisfy({ draft.contains($0.day) }) else {
            validation = L("新日期范围外仍有行程。请先移动这些行程，再缩短旅行日期。", "Some stops fall outside the new dates. Move them first.")
            return
        }
        draft.title = draft.title.trimmed
        draft.destination = draft.overview?.destination.label ?? draft.destination.trimmed
        if store.save(draft) {
            saved(draft)
            dismiss()
        }
    }
}

struct ZoneLink: View {
    let title: String
    @Binding var zoneID: String
    var date: Date = .now

    var body: some View {
        NavigationLink {
            ZonePicker(selection: $zoneID, date: date)
        } label: {
            LabeledContent(LocalizedStringKey(title)) {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(zoneID.zoneLabel)
                    Text(zoneID.travelZone.utcOffsetLabel(at: date))
                        .font(.caption.monospacedDigit())
                }
            }
        }
    }
}

private struct ZonePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: String
    let date: Date
    @State private var query = ""
    private static let choices = Array(Set(TimeZone.knownTimeZoneIdentifiers + ["GMT"])).sorted()
    private static let cities: [String: String] = [
        "Asia/Tokyo": "东京", "Asia/Shanghai": "北京 上海 中国", "Asia/Singapore": "新加坡",
        "Asia/Hong_Kong": "香港", "Asia/Taipei": "台北", "Asia/Seoul": "首尔",
        "Asia/Bangkok": "曼谷", "Asia/Kuala_Lumpur": "吉隆坡", "Asia/Dubai": "迪拜",
        "Europe/London": "伦敦", "Europe/Paris": "巴黎", "Europe/Rome": "罗马",
        "America/Los_Angeles": "洛杉矶", "America/New_York": "纽约",
        "America/Vancouver": "温哥华", "America/Toronto": "多伦多",
        "Australia/Sydney": "悉尼", "Pacific/Auckland": "奥克兰", "Pacific/Honolulu": "檀香山"
    ]

    var body: some View {
        let search = query.trimmed
        let offsetSearch = search.replacingOccurrences(of: "-", with: "−")
        List {
            ForEach(Self.choices.filter {
                search.isEmpty || $0.localizedCaseInsensitiveContains(search)
                    || $0.zoneLabel.localizedCaseInsensitiveContains(search)
                    || (Self.cities[$0]?.contains(search) ?? false)
                    || $0.travelZone.utcOffsetLabel(at: date).localizedCaseInsensitiveContains(offsetSearch)
                    || ($0.travelZone.abbreviation(for: date)?.localizedCaseInsensitiveContains(search) ?? false)
            }, id: \.self) { identifier in
                Button {
                    selection = identifier
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(Self.cities[identifier] ?? identifier.zoneLabel)
                                .foregroundStyle(.primary)
                            Text(zoneCode(identifier)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(identifier.travelZone.utcOffsetLabel(at: date))
                            .font(.caption.monospacedDigit()).foregroundStyle(Palette.muted)
                        if selection == identifier { Image(systemName: "checkmark").foregroundStyle(Palette.success) }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background { TravelBackground() }
        .searchable(text: $query, prompt: "搜索城市或时区")
        .navigationTitle("选择时区")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func zoneCode(_ identifier: String) -> String {
        guard let abbreviation = identifier.travelZone.abbreviation(for: date),
              abbreviation != identifier,
              !abbreviation.hasPrefix("GMT+"), !abbreviation.hasPrefix("GMT-") else { return identifier }
        return "\(identifier) · \(abbreviation)"
    }
}
