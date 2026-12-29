import Observation
import SwiftUI
import UIKit

enum AppTheme: String, CaseIterable, Identifiable {
    case indigo, ocean, emerald, sunset, rose, slate

    var id: Self { self }

    var title: String {
        switch self {
        case .indigo: L("星靛", "Indigo")
        case .ocean: L("海蓝", "Ocean")
        case .emerald: L("森绿", "Emerald")
        case .sunset: L("暖橘", "Sunset")
        case .rose: L("绯樱", "Rose")
        case .slate: L("石墨", "Slate")
        }
    }

    var accentRGB: (light: UInt32, dark: UInt32) {
        switch self {
        case .indigo: (0x4045BA, 0xA8AEFF)
        case .ocean: (0x0E63B8, 0x7EC5FF)
        case .emerald: (0x16795A, 0x76E0B8)
        case .sunset: (0xC4511E, 0xFFAE7A)
        case .rose: (0xBF3367, 0xFF9BC3)
        case .slate: (0x3A4459, 0xC6CEE0)
        }
    }

    var buttonFillRGB: (light: UInt32, dark: UInt32) {
        switch self {
        case .indigo: (0x4045BA, 0x5258D4)
        case .ocean: (0x0E63B8, 0x1B76D1)
        case .emerald: (0x16795A, 0x198260)
        case .sunset: (0xC4511E, 0xC95622)
        case .rose: (0xBF3367, 0xC93B71)
        case .slate: (0x3A4459, 0x4D5870)
        }
    }

    var backgroundRGB: (light: UInt32, dark: UInt32) {
        switch self {
        case .indigo: (0xFAFAFF, 0x0C0E17)
        case .ocean: (0xF7FBFF, 0x0A1018)
        case .emerald: (0xF6FCF9, 0x0A1310)
        case .sunset: (0xFFFBF7, 0x150F0C)
        case .rose: (0xFFF8FB, 0x150D12)
        case .slate: (0xF8F9FC, 0x0E1015)
        }
    }

    var surfaceRGB: (light: UInt32, dark: UInt32) {
        switch self {
        case .indigo: (0xFFFFFF, 0x1D2030)
        case .ocean: (0xFFFFFF, 0x182230)
        case .emerald: (0xFFFFFF, 0x172520)
        case .sunset: (0xFFFFFF, 0x261E1A)
        case .rose: (0xFFFFFF, 0x261B22)
        case .slate: (0xFFFFFF, 0x1E212B)
        }
    }

    var edgeRGB: (light: UInt32, dark: UInt32) {
        switch self {
        case .indigo: (0x485299, 0xC2C8FF)
        case .ocean: (0x2A6BA8, 0x9AD2FF)
        case .emerald: (0x277D60, 0x93E5C4)
        case .sunset: (0xB0623A, 0xFFC59E)
        case .rose: (0xAA476E, 0xFFB8D4)
        case .slate: (0x545E73, 0xCBD2E2)
        }
    }

    var iceRGB: (light: UInt32, dark: UInt32) {
        switch self {
        case .indigo: (0xC6DFFF, 0x1C2B45)
        case .ocean: (0xBCE4FF, 0x162E47)
        case .emerald: (0xC1F0DC, 0x163329)
        case .sunset: (0xFFE2C7, 0x35241B)
        case .rose: (0xFFD8E9, 0x361E2B)
        case .slate: (0xD8DFED, 0x232836)
        }
    }

    var lilacRGB: (light: UInt32, dark: UInt32) {
        switch self {
        case .indigo: (0xE0D1FF, 0x2A2342)
        case .ocean: (0xCFE8FF, 0x1B2B45)
        case .emerald: (0xCCF2E3, 0x19312A)
        case .sunset: (0xFFE3CE, 0x38251C)
        case .rose: (0xFFD6E6, 0x3A202F)
        case .slate: (0xDDE2EE, 0x252A38)
        }
    }

