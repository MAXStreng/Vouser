import MapKit
import SwiftUI

struct MapSurfacePin: Identifiable, Hashable {
    let id: String
    let title: String
    let latitude: Double
    let longitude: Double

    init(id: String, title: String, coordinate: CLLocationCoordinate2D) {
        self.id = id
        self.title = title
        latitude = coordinate.latitude
        longitude = coordinate.longitude
    }

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

enum MapDisplayBackend: Equatable {
    case amap(String, worldwide: Bool)
    case tomTom(String)

    @MainActor static func configured(for place: TravelPlace?, settings: MapProviderSettings) -> Self? {
        guard let region = GeographicMapProvider.place(place) else { return nil }
        let sources = settings.effectiveSources
        let canDisplayAmap = settings.amapConsent && VOUAmapMapView.hasSDK()
        let checks = MapAvailabilityStore.shared
        if region == .amap {
            if sources.mainlandAmapMap && canDisplayAmap && !settings.keys.amapSDK.isEmpty
                && !checks.hasFailed(.mainlandAmap, .baseMap) {
                return .amap(settings.keys.amapSDK, worldwide: false)
            }
        } else {
            if sources.globalAmapMap && canDisplayAmap && !settings.keys.globalAmapSDK.isEmpty
                && !checks.hasFailed(.globalAmap, .baseMap) {
                return .amap(settings.keys.globalAmapSDK, worldwide: true)
            }
            if sources.globalTomTomMap && !settings.keys.tomTom.isEmpty
                && !checks.hasFailed(.tomTom, .baseMap) {
                return .tomTom(settings.keys.tomTom)
            }
        }
        return nil
    }

    @MainActor static func allowsApple(for place: TravelPlace?, settings: MapProviderSettings) -> Bool {
        guard GeographicMapProvider.place(place) == .amap else { return true }
        let sources = settings.effectiveSources
        if sources.mainlandAppleMap || sources.vouserMainlandMap { return true }
        let canDisplayAmap = settings.amapConsent && VOUAmapMapView.hasSDK()
        let vouserUsable = sources.vouserMainlandMap && canDisplayAmap
        let userUsable = sources.mainlandAmapMap
            && canDisplayAmap
            && !settings.keys.amapSDK.isEmpty
            && !MapAvailabilityStore.shared.hasFailed(.mainlandAmap, .baseMap)
        let amapUsable = vouserUsable || userUsable
        return !amapUsable
    }
}

struct ConfiguredMapSurface: View {
    let backend: MapDisplayBackend
    let region: MKCoordinateRegion
    let pins: [MapSurfacePin]
    var route: MKPolyline?
    var selected: String?
    var select: (String) -> Void

    static func region(for position: MapCameraPosition, fallback: CLLocationCoordinate2D?) -> MKCoordinateRegion {
        if let region = position.region { return region }
        if let rect = position.rect, !rect.isNull { return MKCoordinateRegion(rect) }
        if let camera = position.camera {
            return MKCoordinateRegion(center: camera.centerCoordinate,
                                      latitudinalMeters: max(camera.distance, 1200),
                                      longitudinalMeters: max(camera.distance, 1200))
        }
        return MKCoordinateRegion(center: fallback ?? CLLocationCoordinate2D(latitude: 0, longitude: 0),
                                  latitudinalMeters: fallback == nil ? 12_000_000 : 3_800,
                                  longitudinalMeters: fallback == nil ? 16_000_000 : 3_800)
    }

    var body: some View {
        switch backend {
        case .amap(let key, let worldwide):
            NativeAmapSurface(key: key, worldwide: worldwide, region: region, pins: pins, route: route,
                              selected: selected, select: select)
                .id(backendIdentity)
        case .tomTom(let key):
            TomTomRasterSurface(key: key, region: region, pins: pins, route: route, selected: selected, select: select)
                .id(backendIdentity)
                .overlay(alignment: .bottomLeading) {
                    if let copyright = URL(string: "https://www.tomtom.com/en_gb/legal/") {
                        Link("© TomTom", destination: copyright)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.leading, 8).padding(.bottom, 22)
                    }
                }
        }
    }

    private var backendIdentity: String {
        switch backend {
        case .amap(let key, let worldwide): "amap-\(worldwide)-\(key.hashValue)"
        case .tomTom(let key): "tomtom-\(key.hashValue)"
        }
    }
}

private struct MapCameraStamp: Equatable {
    var centerLat: Double
    var centerLon: Double
    var latDelta: Double
    var lonDelta: Double

    init(_ region: MKCoordinateRegion) {
        centerLat = region.center.latitude
        centerLon = region.center.longitude
        latDelta = region.span.latitudeDelta
        lonDelta = region.span.longitudeDelta
    }
}

private struct NativeAmapSurface: UIViewRepresentable {
    let key: String
    let worldwide: Bool
    let region: MKCoordinateRegion
    let pins: [MapSurfacePin]
    let route: MKPolyline?
    let selected: String?
    let select: (String) -> Void

