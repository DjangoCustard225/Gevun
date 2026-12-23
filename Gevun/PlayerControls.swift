import SwiftUI

/// Shrinks a button slightly while it's pressed, over a faint circle.
struct PlayerButtonStyle: ButtonStyle {
    var ring = true
    /// Runs as the finger lands, before the button's action.
    var onPress: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .background {
                if ring { Circle().fill(.white.opacity(pressed ? 0.14 : 0)).scaleEffect(pressed ? 1 : 1.15) }
            }
            .scaleEffect(pressed && !reduceMotion ? 0.88 : 1)
            .animation(
                pressed ? .easeOut(duration: 0.1) : .spring(response: 0.35, dampingFraction: 0.7), value: pressed
            )
            .onChange(of: pressed) { _, pressed in if pressed { onPress?() } }
    }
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
}

extension View {
    /// Fades a list out at its top while there's more of it above.
    func topFade(_ isScrolled: Bool, height: CGFloat = 48) -> some View {
        mask {
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [.black.opacity(isScrolled ? 0 : 1), .black], startPoint: .top, endPoint: .bottom
                ).frame(height: height)
                Color.black
            }.animation(.easeOut(duration: 0.2), value: isScrolled)
        }
    }
}
