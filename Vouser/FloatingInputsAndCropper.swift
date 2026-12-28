import SwiftUI
import UIKit

/// Coordinates tap-outside-to-dismiss-keyboard across every window & sheet in the app
/// without interfering with buttons, toggles, scroll views, or text inputs.
@MainActor
final class GlobalKeyboardDismissManager: NSObject, UIGestureRecognizerDelegate {
    static let shared = GlobalKeyboardDismissManager()

    private var installed = false
    private var suppressUntil: TimeInterval = 0
    private var attachedWindows = NSHashTable<UIWindow>.weakObjects()

    func suppressBriefly(_ duration: TimeInterval = 0.20) {
        suppressUntil = max(suppressUntil, ProcessInfo.processInfo.systemUptime + duration)
    }

    func install() {
        attachToCurrentWindows()
        guard !installed else { return }
        installed = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidActivate(_:)),
            name: UIWindow.didBecomeVisibleNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidActivate(_:)),
            name: UIWindow.didBecomeKeyNotification,
            object: nil
        )
    }

    @objc private func windowDidActivate(_ note: Notification) {
        if let window = note.object as? UIWindow {
            attach(to: window)
        } else {
            attachToCurrentWindows()
        }
    }

    private func attachToCurrentWindows() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                attach(to: window)
            }
        }
    }

    private func attach(to window: UIWindow) {
        guard !attachedWindows.contains(window) else { return }
        // Skip system keyboard / remote keyboard windows
        let className = String(describing: type(of: window))
        if className.contains("RemoteKeyboard") || className.contains("TextEffects") {
            return
        }
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleBackgroundTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
        attachedWindows.add(window)
    }

    @objc private func handleBackgroundTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        guard ProcessInfo.processInfo.systemUptime >= suppressUntil else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        MainActor.assumeIsolated {
            var current = touch.view
            while let view = current {
                if view is UITextField || view is UITextView || view is UISearchBar {
                    return false
                }
                let typeName = String(describing: type(of: view))
                if typeName.contains("UIText") || typeName.contains("Keyboard") {
                    return false
                }
                current = view.superview
            }
            return true
        }
    }

    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                       shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }
}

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

    private var trailingContentInset: CGFloat {
        isSecure ? 44 : 13
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topLeading) {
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
                .padding(.leading, 13)
                .padding(.trailing, trailingContentInset)
                .padding(.top, isFloated ? 8 : 19)
                .allowsHitTesting(false)

                // Input control (uniform vertical placement for both plain and secure fields)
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
                    .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                    .padding(.leading, 13)
                    .padding(.trailing, trailingContentInset)
                    .padding(.top, 24)
                    .padding(.bottom, 10)
            }
            .frame(maxWidth: .infinity, minHeight: axis == .vertical ? 92 : 58, maxHeight: axis == .vertical ? nil : 58, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Palette.surface.opacity(isDisabled ? 0.45 : 0.82))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: isFocused ? 1.4 : 1.0)
            }
            .overlay(alignment: .trailing) {
                if isSecure {
                    RevealSecretButton(revealed: $revealSecret, height: 58)
                }
            }
            .contentShape(.rect(cornerRadius: 14))
            .onTapGesture {
                guard !isDisabled else { return }
                GlobalKeyboardDismissManager.shared.suppressBriefly()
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
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 2)
        .padding(.horizontal, 1)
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

private struct RevealSecretButton: View {
    @Binding var revealed: Bool
    let height: CGFloat

    var body: some View {
        Button {
            GlobalKeyboardDismissManager.shared.suppressBriefly()
            revealed.toggle()
        } label: {
            Image(systemName: revealed ? "eye.slash" : "eye")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Palette.muted)
                .frame(width: 44, height: height)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(revealed ? L("隐藏内容", "Hide text") : L("显示内容", "Show text"))
    }
}

