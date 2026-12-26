import Foundation

/// Writes a value to its file off the main thread. Writes run in order, and one that a newer one replaces
/// before it starts is skipped, since the newer one holds the same changes.
@MainActor
final class FileWriter {
    private let file: URL
    private var latest: Task<Void, Never>?
    private var generation = 0

    init(_ file: URL) { self.file = file }

    /// `value` is asked for as the write starts, so a large one isn't copied when it changes meanwhile.
    func write<Value: Encodable & Sendable>(
        priority: TaskPriority = .utility, _ value: @escaping @MainActor () -> Value,
        onFailure: @escaping @MainActor (Error) -> Void = { _ in }
    ) {
        generation += 1
        let generation = generation, previous = latest, file = file
        latest = Task {
            await previous?.value
            guard generation == self.generation else { return }
            let value = value()
            do {
                try await Task.detached(priority: priority) {
                    try JSONEncoder().encode(value).write(to: file, options: .atomic)
                }.value
            } catch { onFailure(error) }
        }
    }

    /// Waits for writes already started, for example before the app is suspended.
    func finish() async {
        var current = latest
        while let task = current {
            await task.value
            current = latest == task ? nil : latest
        }
    }
}

extension URL {
    nonisolated func file(_ name: String) -> URL { appending(path: name, directoryHint: .notDirectory) }
}
