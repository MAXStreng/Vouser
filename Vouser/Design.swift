import SwiftUI
import UIKit

enum Palette {
    static let background = Color(red: 0.035, green: 0.070, blue: 0.079)
    static let panel = Color(red: 0.071, green: 0.125, blue: 0.134)
    static let edge = Color(red: 0.58, green: 0.87, blue: 0.86).opacity(0.17)
    static let ink = Color(red: 0.93, green: 0.98, blue: 0.97)
    static let muted = Color(red: 0.64, green: 0.74, blue: 0.74)
    static let mint = Color(red: 0.63, green: 0.96, blue: 0.84)
    static let aqua = Color(red: 0.36, green: 0.77, blue: 0.80)
    static let amber = Color(red: 1.0, green: 0.76, blue: 0.51)
    static let violet = Color(red: 0.78, green: 0.74, blue: 0.97)

    static func kind(_ kind: StopKind) -> Color {
        switch kind {
        case .flight, .transit: aqua
        case .hotel: violet
        case .dining: amber
        case .sight, .custom: mint
        case .event: violet
        }
    }
}

extension View {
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
    var body: some View {
        ZStack {
            Palette.background
            RadialGradient(colors: [Palette.aqua.opacity(0.15), .clear],
                           center: .topTrailing, startRadius: 8, endRadius: 380)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

struct BrandMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(colors: [Palette.mint, Palette.aqua],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "location.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.background)
        }
        .frame(width: 38, height: 38)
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
                .foregroundStyle(Palette.mint)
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

struct TripCover: View {
    let trip: Trip
    var menu: (() -> Void)?
    var showDates = true

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottomLeading) {
                cover.frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped().accessibilityHidden(true)
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.55), location: 0),
                    .init(color: .clear, location: 0.33),
                    .init(color: .black.opacity(0.14), location: 0.52),
                    .init(color: .black.opacity(0.87), location: 1)
                ], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 6) {
                    if !trip.destination.isEmpty {
                        Label(trip.destination, systemImage: "location.fill")
                            .font(.subheadline.weight(.medium)).foregroundStyle(Palette.mint)
                    }
                    Text(trip.title.trimmed.isEmpty ? "你的旅行" : trip.title)
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2).minimumScaleFactor(0.72)
                        .accessibilityAddTraits(.isHeader)
                    if showDates {
                        Text(trip.dateRange).font(.footnote.weight(.medium))
                            .foregroundStyle(.white.opacity(0.82))
                    }
                }
                .padding(20)
            }
            .overlay(alignment: .topLeading) {
                if trip.isExample {
                    Label("示例旅行", systemImage: "sparkle")
                        .font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 11).padding(.vertical, 7)
                        .glassEffect(.regular, in: .capsule)
                        .padding(14)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let menu {
                    GlassIconButton(icon: "ellipsis", title: "旅行选项", action: menu).padding(13)
                }
            }
        }
        .frame(height: 226)
        .clipShape(.rect(cornerRadius: 28))
        .overlay {
            RoundedRectangle(cornerRadius: 28)
                .strokeBorder(.white.opacity(0.17))
                .allowsHitTesting(false)
        }
    }

    private var coverColors: [Color] {
        switch trip.coverTheme ?? .coast {
        case .coast: [Palette.background, Palette.panel, Palette.aqua.opacity(0.85)]
        case .sunset: [Palette.background, Palette.violet.opacity(0.42), Palette.amber.opacity(0.85)]
        case .forest: [Palette.background, Color(red: 0.15, green: 0.31, blue: 0.22), Palette.mint.opacity(0.62)]
        }
    }

    @ViewBuilder private var cover: some View {
        if let data = trip.coverImage, let photo = UIImage(data: data) {
            Image(uiImage: photo).resizable().scaledToFill()
        } else if let name = trip.cover {
            Image(name).resizable().scaledToFill()
        } else {
            ZStack(alignment: .trailing) {
                LinearGradient(colors: coverColors,
                               startPoint: .bottomLeading, endPoint: .topTrailing)
                Image(systemName: "globe.asia.australia")
                    .font(.system(size: 170, weight: .ultraLight))
                    .foregroundStyle(Palette.mint.opacity(0.24))
                    .rotationEffect(.degrees(-19))
                    .padding(.trailing, -10)
            }
        }
    }
}

