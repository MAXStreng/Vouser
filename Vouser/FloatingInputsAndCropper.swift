import SwiftUI
import UIKit

/// Floating-label text/secure input field.
/// When empty and unfocused, the label rests inside the box; once focused or non-empty,
/// it smoothly shrinks to the top edge of the box and stays visible permanently.
struct FloatingLabelField: View {
    let title: String
    @Binding var text: String
    var isSecure: Bool = false
    var axis: Axis = .horizontal
    var lineLimit: ClosedRange<Int>? = nil
    var keyboard: UIKeyboardType = .default
    var autocapitalization: TextInputAutocapitalization = .sentences
    var disableAutocorrection: Bool = false
    var maxLength: Int? = nil
    var errorText: String? = nil
    var submitLabel: SubmitLabel = .done
    var isDisabled: Bool = false
    var onSubmit: (() -> Void)? = nil

    @FocusState private var isFocused: Bool
    @State private var revealSecret = false

    private var isFloated: Bool {
        isFocused || !text.isEmpty
    }

    private var borderColor: Color {
        if let errorText, !errorText.isEmpty { return Palette.danger }
        if isFocused { return Palette.accent }
        return Palette.edge
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Palette.surface.opacity(isDisabled ? 0.45 : 0.78))
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: isFocused ? 1.35 : 0.8)

                // Floating label header row
                HStack(spacing: 6) {
                    Text(LocalizedStringKey(title))
                        .font(isFloated ? .caption2.weight(.semibold) : .subheadline)
                        .foregroundStyle(
                            (errorText?.isEmpty == false)
                                ? Palette.danger
                                : (isFocused ? Palette.accent : Palette.muted)
                        )
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if isFloated, let maxLength {
                        Text("\(text.count)/\(maxLength)")
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(text.count > maxLength ? Palette.danger : Palette.muted)
                    }
                }
                .padding(.horizontal, 13)
                .padding(.top, isFloated ? 7 : 17)
                .allowsHitTesting(false)

                // Input control
                HStack(alignment: axis == .vertical ? .top : .center, spacing: 8) {
                    inputControl
                        .font(.body)
                        .foregroundStyle(isDisabled ? Palette.muted : Palette.ink)
                        .focused($isFocused)
                        .keyboardType(keyboard)
                        .textInputAutocapitalization(autocapitalization)
                        .autocorrectionDisabled(disableAutocorrection)
                        .submitLabel(submitLabel)
                        .disabled(isDisabled)
                        .onSubmit { onSubmit?() }

                    if isSecure {
                        Button {
                            revealSecret.toggle()
                        } label: {
                            Image(systemName: revealSecret ? "eye.slash" : "eye")
                                .font(.subheadline)
                                .foregroundStyle(Palette.muted)
                                .frame(width: 28, height: 28)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(revealSecret ? L("隐藏内容", "Hide text") : L("显示内容", "Show text"))
                    }
                }
                .padding(.horizontal, 13)
                .padding(.top, 23)
                .padding(.bottom, 10)
            }
            .frame(minHeight: axis == .vertical ? 82 : 54)
            .contentShape(.rect(cornerRadius: 14))
            .onTapGesture {
                guard !isDisabled else { return }
                isFocused = true
            }
            .animation(.snappy(duration: 0.22, extraBounce: 0), value: isFloated)
            .animation(.easeOut(duration: 0.16), value: isFocused)

            if let errorText, !errorText.isEmpty {
                Text(LocalizedStringKey(errorText))
                    .font(.caption)
                    .foregroundStyle(Palette.danger)
                    .padding(.horizontal, 4)
            }
        }
    }

    @ViewBuilder
    private var inputControl: some View {
        if isSecure && !revealSecret {
            SecureField("", text: $text)
        } else if axis == .vertical {
            if let lineLimit {
                TextField("", text: $text, axis: .vertical)
                    .lineLimit(lineLimit)
            } else {
                TextField("", text: $text, axis: .vertical)
                    .lineLimit(2...6)
            }
        } else {
            TextField("", text: $text)
        }
    }
}

