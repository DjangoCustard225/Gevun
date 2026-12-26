import SwiftUI

/// Shrinks a button slightly while it's pressed.
struct PlayerButtonStyle: ButtonStyle {
    /// Runs as the finger lands, before the button's action.
    var onPress: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .scaleEffect(pressed && !reduceMotion ? 0.88 : 1)
            .animation(
                pressed ? .easeOut(duration: 0.1) : .spring(response: 0.35, dampingFraction: 0.7), value: pressed
            )
            .onChange(of: pressed) { _, pressed in if pressed { onPress?() } }
    }
}

/// Apple Music's playback buttons: while one is pressed it shrinks a little over a pale circle, which
/// swells and fades once it's let go.
struct TransportButtonStyle: ButtonStyle {
    /// Off for play and pause, whose symbols bring their own bounce.
    var bounces = true

    func makeBody(configuration: Configuration) -> some View {
        PressedTransportButton(label: configuration.label, pressed: configuration.isPressed, bounces: bounces)
    }
}

private struct PressedTransportButton<Label: View>: View {
    let label: Label
    let pressed: Bool
    let bounces: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var labelScale: CGFloat = 1
    @State private var circleScale: CGFloat = 1
    @State private var circleOpacity: Double = 0

    var body: some View {
        label.scaleEffect(labelScale)
            .background {
                Circle().fill(.white.opacity(0.08)).frame(width: 60, height: 60)
                    .scaleEffect(circleScale).opacity(circleOpacity)
            }
            // Playback changes in the same update as the release, which would cut an implicit animation short.
            .onChange(of: pressed) { _, pressed in
                withAnimation(.easeOut(duration: pressed ? 0.02 : 0.28)) { circleOpacity = pressed ? 1 : 0 }
                guard !reduceMotion else { return }
                if pressed { circleScale = 1 }
                withAnimation(.easeOut(duration: pressed ? 0.08 : 0.16)) { circleScale = pressed ? 0.94 : 1.03 }
                withAnimation(
                    pressed
                        ? .easeOut(duration: 0.14)
                        : bounces ? .spring(response: 0.4, dampingFraction: 0.65) : .easeInOut(duration: 0.3)
                ) { labelScale = pressed ? 0.84 : 1 }
            }
    }
}

/// Play and pause as in Apple Music: one symbol shrinks away while the other springs up in its place.
struct PlayPauseSymbol: View {
    let isPlaying: Bool
    let loading: Bool
    /// Every start loads for a moment, so the spinner waits until it's worth showing.
    @State private var showsSpinner = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SwappingSymbols(isPlaying: isPlaying, reduceMotion: reduceMotion)
            .opacity(showsSpinner ? 0 : 1)
            .overlay { if showsSpinner { ProgressView().controlSize(.large).tint(.white) } }
            .task(id: loading) {
                if loading { try? await Task.sleep(for: .seconds(0.6)) }
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.15)) { showsSpinner = loading }
            }
    }
}

private struct SwappingSymbols: UIViewRepresentable {
    let isPlaying: Bool
    let reduceMotion: Bool

    func makeUIView(context: Context) -> SwapView { SwapView(isPlaying: isPlaying) }
    func updateUIView(_ view: SwapView, context: Context) { view.show(isPlaying, reduceMotion: reduceMotion) }

    final class SwapView: UIView {
        private static let hiddenScale: CGFloat = 0.2
        private let play = SwapView.symbol("play.fill", size: 43)
        private let pause = SwapView.symbol("pause.fill", size: 49.5)
        private var isPlaying: Bool

        init(isPlaying: Bool) {
            self.isPlaying = isPlaying
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            for view in [play, pause] { addSubview(view) }
            let hidden = isPlaying ? play : pause
            hidden.alpha = 0
            hidden.transform = CGAffineTransform(scaleX: Self.hiddenScale, y: Self.hiddenScale)
        }
        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        private static func symbol(_ name: String, size: CGFloat) -> UIImageView {
            let view = UIImageView(
                image: UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size)))
            view.tintColor = .white
            view.sizeToFit()
            return view
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            for view in [play, pause] { view.center = CGPoint(x: bounds.midX, y: bounds.midY) }
        }

        func show(_ isPlaying: Bool, reduceMotion: Bool) {
            guard isPlaying != self.isPlaying else { return }
            self.isPlaying = isPlaying
            let arriving = isPlaying ? pause : play, leaving = isPlaying ? play : pause
            if reduceMotion {
                arriving.transform = .identity
                arriving.fade(to: 1, over: 0.2, .easeOut)
                leaving.fade(to: 0, over: 0.2, .easeOut)
                return
            }
            leaving.scale(to: Self.hiddenScale, over: 0.12, .easeIn)
            leaving.fade(to: 0, over: 0.13, .easeIn)
            arriving.scale(to: 1, along: .symbol, delay: 0.06)
            arriving.fade(to: 1, over: isPlaying ? 0.13 : 0.32, .easeOut, delay: 0.05)
        }
    }
}

extension View {
    /// Draws the view on a shape. While it's on, the shape is bright and the view is cut out of it, so the
    /// player's background shows through; otherwise the shape is filled with `idle` opacity.
    func cutOut(_ on: Bool, from shape: some Shape, idle: Double, tint: Color) -> some View {
        ZStack {
            shape.fill(tint.opacity(idle)).overlay { self.foregroundStyle(.white) }.opacity(on ? 0 : 1)
            shape.fill(tint.opacity(0.64))
                .overlay { self.foregroundStyle(.black).blendMode(.destinationOut) }
                .compositingGroup().opacity(on ? 1 : 0)
        }.animation(.easeOut(duration: 0.15), value: on)
    }

    /// Fades a list out at its top while there's more of it above.
    func topFade(_ isScrolled: Bool) -> some View {
        mask {
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [.black.opacity(isScrolled ? 0 : 1), .black], startPoint: .top, endPoint: .bottom
                ).frame(height: 48)
                Color.black
            }.animation(.easeOut(duration: 0.2), value: isScrolled)
        }
    }
}