    final class Coordinator {
        var camera: MapCameraStamp?
        var pins: [MapSurfacePin] = []
        var selected: String?
        var route: MKPolyline?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> VOUAmapMapView {
        let view = VOUAmapMapView(frame: .zero)
        if !view.activate(key: key, worldwide: worldwide) {
            let label = UILabel()
            label.text = "无法启用高德底图，请核对 SDK Key"
            label.font = .preferredFont(forTextStyle: .subheadline)
            label.textAlignment = .center
            label.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                label.centerYAnchor.constraint(equalTo: view.centerYAnchor)
            ])
        }
        return view
    }

    func updateUIView(_ view: VOUAmapMapView, context: Context) {
        view.onSelection = { identifier in
            Task { @MainActor in select(identifier) }
        }
        let stamp = MapCameraStamp(region)
        if stamp != context.coordinator.camera {
            context.coordinator.camera = stamp
            let center = convert(region.center)
            view.setCamera(latitude: center.latitude, longitude: center.longitude,
                           latitudeSpan: region.span.latitudeDelta, longitudeSpan: region.span.longitudeDelta)
        }

        let model = context.coordinator
        guard model.pins != pins || model.selected != selected || model.route !== route else { return }
        model.pins = pins
        model.selected = selected
        model.route = route

        let markers: [[String: Any]] = pins.map { pin in
            let point = convert(pin.coordinate)
            return ["id": pin.id, "title": pin.title, "latitude": point.latitude, "longitude": point.longitude]
        }
        var line: [[NSNumber]] = []
        if let route, route.pointCount >= 2 {
            var routePoints = [CLLocationCoordinate2D](repeating: region.center, count: route.pointCount)
            routePoints.withUnsafeMutableBufferPointer { buffer in
                if let start = buffer.baseAddress {
                    route.getCoordinates(start, range: NSRange(location: 0, length: buffer.count))
                }
            }
            line = routePoints.map { coordinate in
                let point = convert(coordinate)
                return [NSNumber(value: point.latitude), NSNumber(value: point.longitude)]
            }
        }
        view.update(pins: markers, route: line, selected: selected)
    }

    private func convert(_ value: CLLocationCoordinate2D) -> MainlandMapCoordinates.Point {
        let point = MainlandMapCoordinates.Point(latitude: value.latitude, longitude: value.longitude)
        if worldwide { return point }
        if let zone = WorldTimeZoneIndex.bundled?.identifier(latitude: value.latitude, longitude: value.longitude),
           GeographicMapProvider.place(TravelPlace(zoneID: zone)) != .amap { return point }
        return MainlandMapCoordinates.toGCJ(point)
    }
}

private struct TomTomRasterSurface: UIViewRepresentable {
    let key: String
    let region: MKCoordinateRegion
    let pins: [MapSurfacePin]
    let route: MKPolyline?
    let selected: String?
    let select: (String) -> Void

    final class PinAnnotation: MKPointAnnotation {
        var identifier = ""
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var camera: MapCameraStamp?
        var pins: [MapSurfacePin] = []
        var annotations: [PinAnnotation] = []
        var route: MKPolyline?
        var onSelection: ((String) -> Void)?

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            if let tiles = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: tiles) }
            if let polyline = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: polyline)
                renderer.strokeColor = .systemIndigo
                renderer.lineWidth = 5
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            guard annotation is PinAnnotation else { return nil }
            let identifier = "VouserTomTomPin"
            let pin = mapView.dequeueReusableAnnotationView(withIdentifier: identifier) as? MKMarkerAnnotationView
                ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: identifier)
            pin.annotation = annotation
            pin.markerTintColor = .systemIndigo
            pin.canShowCallout = true
            return pin
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            if let pin = view.annotation as? PinAnnotation { onSelection?(pin.identifier) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsScale = true
        var credential = URLComponents()
        credential.queryItems = [URLQueryItem(name: "key", value: key), URLQueryItem(name: "tileSize", value: "256"),
                                 URLQueryItem(name: "language", value: "zh-CN")]
        if let query = credential.percentEncodedQuery {
            let tiles = MKTileOverlay(urlTemplate: "https://api.tomtom.com/map/1/tile/basic/main/{z}/{x}/{y}.png?" + query)
            tiles.canReplaceMapContent = true
            tiles.tileSize = CGSize(width: 256, height: 256)
            tiles.maximumZ = 22
            map.addOverlay(tiles, level: .aboveLabels)
        }
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let model = context.coordinator
        model.onSelection = { identifier in
            Task { @MainActor in select(identifier) }
        }
        let stamp = MapCameraStamp(region)
        if stamp != model.camera {
            model.camera = stamp
            map.setRegion(region, animated: false)
        }

        if model.pins != pins {
            map.removeAnnotations(model.annotations)
            model.pins = pins
            model.annotations = pins.map { pin in
                let item = PinAnnotation()
                item.identifier = pin.id
                item.coordinate = pin.coordinate
                item.title = pin.title
                return item
            }
            map.addAnnotations(model.annotations)
        }
        if model.route !== route {
            if let old = model.route { map.removeOverlay(old) }
            model.route = route
            if let route { map.addOverlay(route, level: .aboveLabels) }
        }

        for pin in model.annotations {
            let active = map.selectedAnnotations.contains { $0 === pin }
            if pin.identifier == selected && !active {
                map.selectAnnotation(pin, animated: false)
            } else if pin.identifier != selected && active {
                map.deselectAnnotation(pin, animated: false)
            }
        }
    }
}
