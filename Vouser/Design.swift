import SwiftUI
import UIKit

enum Palette {
    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static let background = adaptive(0xFAFAFF, 0x10121D)
    static let surface = adaptive(0xFFFFFF, 0x252838)
    static let panel = surface.opacity(0.87)
    static let edge = adaptive(0x485299, 0xB8BFF5).opacity(0.20)
    static let ink = adaptive(0x181C33, 0xF4F4FF)
    static let muted = adaptive(0x545C78, 0xBBC2D6)
    static let accent = adaptive(0x4045BA, 0xADB0FF)
    static let success = adaptive(0x1F784A, 0x84DFAB)
    static let danger = adaptive(0xC73338, 0xFF9398)
    static let successOnDark = Color(red: 0.48, green: 0.91, blue: 0.65)
    static let aqua = adaptive(0x1F66AD, 0x8EC7FF)
    static let amber = adaptive(0x994F1A, 0xFFBA7F)
    static let violet = adaptive(0x7544AD, 0xCFABFF)
    static let ice = adaptive(0xC2DBFF, 0x1E3048)
    static let lilac = adaptive(0xE0D1FF, 0x302544)
    static let blush = adaptive(0xFFD4E6, 0x382634)
    static let peach = adaptive(0xFFE0C4, 0x3A302C)

    static func kind(_ kind: StopKind) -> Color {
        switch kind {
        case .flight, .transit: aqua
        case .hotel: violet
        case .dining: amber
        case .sight, .custom: accent
        case .event: violet
        }
    }
}

extension View {
    func tabPageTitle(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.large)
    }

    func travelPanel(radius: CGFloat = 23) -> some View {
        background(Palette.panel, in: .rect(cornerRadius: radius))
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(Palette.edge)
                    .allowsHitTesting(false)
            }
    }
}

struct TravelBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("animatedBackground") private var animatedBackground = true
    @State private var visible = false

    var body: some View {
        ZStack {
            Palette.background
            TimelineView(.animation(minimumInterval: 1.0 / 24,
                                    paused: !animatedBackground || reduceMotion || !visible || scenePhase != .active)) { clock in
                let time = reduceMotion || !animatedBackground ? 0 : clock.date.timeIntervalSinceReferenceDate
                MeshGradient(width: 4, height: 4, points: grid(at: time), colors: [
                    Palette.background, Palette.ice, Palette.lilac, Palette.background,
                    Palette.blush, Palette.ice, Palette.background, Palette.lilac,
                    Palette.background, Palette.peach, Palette.lilac, Palette.ice,
                    Palette.ice, Palette.background, Palette.blush, Palette.background
                ], smoothsColors: true)
            }
            Rectangle().fill(.ultraThinMaterial).opacity(0.32)
            LinearGradient(colors: [Palette.background.opacity(0.10), Palette.background.opacity(0.50)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    private func grid(at time: TimeInterval) -> [SIMD2<Float>] {
        let x = Float(sin(time / 12))
        let y = Float(cos(time / 16))
        let z = Float(sin(time / 21 + 1.3))
        return [
            .init(0, 0), .init(0.30 + 0.08 * x, 0), .init(0.68 + 0.08 * y, 0), .init(1, 0),
            .init(0, 0.32 + 0.07 * y), .init(0.30 + 0.10 * z, 0.31 + 0.10 * x),
            .init(0.68 - 0.10 * z, 0.32 + 0.09 * y), .init(1, 0.34 + 0.08 * x),
            .init(0, 0.69 + 0.07 * z), .init(0.31 + 0.09 * y, 0.68 - 0.09 * z),
            .init(0.67 + 0.08 * x, 0.68 + 0.09 * z), .init(1, 0.67 + 0.09 * y),
            .init(0, 1), .init(0.33 + 0.08 * z, 1), .init(0.68 + 0.07 * x, 1), .init(1, 1)
        ]
    }
}

struct BrandMark: View {
    var body: some View {
        Image("VouserBrand")
            .renderingMode(.original)
            .resizable()
            .scaledToFit()
            .frame(width: 38, height: 38)
            .clipShape(.rect(cornerRadius: 11))
            .accessibilityHidden(true)
    }
}

struct GlassIconButton: View {
    let icon: String
    let title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.ink)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(title)
    }
}

struct KindIcon: View {
    let kind: StopKind
    var size: CGFloat = 38
    var icon: String? = nil

    var body: some View {
        Image(systemName: icon ?? kind.icon)
            .font(.system(size: size * 0.42, weight: .semibold))
            .frame(width: size, height: size)
            .foregroundStyle(Palette.kind(kind))
            .background(Palette.kind(kind).opacity(0.13), in: .rect(cornerRadius: size * 0.29))
            .accessibilityHidden(true)
    }
}

struct EmptyTravelState: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(Palette.accent)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            Text(title).font(.headline).foregroundStyle(Palette.ink)
            Text(message)
                .font(.subheadline).foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .travelPanel()
    }
}

