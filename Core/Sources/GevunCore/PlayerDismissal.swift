import Foundation

/// Screen-space motion shared by the player gesture and its release animation.
public struct PlayerDismissalPhysics {
    public let height: Double
    public init(height: Double) { self.height = max(1, height) }
    public var threshold: Double { min(180, max(110, height * 0.18)) }
    private var resistanceStart: Double { height * 0.6 }
    private var resistanceLength: Double { height * 0.25 }

    // Ordinary pulls follow the finger exactly; resistance only limits very long pulls.
    public func offset(for distance: Double) -> Double {
        let distance = max(0, distance)
        guard distance > resistanceStart else { return distance }
        let extra = distance - resistanceStart
        return resistanceStart + resistanceLength * extra / (extra + resistanceLength)
    }

    public func distance(for offset: Double) -> Double {
        let offset = max(0, offset)
        guard offset > resistanceStart else { return offset }
        let extra = min(resistanceLength - 0.001, offset - resistanceStart)
        return resistanceStart + resistanceLength * extra / (resistanceLength - extra)
    }

    public func velocity(_ velocity: Double, at distance: Double) -> Double {
        let extra = max(0, distance - resistanceStart)
        let slope = resistanceLength / (extra + resistanceLength)
        return velocity * slope * slope
    }

    public func shouldDismiss(offset: Double, velocity: Double) -> Bool {
        // An upward reversal always returns the player, even after a long downward pull.
        guard velocity > -180 else { return false }
        return offset >= threshold || (offset >= 28 && velocity >= 500 && offset + velocity * 0.18 >= threshold)
    }
}

/// A spring's motion worked out ahead of time, so the system can play it without the app's help.
public struct PlayerSpring: Sendable {
    public let response: Double
    public let damping: Double

    public init(response: Double, damping: Double) {
        self.response = response
        self.damping = min(1, max(0, damping))
    }

    /// How much of the way is left, from 1 at the start to 0 at rest. `velocity` is how fast the distance
    /// still grows when the spring takes over, in distances per second.
    public func remaining(at time: Double, velocity: Double = 0) -> Double {
        guard time > 0 else { return 1 }
        let speed = 2 * Double.pi / response, turn = speed * (1 - damping * damping).squareRoot()
        let push = velocity + damping * speed
        guard turn > 0.001 else { return exp(-speed * time) * (1 + push * time) }
        return exp(-damping * speed * time) * (cos(turn * time) + push / turn * sin(turn * time))
    }
}

/// How visible each part is while the mini player grows into the full screen (`progress` 0 to 1) and shrinks
/// back, measured from Apple Music.
public enum PlayerMorph {
    /// The mini player's title and buttons, which leave early as it opens.
    public static func row(opening progress: Double) -> Double { max(0, 1 - 1.53 * pow(max(0, progress), 1.5)) }
    /// The player's title and controls.
    public static func controls(opening progress: Double) -> Double { progress * progress }
    /// The cover's colours, over the glass.
    public static func backdrop(opening progress: Double) -> Double { progress * progress * progress }
    /// Closing, the card stays solid until it's nearly the size of the mini player.
    public static func backdrop(closing progress: Double) -> Double { ramp(progress, from: 0.2, to: 0.55) }
    /// Sideways, the player's title is as high as the mini player's, so it leaves sooner.
    public static func controls(closing progress: Double, sideways: Bool = false) -> Double {
        sideways ? ramp(progress, from: 0.7, to: 1) : ramp(progress, from: 0.2, to: 0.5)
    }
    /// The shade over the page behind, by how much of the screen the card has covered.
    public static func shade(covering progress: Double) -> Double { 0.53 * min(1, max(0, progress)) }

    private static func ramp(_ value: Double, from start: Double, to end: Double) -> Double {
        let share = min(1, max(0, (value - start) / (end - start)))
        return share * share * (3 - 2 * share)
    }
}