/// Floating-label integer field wrapper for numeric form rows.
struct FloatingNumberField: View {
    let title: String
    @Binding var value: Int
    var range: ClosedRange<Int> = 0...99_999

    @State private var text: String = ""

    var body: some View {
        FloatingLabelField(
            title: title,
            text: $text,
            keyboard: .numberPad,
            autocapitalization: .never,
            disableAutocorrection: true
        )
        .onAppear {
            text = value > 0 ? String(value) : ""
        }
        .onChange(of: text) { _, raw in
            let digits = raw.filter(\.isNumber)
            if digits != raw { text = digits }
            if let parsed = Int(digits) {
                value = min(max(parsed, range.lowerBound), range.upperBound)
            } else if digits.isEmpty {
                value = range.lowerBound
            }
        }
        .onChange(of: value) { _, newValue in
            let expected = newValue > 0 ? String(newValue) : ""
            if text != expected && Int(text) != newValue {
                text = expected
            }
        }
    }
}

// MARK: - Interactive Image Cropper (Avatar & Card Covers)

enum ImageCropStyle: Equatable, Hashable {
    case circle
    case card(aspectRatio: CGFloat)

    var aspectRatio: CGFloat {
        switch self {
        case .circle: return 1.0
        case .card(let ratio): return max(0.5, min(ratio, 2.5))
        }
    }

    var cornerRadius: CGFloat {
        switch self {
        case .circle: return 0
        case .card: return 22
        }
    }

    var title: String {
        switch self {
        case .circle: return L("调整头像范围", "Crop Avatar")
        case .card: return L("调整卡片显示范围", "Crop Card Image")
        }
    }
}

struct ImageCropRequest: Identifiable {
    let id = UUID()
    let image: UIImage
    let style: ImageCropStyle
}