/// In a grouped Form the section owns the background, insets and separators.
/// Use promptOnly when the surrounding section already identifies the input.
struct FormInputField: View {
    let title: String
    var hint: String? = nil
    var promptOnly = false
    @Binding var text: String
    var isSecure = false
    var axis: Axis = .horizontal
    var lineLimit: ClosedRange<Int>? = nil
    var keyboard: UIKeyboardType = .default
    var autocapitalization: TextInputAutocapitalization = .sentences
    var disableAutocorrection = false
    var errorText: String? = nil
    var onSubmit: (() -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focused: Bool
    @State private var revealed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if promptOnly {
                editor
            } else if axis == .vertical || isSecure || typeSize.isAccessibilitySize {
                label
                editor
            } else {
                HStack(spacing: 12) {
                    label
                    editor
                        .multilineTextAlignment(.trailing)
                        .frame(minWidth: 100)
                }
            }
            if let errorText, !errorText.isEmpty {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(Palette.danger)
            }
        }
        .font(.body)
        .contentShape(Rectangle())
        .onTapGesture {
            GlobalKeyboardDismissManager.shared.suppressBriefly()
            focused = true
        }
    }

    private var label: some View {
        Text(LocalizedStringKey(title))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
    }

    private var editor: some View {
        HStack(spacing: 4) {
            input
                .textFieldStyle(.plain)
                .focused($focused)
                .keyboardType(keyboard)
                .textInputAutocapitalization(autocapitalization)
                .autocorrectionDisabled(disableAutocorrection)
                .submitLabel(.done)
                .onSubmit { onSubmit?() }
                .accessibilityLabel(Text(LocalizedStringKey(title)))
                .frame(maxWidth: .infinity)
            if isSecure {
                RevealSecretButton(revealed: $revealed, height: 44)
            }
        }
    }

    @ViewBuilder private var input: some View {
        let prompt = promptOnly ? Text(LocalizedStringKey(title)) : Text(hint ?? L("请输入", "Enter value"))
        if isSecure && !revealed {
            SecureField("", text: $text, prompt: prompt)
        } else if axis == .vertical {
            TextField("", text: $text, prompt: prompt, axis: .vertical)
                .lineLimit(lineLimit ?? 2...6)
        } else {
            TextField("", text: $text, prompt: prompt)
        }
    }
}

struct FormNumberField: View {
    let title: String
    @Binding var value: Int
    var range: ClosedRange<Int> = 0...99_999

    @State private var text: String = ""

    var body: some View {
        FormInputField(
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

// MARK: - 3D Glowing 6-Digit Verification Code Input

enum VerificationCodeState: Equatable {
    case idle
    case verifying
    case success
    case error
}

private struct HorizontalShakeEffect: GeometryEffect {
    var shakes: CGFloat
    var amplitude: CGFloat = 10

    var animatableData: CGFloat {
        get { shakes }
        set { shakes = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let phase = shakes.truncatingRemainder(dividingBy: 1)
        let damper = max(0, 1 - phase)
        let dx = sin(phase * .pi * 6) * amplitude * damper
        return ProjectionTransform(CGAffineTransform(translationX: dx, y: 0))
    }
}

private struct AnimatedCheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.23, y: rect.minY + rect.height * 0.52))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.43, y: rect.minY + rect.height * 0.72))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.78, y: rect.minY + rect.height * 0.30))
        return path
    }
}