struct AmbientTravelState: View {
    let icon: String
    let messages: [String]
    let detail: String
    let addTrip: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    @State private var floating = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: icon)
                .font(.system(size: 42, weight: .medium))
                .foregroundStyle(Palette.accent)
                .symbolRenderingMode(.hierarchical)
                .offset(y: floating ? -4 : 4)
                .accessibilityHidden(true)

            ZStack {
                ForEach(messages.indices, id: \.self) { item in
                    Text(messages[item])
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(index == item ? 1 : 0)
                        .blur(radius: index == item ? 0 : 4)
                        .scaleEffect(index == item ? 1 : 0.975)
                        .offset(y: index == item ? 0 : 8)
                        .accessibilityHidden(index != item)
                }
            }
            .frame(maxWidth: 390)
            .frame(minHeight: 82)
            .accessibilityAddTraits(.isHeader)
            .animation(reduceMotion ? nil : .smooth(duration: 0.52), value: index)

            Text(detail)
                .font(.subheadline)
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button("新建旅行", systemImage: "plus", action: addTrip)
                .buttonStyle(.glassProminent)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .task(id: reduceMotion) {
            if reduceMotion {
                floating = false
                return
            }
            withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) {
                floating = true
            }
            guard messages.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3.6))
                guard !Task.isCancelled else { return }
                withAnimation(.smooth(duration: 0.62)) {
                    index = (index + 1) % messages.count
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

struct TripCover: View {
    let trip: Trip
    var progress: Double?
    var showDates = true
    var height: CGFloat = 226
    var showsTripInfo = false
    var isCurrent = false
    var routeTitle: String?
    var openRoute: (() -> Void)?

    private static let photos: NSCache<NSData, UIImage> = {
        let cache = NSCache<NSData, UIImage>()
        cache.totalCostLimit = 40 * 1024 * 1024
        return cache
    }()

    private var hasPhoto: Bool { trip.cover != nil || trip.coverImage != nil }

    private func coverPhoto(_ data: Data) -> UIImage? {
        let key = data as NSData
        if let image = Self.photos.object(forKey: key) { return image }
        guard let image = UIImage(data: data) else { return nil }
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        Self.photos.setObject(image, forKey: key, cost: cost)
        return image
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottomLeading) {
                cover.frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped().accessibilityHidden(true)
                if hasPhoto {
                    LinearGradient(colors: [Color.black.opacity(0.26), .clear,
                                            .clear, Color(red: 0.09, green: 0.10, blue: 0.22).opacity(0.84)],
                                   startPoint: .top, endPoint: .bottom)
                }
                VStack(alignment: .leading, spacing: 6) {
                    if !trip.destination.isEmpty {
                        Label(trip.destination, systemImage: "location.fill")
                            .font(.subheadline.weight(.medium)).foregroundStyle(hasPhoto ? .white : Palette.accent)
                    }
                    Text(trip.title.trimmed.isEmpty ? "你的旅行" : trip.title)
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .foregroundStyle(hasPhoto ? .white : Palette.ink)
                        .lineLimit(2).minimumScaleFactor(0.72)
                        .accessibilityAddTraits(.isHeader)
                    if showDates {
                        Text(trip.dateRange).font(.footnote.weight(.medium))
                            .foregroundStyle(hasPhoto ? .white.opacity(0.87) : Palette.muted)
                    }
                    if let openRoute, let routeTitle {
                        HStack {
                            if let plan = trip.overview, !plan.origin.label.isEmpty, !plan.destination.label.isEmpty {
                                Text("\(plan.origin.label) → \(plan.destination.label)")
                                    .font(.caption).lineLimit(1)
                                    .foregroundStyle(hasPhoto ? .white : Palette.ink)
                            }
                            Spacer()
                            Button(routeTitle, systemImage: "map", action: openRoute)
                                .font(.caption.weight(.semibold)).buttonStyle(.glass)
                        }
                    }
                    if showsTripInfo { tripInfo }
                }
                .padding(20)
            }
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 8) {
                    if let progress {
                        HStack(spacing: 9) {
                            Text("旅行进度").font(.caption.weight(.semibold))
                            GeometryReader { track in
                                Capsule()
                                    .fill(Palette.accent.opacity(0.16))
                                    .overlay(alignment: .leading) {
                                        Capsule()
                                            .fill(.linearGradient(colors: [Palette.accent, Palette.aqua],
                                                                  startPoint: .leading, endPoint: .trailing))
                                            .frame(width: track.size.width * CGFloat(progress))
                                    }
                            }
                            .frame(height: 8)
                            Text("\(Int(progress * 100))%")
                                .font(.caption.monospacedDigit().weight(.semibold))
                        }
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .glassEffect(.regular, in: .capsule)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("旅行进度")
                        .accessibilityValue("\(Int(progress * 100))%")
                    }
                    if trip.isExample {
                        Label("示例旅行", systemImage: "sparkle")
                            .font(.caption.weight(.semibold)).foregroundStyle(Palette.ink)
                            .padding(.horizontal, 11).padding(.vertical, 7)
                            .glassEffect(.regular, in: .capsule)
                    }
                }
                .padding(14)
            }
        }
        .frame(height: height)
        .clipShape(.rect(cornerRadius: 28))
        .overlay {
            RoundedRectangle(cornerRadius: 28)
                .strokeBorder(Palette.edge)
                .allowsHitTesting(false)
        }
    }

    private var tripInfo: some View {
        HStack(spacing: 10) {
            Label("\(trip.stops.count) 项行程", systemImage: "calendar")
            if isCurrent {
                Label {
                    Text("当前显示")
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(hasPhoto ? Palette.successOnDark : Palette.success)
                }
            } else if let returned = trip.returnedAt {
                Label("\(returned.travelText("M月d日", in: trip.zone)) 归档", systemImage: "archivebox")
            } else if trip.pinnedAt != nil {
                Label("已置顶", systemImage: "pin.fill")
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(hasPhoto ? .white : Palette.accent)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(hasPhoto ? Color.black.opacity(0.30) : Palette.surface.opacity(0.68), in: Capsule())
        .padding(.top, 3)
    }

    private var coverColors: [Color] {
        switch trip.coverTheme ?? .coast {
        case .coast: [Palette.surface, Palette.ice, Palette.lilac]
        case .sunset: [Palette.surface, Palette.peach, Palette.blush]
        case .forest: [Palette.surface, Palette.success.opacity(0.18), Palette.ice]
        }
    }

    @ViewBuilder private var cover: some View {
        if let data = trip.coverImage, let photo = coverPhoto(data) {
            Image(uiImage: photo).resizable().scaledToFill()
        } else if let name = trip.cover {
            Image(name).resizable().scaledToFill()
        } else {
            ZStack(alignment: .trailing) {
                LinearGradient(colors: coverColors,
                               startPoint: .bottomLeading, endPoint: .topTrailing)
                Image(systemName: "globe.asia.australia")
                    .font(.system(size: 170, weight: .ultraLight))
                    .foregroundStyle(Palette.accent.opacity(0.20))
                    .rotationEffect(.degrees(-19))
                    .padding(.trailing, -10)
            }
        }
    }
}


struct WizardArtwork: View {
    let step: Int
    let reduceMotion: Bool

    private static let tones: [Color] = [
        Palette.accent, Palette.aqua, Palette.violet,
        Color(red: 0.68, green: 0.27, blue: 0.38), Palette.aqua, Palette.accent
    ]

    private var tint: Color { Self.tones[min(max(step, 0), Self.tones.count - 1)] }

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0.03, to: 0.71)
                .stroke(AngularGradient(colors: [.clear, tint.opacity(0.18), tint.opacity(0.55)],
                                        center: .center), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
                .rotationEffect(.degrees(reduceMotion ? -90 : Double(step) * 84 - 90))
                .padding(4)
            WizardGlyph(phase: Double(step))
                .stroke(LinearGradient(colors: [tint, Palette.violet], startPoint: .topLeading, endPoint: .bottomTrailing),
                        style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                .frame(width: 37, height: 37)
        }
        .frame(width: 66, height: 66)
        .transaction { if reduceMotion { $0.animation = nil } }
        .accessibilityHidden(true)
    }
}