struct ImageCropperSheet: View {
    let image: UIImage
    let style: ImageCropStyle
    var onCancel: () -> Void
    var onComplete: (UIImage) -> Void

    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    private var normalizedImage: UIImage {
        image.normalizedOrientation()
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let maxCropW = max(180, geo.size.width - 40)
                let maxCropH = max(180, geo.size.height - 170)
                let ratio = style.aspectRatio
                let cropSize: CGSize = {
                    let wByWidth = maxCropW
                    let hByWidth = wByWidth / ratio
                    if hByWidth <= maxCropH {
                        return CGSize(width: wByWidth, height: hByWidth)
                    }
                    return CGSize(width: maxCropH * ratio, height: maxCropH)
                }()
                let baseImageSize = aspectFillSize(imageSize: normalizedImage.size, container: cropSize)

                ZStack {
                    Color.black.ignoresSafeArea()

                    Image(uiImage: normalizedImage)
                        .resizable()
                        .frame(width: baseImageSize.width * scale, height: baseImageSize.height * scale)
                        .offset(offset)
                        .gesture(
                            SimultaneousGesture(
                                DragGesture()
                                    .onChanged { value in
                                        let proposed = CGSize(
                                            width: lastOffset.width + value.translation.width,
                                            height: lastOffset.height + value.translation.height
                                        )
                                        offset = clampedOffset(proposed, base: baseImageSize, scale: scale, crop: cropSize)
                                    }
                                    .onEnded { _ in
                                        lastOffset = offset
                                    },
                                MagnificationGesture()
                                    .onChanged { value in
                                        let next = min(max(lastScale * value, 1.0), 4.5)
                                        scale = next
                                        offset = clampedOffset(offset, base: baseImageSize, scale: next, crop: cropSize)
                                    }
                                    .onEnded { _ in
                                        lastScale = scale
                                        lastOffset = offset
                                    }
                            )
                        )

                    // Dimmed mask outside crop window
                    Rectangle()
                        .fill(Color.black.opacity(0.62))
                        .overlay {
                            cropMaskShape(size: cropSize)
                                .blendMode(.destinationOut)
                        }
                        .compositingGroup()
                        .allowsHitTesting(false)

                    // Hairline frame guide
                    cropOutline(size: cropSize)
                        .allowsHitTesting(false)

                    // Bottom controls
                    VStack {
                        Spacer()
                        HStack(spacing: 14) {
                            Button("取消") {
                                onCancel()
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .background(Color.white.opacity(0.16), in: .capsule)

                            Button {
                                withAnimation(.snappy(duration: 0.25)) {
                                    scale = 1.0
                                    lastScale = 1.0
                                    offset = .zero
                                    lastOffset = .zero
                                }
                            } label: {
                                Label("还原", systemImage: "arrow.counterclockwise")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 11)
                                    .background(Color.white.opacity(0.12), in: .capsule)
                            }

                            Spacer()

                            Button {
                                let cropped = renderCropped(
                                    source: normalizedImage,
                                    baseSize: baseImageSize,
                                    cropSize: cropSize,
                                    scale: scale,
                                    offset: offset
                                )
                                onComplete(cropped)
                            } label: {
                                Text("使用")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 11)
                                    .background(Palette.buttonFill, in: .capsule)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 22)
                    }
                }
            }
            .navigationTitle(style.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
        }
    }

    @ViewBuilder
    private func cropMaskShape(size: CGSize) -> some View {
        switch style {
        case .circle:
            Circle().frame(width: size.width, height: size.height)
        case .card:
            RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                .frame(width: size.width, height: size.height)
        }
    }

    @ViewBuilder
    private func cropOutline(size: CGSize) -> some View {
        switch style {
        case .circle:
            Circle()
                .strokeBorder(Color.white.opacity(0.88), lineWidth: 1.5)
                .frame(width: size.width, height: size.height)
        case .card:
            RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.88), lineWidth: 1.5)
                .frame(width: size.width, height: size.height)
        }
    }

    private func aspectFillSize(imageSize: CGSize, container: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0 else { return container }
        let ratio = max(container.width / imageSize.width, container.height / imageSize.height)
        return CGSize(width: imageSize.width * ratio, height: imageSize.height * ratio)
    }

    private func clampedOffset(_ proposed: CGSize, base: CGSize, scale: CGFloat, crop: CGSize) -> CGSize {
        let maxX = max(0, (base.width * scale - crop.width) / 2)
        let maxY = max(0, (base.height * scale - crop.height) / 2)
        return CGSize(
            width: min(max(proposed.width, -maxX), maxX),
            height: min(max(proposed.height, -maxY), maxY)
        )
    }

    private func renderCropped(source: UIImage, baseSize: CGSize, cropSize: CGSize,
                               scale: CGFloat, offset: CGSize) -> UIImage {
        let targetLongSide: CGFloat = (style == .circle) ? 640 : 1800
        let outputSize: CGSize
        if cropSize.width >= cropSize.height {
            outputSize = CGSize(width: targetLongSide, height: targetLongSide * (cropSize.height / max(cropSize.width, 1)))
        } else {
            outputSize = CGSize(width: targetLongSide * (cropSize.width / max(cropSize.height, 1)), height: targetLongSide)
        }

        let drawFactor = outputSize.width / max(cropSize.width, 1)
        let renderedW = baseSize.width * scale * drawFactor
        let renderedH = baseSize.height * scale * drawFactor
        let originX = (outputSize.width - renderedW) / 2 + offset.width * drawFactor
        let originY = (outputSize.height - renderedH) / 2 + offset.height * drawFactor

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: outputSize, format: format)
        return renderer.image { _ in
            source.draw(in: CGRect(x: originX, y: originY, width: renderedW, height: renderedH))
        }
    }
}

private extension UIImage {
    func normalizedOrientation() -> UIImage {
        guard imageOrientation != .up else { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
