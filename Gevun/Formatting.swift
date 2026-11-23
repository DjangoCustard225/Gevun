import SwiftUI
import GevunCore

extension Int {
    /// "1 song", "3 songs".
    func counted(_ noun: String) -> String { "\(self) \(self == 1 ? noun : noun + "s")" }
}

extension [Song] {
    /// "12 songs · 48 min".
    var summary: String {
        "\(count.counted("song")) · \(TimeLabel.duration(reduce(0) { $0 + ($1.duration ?? 0) }))"
    }
}

extension Binding {
    /// True while the optional holds a value; setting false clears it. For alerts and dialogs.
    func isPresent<Wrapped>() -> Binding<Bool> where Value == Wrapped? {
        Binding<Bool>(get: { wrappedValue != nil }, set: { if !$0 { wrappedValue = nil } })
    }
}