private struct WizardGlyph: Shape {
    var phase: Double

    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }

    private static let outlines: [[[(Double, Double)]]] = [
        [
            [(9,9),(23,9),(26,11),(27,14),(27,25),(25,28),(7,28),(5,26),(5,12),(7,10),(9,9)],
            [(11,9),(11,5),(13,3),(19,3),(21,5),(21,9)],
            [(11,12),(11,25)], [(21,12),(21,25)]
        ],
        [
            [(4,8),(12,5),(20,8),(28,5),(28,23),(20,27),(12,24),(4,27),(4,8)],
            [(12,5),(12,24)],
            [(20,8),(20,27)],
            [(7,20),(10,15),(14,19),(20,13),(24,14),(25,10)]
        ],
        [
            [(16,3),(18,4),(19,12),(28,18),(28,21),(19,18),(19,23),(22,26),(22,28),
             (16,26),(10,28),(10,26),(13,23),(13,18),(4,21),(4,18),(13,12),(14,4),(16,3)],
            [(16,6),(16,9)], [(9,15),(12,13)], [(20,13),(23,15)]
        ],
        [
            [(8,7),(24,7),(27,9),(27,25),(25,27),(7,27),(5,25),(5,9),(8,7)],
            [(5,13),(27,13)],
            [(11,4),(11,9)], [(21,4),(21,9)]
        ],
        [
            [(8,4),(24,4),(26,6),(26,26),(24,28),(8,28),(6,26),(6,6),(8,4)],
            [(10,12),(12,14),(15,10),(18,10),(22,10)],
            [(10,20),(12,22),(15,18),(18,18),(22,18)],
            [(17,23),(22,23)]
        ],
        [
            (0...24).map { index in
                let angle = Double(index) / 24 * 2 * Double.pi - Double.pi / 2
                return (16 + 12 * cos(angle), 16 + 12 * sin(angle))
            },
            [(10,16),(14,20),(22,12)],
            [(7,9),(7,9)], [(25,23),(25,23)]
        ]
    ]

    private static let samples: [[[CGPoint]]] = outlines.map { icon in
        icon.map { stroke in
            resample(stroke.map { CGPoint(x: $0.0, y: $0.1) })
        }
    }

    func path(in rect: CGRect) -> Path {
        let bounded = min(max(phase, 0), Double(Self.samples.count - 1))
        let first = Int(bounded)
        let next = min(first + 1, Self.samples.count - 1)
        let mix = CGFloat(bounded - Double(first))
        let scale = min(rect.width, rect.height) / 32
        var path = Path()
        for (start, end) in zip(Self.samples[first], Self.samples[next]) {
            for (index, pair) in zip(start, end).enumerated() {
                let (a, b) = pair
                let point = CGPoint(x: rect.midX + (a.x + (b.x - a.x) * mix - 16) * scale,
                                    y: rect.midY + (a.y + (b.y - a.y) * mix - 16) * scale)
                if index == 0 { path.move(to: point) }
                else { path.addLine(to: point) }
            }
        }
        return path
    }

    private static func resample(_ points: [CGPoint]) -> [CGPoint] {
        let distances = zip(points, points.dropFirst()).map { a, b in hypot(a.x - b.x, a.y - b.y) }
        let length = distances.reduce(0, +)
        guard length > 0, let first = points.first else {
            return Array(repeating: points.first ?? .zero, count: 36)
        }
        var index = 0
        var prefix: CGFloat = 0
        return (0..<36).map { sample in
            let target = length * CGFloat(sample) / 35
            while index + 1 < distances.count && target > prefix + distances[index] {
                prefix += distances[index]
                index += 1
            }
            let from = points[index]
            let to = points[index + 1]
            let mix = distances[index] == 0 ? 0 : (target - prefix) / distances[index]
            if sample == 0 { return first }
            return CGPoint(x: from.x + (to.x - from.x) * mix, y: from.y + (to.y - from.y) * mix)
        }
    }
}