    var blushRGB: (light: UInt32, dark: UInt32) {
        switch self {
        case .indigo: (0xFFD4E6, 0x332234)
        case .ocean: (0xD6EEFF, 0x1A293D)
        case .emerald: (0xD8F5E5, 0x1B3028)
        case .sunset: (0xFFD7C9, 0x38211E)
        case .rose: (0xFFCDE0, 0x3B1D2C)
        case .slate: (0xE4E7F0, 0x262A35)
        }
    }

    var peachRGB: (light: UInt32, dark: UInt32) {
        switch self {
        case .indigo: (0xFFE0C4, 0x362C26)
        case .ocean: (0xD9F0F7, 0x1B2E36)
        case .emerald: (0xE2F4D5, 0x223224)
        case .sunset: (0xFFE7C2, 0x3A2A1E)
        case .rose: (0xFFE0DA, 0x382328)
        case .slate: (0xE6E9F0, 0x2A2D36)
        }
    }

    var swatchColor: Color {
        Palette.adaptive(accentRGB.light, accentRGB.dark)
    }
}

@Observable
final class ThemeManager {
    static let shared = ThemeManager()
    static let storageKey = "appTheme"

    var current: AppTheme

    private init() {
        let saved = UserDefaults.standard.string(forKey: Self.storageKey) ?? ""
        current = AppTheme(rawValue: saved) ?? .indigo
    }

    func select(_ theme: AppTheme) {
        guard current != theme else { return }
        current = theme
        UserDefaults.standard.set(theme.rawValue, forKey: Self.storageKey)
    }
}

@Observable
final class LanguageManager {
    static let shared = LanguageManager()
    static let storageKey = "travelFormatLanguage"

    var current: TravelFormatLanguage

    private init() {
        current = TravelFormatLanguage.current
    }

    func select(_ language: TravelFormatLanguage) {
        if UserDefaults.standard.string(forKey: Self.storageKey) != language.rawValue {
            UserDefaults.standard.set(language.rawValue, forKey: Self.storageKey)
        }
        if current != language {
            current = language
        }
    }
}

enum Palette {
    static func adaptive(_ light: UInt32, _ dark: UInt32,
                         lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let rgb = isDark ? dark : light
            let alpha = isDark ? darkAlpha : lightAlpha
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: alpha)
        })
    }

    private static var active: AppTheme { ThemeManager.shared.current }

    static var background: Color {
        let pair = active.backgroundRGB
        return adaptive(pair.light, pair.dark)
    }
    static var surface: Color {
        let pair = active.surfaceRGB
        return adaptive(pair.light, pair.dark)
    }
    static var panel: Color {
        let pair = active.surfaceRGB
        return adaptive(pair.light, pair.dark, lightAlpha: 0.90, darkAlpha: 0.94)
    }
    static var edge: Color {
        let pair = active.edgeRGB
        return adaptive(pair.light, pair.dark, lightAlpha: 0.20, darkAlpha: 0.28)
    }
    static let cream = adaptive(0xF7F5F2, 0x141419)
    static let apricot = adaptive(0xF8DCBD, 0x604635)
    static let ink = adaptive(0x242328, 0xF7F8FF)
    static let muted = adaptive(0x655F5D, 0xC6CCE0)
    static var accent: Color {
        let pair = active.accentRGB
        return adaptive(pair.light, pair.dark)
    }
    static var buttonFill: Color {
        let pair = active.buttonFillRGB
        return adaptive(pair.light, pair.dark)
    }
    static let success = adaptive(0x1F784A, 0x7EE3A8)
    static let danger = adaptive(0xC73338, 0xFF8F96)
    static let successOnDark = Color(red: 0.48, green: 0.91, blue: 0.65)
    static let aqua = adaptive(0x1F66AD, 0x8AC7FF)
    static let amber = adaptive(0x994F1A, 0xFFBC80)
    static let violet = adaptive(0x7544AD, 0xD2B0FF)
    static var ice: Color {
        let pair = active.iceRGB
        return adaptive(pair.light, pair.dark)
    }
    static var lilac: Color {
        let pair = active.lilacRGB
        return adaptive(pair.light, pair.dark)
    }
    static var blush: Color {
        let pair = active.blushRGB
        return adaptive(pair.light, pair.dark)
    }
    static var peach: Color {
        let pair = active.peachRGB
        return adaptive(pair.light, pair.dark)
    }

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
    func tabPageTitle(_ title: String, openAI: @escaping () -> Void) -> some View {
        navigationTitle(LocalizedStringKey(title))
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    BrandMark()
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .principal) {
                    Button(action: openAI) {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                                .foregroundStyle(LinearGradient(colors: [Palette.aqua, Palette.violet],
                                                               startPoint: .topLeading, endPoint: .bottomTrailing))
                            Text(verbatim: "Vouser AI").foregroundStyle(Palette.ink)
                        }
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, 4)
                    }
                    .buttonStyle(.glass)
                }
            }
    }

    func tabSlideTransition(activeTab: VouserTab, ownTab: VouserTab, reduceMotion: Bool) -> some View {
        modifier(TabSlideModifier(activeTab: activeTab, ownTab: ownTab, reduceMotion: reduceMotion))
    }

    func travelPanel(radius: CGFloat = 26, tint: Color? = nil, highlighted: Bool = false) -> some View {
        background { CreamSurface(radius: radius, tint: tint, highlighted: highlighted) }
    }

    func ticketPanel() -> some View {
        backgroundPreferenceValue(TicketSeam.self) { anchor in
            GeometryReader { proxy in
                CreamSurface(radius: 27, tint: Palette.apricot, seam: anchor.map { proxy[$0].y })
            }.allowsHitTesting(false)
        }
    }
}