/// 6-digit tactile 3D OTP input with:
/// - Flowing golden-yellow shimmer border around every entered digit box
/// - Success transition: yellow -> green border, 6 boxes converge into one, morphing into a glowing circular checkmark
/// - Error transition: yellow -> red border, fluid damped horizontal shake, then clears digits automatically
struct VerificationCodeBoxesView: View {
    @Binding var code: String
    @Binding var state: VerificationCodeState
    var onComplete: ((String) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool

    @State private var shakeTrigger: CGFloat = 0
    @State private var converged = false
    @State private var morphedToCircle = false
    @State private var checkmarkTrim: CGFloat = 0
    @State private var successHapticCount = 0
    @State private var errorHapticCount = 0
    @State private var animationTask: Task<Void, Never>?

    private let digitCount = 6

    private var digits: [String] {
        Array(code.prefix(digitCount)).map { String($0) }
    }

    private var needsFlowAnimation: Bool {
        guard !reduceMotion, !morphedToCircle else { return false }
        return !digits.isEmpty || state == .verifying || state == .success || state == .error
    }

    private var activeBorderColor: Color {
        switch state {
        case .idle, .verifying: Palette.amber
        case .success: Palette.success
        case .error: Palette.danger
        }
    }

    var body: some View {
        ZStack {
            // Hidden numeric TextField backing with native iOS one-time-code autofill
            TextField("", text: Binding(
                get: { code },
                set: { raw in
                    guard state != .success else { return }
                    let cleaned = String(raw.filter(\.isNumber).prefix(digitCount))
                    if cleaned != code {
                        code = cleaned
                        if state == .error { state = .idle }
                        if cleaned.count == digitCount {
                            onComplete?(cleaned)
                        }
                    }
                }
            ))
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .focused($isFocused)
            .frame(width: 1, height: 1)
            .opacity(0.01)
            .allowsHitTesting(false)

            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !needsFlowAnimation)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let speed: Double = (state == .verifying) ? 260 : 145
                let baseAngle = (t * speed).truncatingRemainder(dividingBy: 360)

                ZStack(alignment: .center) {
                    if !morphedToCircle {
                        GeometryReader { geo in
                            let spacing: CGFloat = 8
                            let totalSpacing = spacing * CGFloat(digitCount - 1)
                            let boxWidth = max(40, min(52, (geo.size.width - totalSpacing) / CGFloat(digitCount)))
                            let step = boxWidth + spacing
                            let centerIndex = CGFloat(digitCount - 1) / 2.0

                            HStack(spacing: spacing) {
                                ForEach(0..<digitCount, id: \.self) { idx in
                                    let digit = idx < digits.count ? digits[idx] : ""
                                    let filled = !digit.isEmpty
                                    let isCurrentCursor = isFocused && idx == min(digits.count, digitCount - 1) && state == .idle
                                    let convergeDX = converged ? (centerIndex - CGFloat(idx)) * step : 0

                                    digitBox(
                                        index: idx,
                                        digit: digit,
                                        filled: filled,
                                        isCursor: isCurrentCursor,
                                        angle: baseAngle + Double(idx) * 42,
                                        width: boxWidth
                                    )
                                    .offset(x: convergeDX)
                                    .scaleEffect(converged ? (idx == 2 || idx == 3 ? 1.04 : 0.88) : 1.0)
                                    .opacity(converged && idx != 2 && idx != 3 ? 0.0 : (converged && idx == 3 ? 0.0 : 1.0))
                                }
                            }
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 68)
                        .modifier(HorizontalShakeEffect(shakes: shakeTrigger, amplitude: 11))
                    }

                    if morphedToCircle {
                        successBadgeView
                            .frame(maxWidth: .infinity, alignment: .center)
                            .transition(.scale(scale: 0.72).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 74, maxHeight: 74, alignment: .center)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .contentShape(.rect)
        .onTapGesture {
            guard state != .success else { return }
            GlobalKeyboardDismissManager.shared.suppressBriefly()
            isFocused = true
        }
        .onChange(of: state) { _, newState in
            handleStateTransition(newState)
        }
        .onDisappear {
            animationTask?.cancel()
        }
        .sensoryFeedback(.success, trigger: successHapticCount)
        .sensoryFeedback(.error, trigger: errorHapticCount)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("6 位邮箱验证码，已输入 \(digits.count) 位", "6-digit verification code, \(digits.count) digits entered"))
    }

    @ViewBuilder
    private func digitBox(index: Int, digit: String, filled: Bool, isCursor: Bool,
                          angle: Double, width: CGFloat) -> some View {
        let height: CGFloat = 58
        let corner: CGFloat = 14
        let showFlowBorder = filled || state == .success || state == .error || state == .verifying
        let glowColor = activeBorderColor

        ZStack {
            // 3D lower extruded bevel / drop shadow layer
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(colorScheme == .dark ? Color.black.opacity(0.65) : Palette.ink.opacity(0.14))
                .offset(y: filled ? 4.5 : 3)
                .blur(radius: filled ? 2.5 : 1.5)

            // Raised 3D keycap body with top-to-bottom depth gradient
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Palette.surface,
                            colorScheme == .dark ? Palette.panel : Palette.background
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .shadow(
                    color: showFlowBorder ? glowColor.opacity(colorScheme == .dark ? 0.34 : 0.24) : Palette.ink.opacity(0.08),
                    radius: showFlowBorder ? 8 : 5,
                    x: 0,
                    y: showFlowBorder ? 4 : 3
                )

            // Inner top specular rim for crisp 3D depth
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.24 : 0.92),
                            Color.clear
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.2
                )

            // Neutral base border
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(
                    isCursor ? Palette.accent.opacity(0.65) : Palette.edge.opacity(0.85),
                    lineWidth: isCursor ? 1.3 : 0.9
                )

            // Flowing luminous ring (amber when entered -> smoothly shifts to green on success / red on error)
            if showFlowBorder {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(
                        AngularGradient(
                            gradient: Gradient(stops: [
                                .init(color: glowColor.opacity(0.28), location: 0.0),
                                .init(color: glowColor.opacity(0.55), location: 0.22),
                                .init(color: glowColor, location: 0.44),
                                .init(color: Color.white.opacity(0.92), location: 0.50),
                                .init(color: glowColor, location: 0.56),
                                .init(color: glowColor.opacity(0.32), location: 0.80),
                                .init(color: glowColor.opacity(0.28), location: 1.0)
                            ]),
                            center: .center,
                            angle: .degrees(angle)
                        ),
                        lineWidth: 2.3
                    )
                    .transition(.opacity)
            }

            // Digit glyph or subtle cursor pulse
            if filled {
                Text(digit)
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(state == .error ? Palette.danger : (state == .success ? Palette.success : Palette.ink))
                    .transition(.scale(scale: 0.55).combined(with: .opacity))
            } else if isCursor {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Palette.accent)
                    .frame(width: 2.2, height: 22)
            }
        }
        .frame(width: width, height: height)
        .offset(y: filled && !converged ? -1.5 : 0)
        .scaleEffect(filled && !converged ? 1.03 : 1.0)
        .animation(.spring(response: 0.26, dampingFraction: 0.72), value: filled)
        .animation(.easeInOut(duration: 0.28), value: state)
    }

    private var successBadgeView: some View {
        ZStack {
            // Soft outer emerald halo
            Circle()
                .fill(Palette.success.opacity(colorScheme == .dark ? 0.24 : 0.16))
                .frame(width: 72, height: 72)
                .blur(radius: 6)

            // 3D raised circular badge
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Palette.success, Palette.success.opacity(0.84)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 60, height: 60)
                .overlay {
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.65), Color.clear],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1.5
                        )
                }
                .shadow(color: Palette.success.opacity(0.40), radius: 12, x: 0, y: 5)

            AnimatedCheckmarkShape()
                .trim(from: 0, to: checkmarkTrim)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 3.6, lineCap: .round, lineJoin: .round))
                .frame(width: 34, height: 34)
        }
    }

    private func handleStateTransition(_ newState: VerificationCodeState) {
        animationTask?.cancel()
        switch newState {
        case .idle, .verifying:
            withAnimation(.snappy(duration: 0.25)) {
                converged = false
                morphedToCircle = false
                checkmarkTrim = 0
            }

        case .success:
            isFocused = false
            successHapticCount += 1
            animationTask = Task { @MainActor in
                // 1. Hold green glowing border on all 6 boxes briefly so the yellow->green shift is unmistakable
                try? await Task.sleep(for: .milliseconds(320))
                guard !Task.isCancelled, state == .success else { return }

                // 2. Converge all 6 3D cards into one unified center card
                withAnimation(.spring(response: 0.44, dampingFraction: 0.78)) {
                    converged = true
                }
                try? await Task.sleep(for: .milliseconds(330))
                guard !Task.isCancelled, state == .success else { return }

                // 3. Morph converged card into circular green checkmark badge
                withAnimation(.spring(response: 0.38, dampingFraction: 0.72)) {
                    morphedToCircle = true
                }
                try? await Task.sleep(for: .milliseconds(110))
                guard !Task.isCancelled, state == .success else { return }
                withAnimation(.easeOut(duration: 0.34)) {
                    checkmarkTrim = 1.0
                }
            }

        case .error:
            errorHapticCount += 1
            animationTask = Task { @MainActor in
                // 1. Border transitions yellow -> red immediately, then damped horizontal shake across all 6 boxes
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled, state == .error else { return }
                withAnimation(.linear(duration: 0.48)) {
                    shakeTrigger += 1
                }
                try? await Task.sleep(for: .milliseconds(520))
                guard !Task.isCancelled, state == .error else { return }

                // 2. Clear code smoothly and restore ready state for re-entry
                withAnimation(.snappy(duration: 0.24)) {
                    code = ""
                    state = .idle
                }
                isFocused = true
            }
        }
    }
}
