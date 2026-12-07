import ImageIO
import MapKit
import PhotosUI
import SwiftUI
import UIKit

extension TravelPlace {
    init(mapItem: MKMapItem) {
        let point = mapItem.location.coordinate
        self.init(name: mapItem.name ?? "", address: mapItem.address?.fullAddress ?? "",
                  latitude: point.latitude, longitude: point.longitude,
                  zoneID: mapItem.timeZone?.identifier)
    }

    var coordinate: CLLocationCoordinate2D? {
        guard let point = coordinates else { return nil }
        return CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
    }

    var mapItem: MKMapItem? {
        guard let point = coordinates else { return nil }
        let item = MKMapItem(location: CLLocation(latitude: point.latitude, longitude: point.longitude), address: nil)
        item.name = label
        return item
    }

    func directionsURL(from origin: TravelPlace? = nil, mode: String? = nil) -> URL? {
        let destination = mapsDestination
        guard !destination.isEmpty else { return nil }
        var url = URLComponents()
        url.scheme = "https"
        url.host = "maps.apple.com"
        url.path = "/directions"
        var parameters = [URLQueryItem(name: "destination", value: destination)]
        if let origin, !origin.mapsDestination.isEmpty {
            parameters.append(URLQueryItem(name: "source", value: origin.mapsDestination))
        }
        if let mode { parameters.append(URLQueryItem(name: "mode", value: mode)) }
        url.queryItems = parameters
        return url.url
    }
}

struct PlaceEditor: View {
    var title: String
    @Binding var place: TravelPlace
    var searchContext = ""
    var supportsAddress = true
    @State private var searching = false

    var body: some View {
        TextField(title, text: Binding(
            get: { place.name },
            set: { value in clearCoordinates(); place.name = value }
        ))
        if supportsAddress {
            TextField("详细地址（选填）", text: Binding(
                get: { place.address },
                set: { value in clearCoordinates(); place.address = value }
            ))
        }
        Button {
            searching = true
        } label: {
            Label(place.coordinates != nil ? "更改地图位置" : "在地图上搜索\(title)",
                  systemImage: place.coordinates != nil ? "mappin.circle.fill" : "magnifyingglass")
        }
        .sheet(isPresented: $searching) {
            PlaceSearchSheet(initialQuery: place.query, context: searchContext) { place = $0 }
        }
    }

    private func clearCoordinates() {
        place.latitude = nil
        place.longitude = nil
        place.zoneID = nil
    }
}

struct PlaceSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    let context: String
    let selected: (TravelPlace) -> Void
    @State private var query: String
    @State private var candidates: [TravelPlace] = []
    @State private var choice: TravelPlace?
    @State private var searching = false
    @State private var error: String?
    @State private var position: MapCameraPosition = .automatic
    @State private var searchTask: Task<Void, Never>?

    init(initialQuery: String, context: String = "", selected: @escaping (TravelPlace) -> Void) {
        _query = State(initialValue: initialQuery)
        self.context = context
        self.selected = selected
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("地名、车站、机场或地址", text: $query)
                            .submitLabel(.search)
                            .onSubmit(search)
                        Button("搜索", action: search).disabled(query.trimmed.isEmpty)
                    }
                    if searching { ProgressView("正在搜索 Apple 地图") }
                    if let error { Text(error).foregroundStyle(.secondary) }
                }
                if let choice, let coordinate = choice.coordinate {
                    Section("地图预览") {
                        Map(position: $position) { Marker(choice.label, coordinate: coordinate) }
                            .frame(height: 145)
                            .clipShape(.rect(cornerRadius: 12))
                        Button("使用 \(choice.label)", systemImage: "checkmark.circle.fill") {
                            selected(choice)
                            dismiss()
                        }
                    }
                }
                if !candidates.isEmpty {
                    Section("搜索结果") {
                        ForEach(candidates, id: \.self) { candidate in
                            Button {
                                show(candidate)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(candidate.label).foregroundStyle(.primary)
                                    if !candidate.address.isEmpty {
                                        Text(candidate.address).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { TravelBackground() }
            .navigationTitle("选择地图位置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
            .task {
                if !query.trimmed.isEmpty { search() }
            }
            .onDisappear { searchTask?.cancel() }
        }
    }

    private func search() {
        let keyword = query.trimmed
        guard !keyword.isEmpty else { return }
        searchTask?.cancel()
        candidates = []
        choice = nil
        error = nil
        searching = true
        searchTask = Task {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = context.isEmpty || keyword.localizedCaseInsensitiveContains(context)
                ? keyword : "\(keyword) \(context)"
            do {
                let result = try await MKLocalSearch(request: request).start()
                guard !Task.isCancelled else { return }
                var seen: Set<TravelPlace> = []
                candidates = result.mapItems.map(TravelPlace.init(mapItem:)).filter {
                    !$0.label.isEmpty && seen.insert($0).inserted
                }
                if let first = candidates.first { show(first) }
                else { error = "没有找到地点。可以换个关键词，或保留手动填写的地址。" }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = "暂时无法搜索地图。请检查网络，或保留手动填写的地址。"
            }
            if !Task.isCancelled { searching = false }
        }
    }

    private func show(_ place: TravelPlace) {
        choice = place
        if let coordinate = place.coordinate {
            position = .region(MKCoordinateRegion(center: coordinate,
                                                  latitudinalMeters: 2_700, longitudinalMeters: 2_700))
        }
    }
}

enum ImportedPhoto {
    static func optimizedData(_ data: Data, maximumSize: Int, preserveDetail: Bool) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumSize
              ] as CFDictionary) else { return nil }
        let photo = UIImage(cgImage: image)
        return preserveDetail ? photo.pngData() : photo.jpegData(compressionQuality: 0.83)
    }
}

struct CoverEditor: View {
    @Binding var trip: Trip
    @State private var picked: PhotosPickerItem?
    @State private var importing = false
    @State private var error = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TripCover(trip: trip, showDates: false, height: 172)
            HStack(spacing: 8) {
                ForEach(CoverTheme.allCases) { theme in
                    Button {
                        trip.cover = nil
                        trip.coverImage = nil
                        trip.coverTheme = theme
                    } label: {
                        Text(theme.label)
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 13).padding(.vertical, 8)
                            .foregroundStyle(trip.coverTheme == theme && trip.coverImage == nil ? Palette.accent : Palette.ink)
                    }
                    .buttonStyle(.glass)
                    .disabled(importing)
                }
            }
            PhotosPicker(selection: $picked, matching: .images) {
                Label(importing ? "正在读取照片" : "从相册选封面", systemImage: "photo")
                    .font(.subheadline.weight(.semibold))
            }
            .disabled(importing)
            if error { Text("照片读取失败，请重新选择。").font(.caption).foregroundStyle(Palette.amber) }
        }
        .onChange(of: picked) { _, photo in
            guard let photo else { return }
            importing = true
            error = false
            Task {
                defer { importing = false; picked = nil }
                guard let data = try? await photo.loadTransferable(type: Data.self),
                      let image = ImportedPhoto.optimizedData(data, maximumSize: 1600, preserveDetail: false) else {
                    error = true
                    return
                }
                trip.coverImage = image
                trip.cover = nil
                trip.coverTheme = nil
            }
        }
    }
}

