import AVKit
import SwiftUI

/// Opens the system's list of speakers. Like Apple Music's button, it shows what's playing the music now,
/// with its name below unless that's the device itself.
struct AirPlayButton: View {
    /// Runs as the list opens.
    let onOpen: () -> Void
    @Environment(ArtworkAppearance.self) private var appearance
    @State private var output = lastOutput
    /// What was playing the music when the player was last open, so its name is there from the start.
    private static var lastOutput = AudioOutput()

    var body: some View {
        let tint = Color(appearance.playerLowerTint)
        RoutePicker(onOpen: onOpen)
            .overlay {
                Group {
                    if output.isBluetooth {
                        HStack(spacing: -1) {
                            Image(systemName: "speaker.fill").font(.system(size: 20.5))
                            BluetoothRune().stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                                .frame(width: 9.7, height: 17.7)
                        }.offset(x: -1.3)
                    } else {
                        Image(systemName: output.symbol).font(.system(size: 21, weight: .medium))
                    }
                }.foregroundStyle(tint.opacity(output.name == nil ? 0.64 : 0.78))
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .frame(width: 44, height: 44)
            .overlay {
                if let name = output.name {
                    Text(name).font(.caption.weight(.semibold)).foregroundStyle(tint.opacity(0.78))
                        .lineLimit(1).frame(width: 200).offset(y: 33).allowsHitTesting(false)
                        .accessibilityLabel("Playing on \(name)")
                }
            }
            .onChange(of: output.name) { Self.lastOutput = output }
            .task {
                output = await .current()
                let changes = NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification)
                for await _ in changes.map({ _ in () }) { output = await .current() }
            }
    }
}

/// Where the music is playing.
private struct AudioOutput: Sendable {
    /// Nil for the device's own speaker.
    var name: String?
    var symbol = "airplay.audio"
    var isBluetooth = false

    /// Asks the audio system, which can take a moment, off the main thread.
    @concurrent static func current() async -> AudioOutput {
        guard let port = AVAudioSession.sharedInstance().currentRoute.outputs.first else { return AudioOutput() }
        switch port.portType {
        case .builtInSpeaker, .builtInReceiver: return AudioOutput()
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: return AudioOutput(name: port.portName, isBluetooth: true)
        case .headphones: return AudioOutput(name: port.portName, symbol: "headphones")
        case .carAudio: return AudioOutput(name: port.portName, symbol: "car.fill")
        case .airPlay: return AudioOutput(name: port.portName)
        default: return AudioOutput(name: port.portName, symbol: "hifispeaker.fill")
        }
    }
}

/// Apple's own button, drawn clear so `AirPlayButton` can put its symbol on top.
private struct RoutePicker: UIViewRepresentable {
    let onOpen: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onOpen) }

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .clear
        view.activeTintColor = .clear
        view.prioritizesVideoDevices = false
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) { context.coordinator.onOpen = onOpen }

    final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        var onOpen: () -> Void
        init(_ onOpen: @escaping () -> Void) { self.onOpen = onOpen }
        func routePickerViewWillBeginPresentingRoutes(_ view: AVRoutePickerView) { onOpen() }
    }
}

private struct BluetoothRune: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        return Path { path in
            path.move(to: point(0, 0.27))
            path.addLines([
                point(0, 0.27), point(1, 0.73), point(0.5, 1), point(0.5, 0), point(1, 0.27), point(0, 0.73),
            ])
        }
    }
}
