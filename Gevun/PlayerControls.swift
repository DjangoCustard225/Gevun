import AVKit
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

/// Apple's AirPlay button, which opens the system's list of speakers and lights up while one is playing.
struct AirPlayButton: UIViewRepresentable {
    let accent: Color

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white.withAlphaComponent(0.8)
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) { view.activeTintColor = UIColor(accent) }
}

extension View {
    /// Draws the view on a shape. While it's on, the shape is bright and the view is cut out of it, so the
    /// player's background shows through; otherwise the shape is filled with `idle` opacity.
    func cutOut(_ on: Bool, from shape: some Shape, idle: Double) -> some View {
        ZStack {
            shape.fill(.white.opacity(idle)).overlay { self.foregroundStyle(.white) }.opacity(on ? 0 : 1)
            shape.fill(.white.opacity(0.72))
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