private struct StepDeparture: ViewModifier {
    var offset: CGFloat
    var scale: CGFloat
    var blur: CGFloat

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale, anchor: .top)
            .offset(x: offset)
            .blur(radius: blur)
    }
}

extension AnyTransition {
    static func travelStep(direction: CGFloat, reduceMotion: Bool, distance: CGFloat = 74) -> Self {
        if reduceMotion { return .opacity }
        let still = StepDeparture(offset: 0, scale: 1, blur: 0)
        let entrance = AnyTransition.modifier(active: StepDeparture(offset: direction * distance, scale: 0.966, blur: 7),
                                              identity: still)
        let exit = AnyTransition.modifier(active: StepDeparture(offset: -direction * distance * 0.54, scale: 0.987, blur: 4),
                                          identity: still)
        return .asymmetric(insertion: entrance.combined(with: .opacity),
                           removal: exit.combined(with: .opacity))
    }
}


// UIKit rejects vertical movement before this gesture begins, leaving the enclosing scroll view in control.
struct HorizontalCardPan: UIGestureRecognizerRepresentable {
    var enabled = true
    var action: (UIPanGestureRecognizer) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Delegate { Delegate() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        pan.isEnabled = enabled
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        if recognizer.isEnabled != enabled { recognizer.isEnabled = enabled }
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        action(recognizer)
    }

    final class Delegate: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y) * 1.2
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            guard let scroll = other.view as? UIScrollView else { return false }
            return other === scroll.panGestureRecognizer
        }
    }
}