struct TicketSeam: PreferenceKey {
    static let defaultValue: Anchor<CGPoint>? = nil
    static func reduce(value: inout Anchor<CGPoint>?, nextValue: () -> Anchor<CGPoint>?) {
        value = nextValue() ?? value
    }
}

struct TicketRule: View {
    var body: some View {
        Color.clear.frame(height: 1)
            .overlay {
                GeometryReader { proxy in
                    Path { line in
                        line.move(to: .zero)
                        line.addLine(to: CGPoint(x: proxy.size.width, y: 0))
                    }
                    .stroke(Palette.amber.opacity(0.23), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [2, 4]))
                }
            }
            .anchorPreference(key: TicketSeam.self, value: .center) { $0 }
            .accessibilityHidden(true)
    }
}

private struct CreamOutline: Shape {
    let radius: CGFloat
    let seam: CGFloat?

    func path(in rect: CGRect) -> Path {
        var path = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
        if let y = seam, y > radius + 9, y < rect.height - radius - 9 {
            for x in [rect.minX, rect.maxX] {
                path = path.subtracting(Path(ellipseIn: CGRect(x: x - 9, y: y - 9, width: 18, height: 18)))
            }
        }
        return path
    }
}

private struct CreamSurface: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid
    let radius: CGFloat
    var tint: Color?
    var highlighted = false
    var seam: CGFloat?

    var body: some View {
        let dark = scheme == .dark
        let shape = CreamOutline(radius: radius, seam: seam)
        let wash = tint ?? Palette.apricot
        let base = dark ? Palette.surface : Color.white
        let lift: CGFloat = radius < 20 ? 0.55 : 1
        let depth = seam != nil ? 0.9 : (highlighted ? 0.32 : (tint == nil ? 0.12 : 0.21))
        shape.fill(base.opacity(solid ? 1 : 0.96))
            .shadow(color: .black.opacity(dark ? 0.17 : 0.05), radius: 25 * lift, y: 10 * lift)
            .shadow(color: .black.opacity(dark ? 0.12 : 0.03), radius: 6 * lift, y: 2 * lift)
            .overlay {
                shape.fill(LinearGradient(colors: [wash.opacity(depth), wash.opacity(depth * 0.18), .clear],
                                          startPoint: .top, endPoint: .bottom))
            }
            .overlay {
                shape.stroke(LinearGradient(colors: [.white.opacity(dark ? 0.15 : 0.94), .white.opacity(dark ? 0.035 : 0.36)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                if highlighted || contrast == .increased {
                    shape.stroke(highlighted ? Palette.accent.opacity(0.52) : Palette.muted, lineWidth: 1)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct JourneyTicketDetails: View {
    let stop: Stop
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 9)) : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        layout {
            detail(stop.timeLabel, label: L("出发", "Depart"))
            if let arrival = stop.arrivalLabel {
                detail(arrival, label: L("到达", "Arrive"))
            }
            if let journey = stop.journey {
                let service = journey.service.trimmed
                let boarding = journey.boarding.trimmed
                if !service.isEmpty || !boarding.isEmpty {
                    detail(service.isEmpty ? boarding : service,
                           label: boarding.isEmpty || service.isEmpty ? stop.displayKind : boarding)
                }
            }
        }
    }

    private func detail(_ title: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
                .foregroundStyle(Palette.ink).lineLimit(2).minimumScaleFactor(0.8)
            Text(label).font(.caption).foregroundStyle(Palette.muted).lineLimit(2)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TravelBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("animatedBackground") private var animatedBackground = true
    @State private var visible = false

    var body: some View {
        let _ = ThemeManager.shared.current
        let isDark = colorScheme == .dark
        ZStack {
            Palette.cream
            TimelineView(.animation(minimumInterval: 1.0 / 24,
                                    paused: !animatedBackground || reduceMotion || !visible || scenePhase != .active)) { clock in
                let time = reduceMotion || !animatedBackground ? 0 : clock.date.timeIntervalSinceReferenceDate
                MeshGradient(width: 4, height: 4, points: grid(at: time), colors: [
                    Palette.background, Palette.ice, Palette.lilac, Palette.background,
                    Palette.blush, Palette.ice, Palette.background, Palette.lilac,
                    Palette.background, Palette.peach, Palette.lilac, Palette.ice,
                    Palette.ice, Palette.background, Palette.blush, Palette.background
                ], smoothsColors: true)
                .opacity(isDark ? 0.46 : 0.24)
            }
            Rectangle().fill(.ultraThinMaterial).opacity(isDark ? 0.18 : 0.30)
            LinearGradient(colors: [
                Palette.cream.opacity(isDark ? 0.24 : 0.20),
                Palette.cream.opacity(isDark ? 0.68 : 0.65)
            ], startPoint: .top, endPoint: .bottom)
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
    var showName: Bool = false
    @AppStorage("selectedAppIcon") private var selectedAppIcon = ""

    private var iconAssetName: String {
        let active = selectedAppIcon.isEmpty
            ? (UIApplication.shared.alternateIconName ?? "")
            : selectedAppIcon
        switch active {
        case "VouserNight": return "IconPreviewNight"
        case "VouserGraphite": return "IconPreviewGraphite"
        default: return "IconPreviewDefault"
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(iconAssetName)
                .renderingMode(.original)
                .resizable()
                .scaledToFit()
                .frame(width: showName ? 30 : 38, height: showName ? 30 : 38)
                .clipShape(.rect(cornerRadius: showName ? 8.5 : 11, style: .continuous))
            if showName {
                Text(verbatim: "Vouser")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(Palette.ink)
                    .fixedSize()
            }
        }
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
        .accessibilityLabel(LocalizedStringKey(title))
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
            .background {
                Circle().fill(LinearGradient(colors: [Palette.surface, Palette.kind(kind).opacity(0.13)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.34)))
                    .shadow(color: Palette.kind(kind).opacity(0.08), radius: 4, y: 2)
            }
            .accessibilityHidden(true)
    }
}

struct EmptyTravelState: View {
    let icon: String
    let message: String
    var actionTitle: String? = nil
    var actionIcon: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Palette.accent)
                .frame(width: 50, height: 50)
                .background(Palette.accent.opacity(0.11), in: .circle)
                .accessibilityHidden(true)
            Text(LocalizedStringKey(message))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(action: action) {
                    if let actionIcon {
                        Label(LocalizedStringKey(actionTitle), systemImage: actionIcon)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                    } else {
                        Text(LocalizedStringKey(actionTitle))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                    }
                }
                .buttonStyle(.glassProminent)
                .tint(Palette.buttonFill)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity)
        .travelPanel(radius: 22)
    }
}

struct AmbientTravelState: View {
    let icon: String
    let messages: [String]
    let addTrip: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    @State private var floating = false

    var body: some View {
        let _ = ThemeManager.shared.current
        let _ = LanguageManager.shared.current
        VStack(spacing: 22) {
            Image(systemName: icon)
                .font(.system(size: 44, weight: .medium))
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
            .frame(maxWidth: 360)
            .frame(minHeight: 40)
            .accessibilityAddTraits(.isHeader)
            .animation(reduceMotion ? nil : .smooth(duration: 0.52), value: index)

            Button(action: addTrip) {
                HStack(spacing: 7) {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.bold))
                    Text("新建旅行")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .tint(Palette.buttonFill)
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
    @ScaledMetric(relativeTo: .body) private var standardHeight: CGFloat = 226
    let trip: Trip
    var progress: Double?
    var showDates = true
    var height: CGFloat = 226
    var showsTripInfo = false
    var isCurrent = false
    var routeTitle: String?
    var routeIcon: String = "map"
    var openRoute: (() -> Void)?
    var secondaryRouteTitle: String?
    var secondaryRouteIcon: String = "book.closed.fill"
    var openSecondaryRoute: (() -> Void)?
    var onManageCollaboration: (() -> Void)?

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
        let _ = LanguageManager.shared.current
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
                    Text(trip.title.trimmed.isEmpty ? L("你的旅行", "Your Trip") : trip.title)
                        .font(.system(.title, design: .rounded, weight: .semibold))
                        .foregroundStyle(hasPhoto ? .white : Palette.ink)
                        .lineLimit(2).minimumScaleFactor(0.72)
                        .accessibilityAddTraits(.isHeader)
                    if showDates {
                        Text(trip.dateRange).font(.footnote.weight(.medium))
                            .foregroundStyle(hasPhoto ? .white.opacity(0.87) : Palette.muted)
                    }
                    if let openRoute, let routeTitle {
                        HStack(alignment: .bottom) {
                            if let plan = trip.overview, !plan.origin.label.isEmpty, !plan.destination.label.isEmpty {
                                Text("\(plan.origin.label) → \(plan.destination.label)")
                                    .font(.caption).lineLimit(1)
                                    .foregroundStyle(hasPhoto ? .white : Palette.ink)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 6) {
                                if let openSecondaryRoute, let secondaryRouteTitle {
                                    Button(secondaryRouteTitle, systemImage: secondaryRouteIcon, action: openSecondaryRoute)
                                        .font(.caption.weight(.semibold)).buttonStyle(.glass)
                                }
                                Button(routeTitle, systemImage: routeIcon, action: openRoute)
                                    .font(.caption.weight(.semibold)).buttonStyle(.glass)
                            }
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
                    if let collab = trip.collaboration, collab.isActive {
                        HStack {
                            Spacer()
                            Button {
                                onManageCollaboration?()
                            } label: {
                                HStack(spacing: 6) {
                                    if collab.role == .owner {
                                        Text(L("共享协作中", "Shared"))
                                            .font(.caption2.weight(.semibold))
                                        if !collab.activeCollaborators.isEmpty {
                                            HStack(spacing: -6) {
                                                ForEach(collab.activeCollaborators.prefix(3)) { person in
                                                    Text(String(person.username.prefix(1)).uppercased())
                                                        .font(.system(size: 9, weight: .bold))
                                                        .foregroundStyle(.white)
                                                        .frame(width: 18, height: 18)
                                                        .background(Palette.accent, in: .circle)
                                                        .overlay(Circle().stroke(.white, lineWidth: 1))
                                                }
                                            }
                                        }
                                        if !collab.pendingCollaborators.isEmpty {
                                            Text("+\(collab.pendingCollaborators.count)")
                                                .font(.caption2.bold())
                                                .foregroundStyle(Palette.amber)
                                        }
                                    } else {
                                        Image(systemName: collab.role == .edit ? "person.2.fill" : "eye.fill")
                                            .font(.caption2)
                                        Text(L("由 \(collab.ownerUsername) 创建 · \(collab.role.label)",
                                               "By \(collab.ownerUsername) · \(collab.role.label)"))
                                            .font(.caption2.weight(.semibold))
                                            .lineLimit(1)
                                    }
                                }
                                .foregroundStyle(Palette.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .glassEffect(.regular.interactive(), in: .capsule)
                            }
                            .buttonStyle(.plain)
                        }
                    } else if !trip.isExample, let onManageCollaboration {
                        HStack {
                            Spacer()
                            Button(action: onManageCollaboration) {
                                Label(L("分享协作", "Share"), systemImage: "person.badge.plus")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Palette.ink)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .glassEffect(.regular.interactive(), in: .capsule)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
            }
        }
        .frame(height: height == 226 || height == 172 ? max(height, standardHeight * (height / 226)) : height)
        .clipShape(.rect(cornerRadius: 32, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .strokeBorder(.white.opacity(hasPhoto ? 0.28 : 0.54), lineWidth: 1.2)
                .allowsHitTesting(false)
        }
        .travelPanel(radius: 32)
    }

    @ViewBuilder
    private var tripInfo: some View {
        let lang = LanguageManager.shared.current
        HStack(spacing: 10) {
            Label(L("\(trip.stops.count) 项行程", "\(trip.stops.count) stops", language: lang), systemImage: "calendar")
            if isCurrent {
                Label {
                    Text("当前显示")
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(hasPhoto ? Palette.successOnDark : Palette.success)
                }
            } else if let returned = trip.returnedAt {
                let dateText = returned.travelText("M月d日", in: trip.zone, language: lang)
                Label(L("\(dateText) 归档", "Archived \(dateText)", language: lang), systemImage: "archivebox")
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

    private var coverSymbol: String {
        switch trip.coverTheme ?? .coast {
        case .coast: "🏖️"
        case .sunset: "🌅"
        case .forest: "🏕️"
        }
    }

    private var coverColors: [Color] {
        switch trip.coverTheme ?? .coast {
        case .coast: [Palette.surface, Palette.ice, Palette.apricot]
        case .sunset: [Palette.surface, Palette.blush, Palette.apricot]
        case .forest: [Palette.surface, Palette.success.opacity(0.12), Palette.apricot]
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
                ZStack {
                    Circle().fill(.white.opacity(0.16))
                    Circle().strokeBorder(.white.opacity(0.52), lineWidth: 1.5)
                    Text(coverSymbol).font(.system(size: 64))
                        .shadow(color: .black.opacity(0.09), radius: 8, y: 6)
                }
                .frame(width: 94, height: 94)
                .rotationEffect(.degrees(-9))
                .padding(.trailing, showsTripInfo ? 57 : 18)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, progress == nil ? 9 : 42)
                .opacity(0.76)
                LinearGradient(colors: [.clear, Palette.surface.opacity(0.82)], startPoint: .center, endPoint: .bottom)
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

private struct TabSlideModifier: ViewModifier {
    let activeTab: VouserTab
    let ownTab: VouserTab
    let reduceMotion: Bool

    @State private var offsetX: CGFloat = 0
    @State private var opacity: Double = 1

    func body(content: Content) -> some View {
        content
            .offset(x: offsetX)
            .opacity(opacity)
            .onChange(of: activeTab) { oldTab, newTab in
                guard newTab == ownTab, oldTab != newTab else { return }
                var tx = Transaction(animation: nil)
                tx.disablesAnimations = true
                if reduceMotion {
                    withTransaction(tx) {
                        offsetX = 0
                        opacity = 0.08
                    }
                    withAnimation(.easeOut(duration: 0.20)) {
                        opacity = 1
                    }
                } else {
                    let cases = VouserTab.allCases
                    let oldIdx = cases.firstIndex(of: oldTab) ?? 0
                    let newIdx = cases.firstIndex(of: newTab) ?? 0
                    let dir: CGFloat = newIdx >= oldIdx ? 1 : -1
                    withTransaction(tx) {
                        offsetX = dir * 42
                        opacity = 0.08
                    }
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) {
                        offsetX = 0
                        opacity = 1
                    }
                }
            }
    }
}
