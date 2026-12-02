import Foundation
import GevunCore

/// Listens that couldn't reach the server, kept on this device and sent in order once it's reachable again.
@MainActor
final class ScrobbleQueue {
    private struct Entry: Codable, Equatable {
        let namespace: String
        let songID: String
        let date: Date
    }

    /// Last.fm ignores listens older than two weeks, so there's no point keeping them longer.
    private static let maximumAge: TimeInterval = 14 * 24 * 3600
    private static let maximumCount = 1000
    private let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PendingListens.json")
    private var entries: [Entry]
    private var flushing = false

    init() {
        entries = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    /// Reports a listen now, or keeps it for later when the server can't be reached.
    func submit(_ songID: String, api: NavidromeAPI, connected: Bool) async {
        let entry = Entry(namespace: DownloadKey.namespace(for: api.instance), songID: songID, date: Date())
        guard connected else { return keep(entry) }
        do {
            try await api.scrobble(songID, at: entry.date)
            await flush(api: api)
        } catch  where Self.isConnectionProblem(error) {
            keep(entry)
        } catch { /* The server refused this listen; retrying won't help. */  }
    }

    /// Sends this server's saved listens, oldest first, stopping at the first connection problem.
    func flush(api: NavidromeAPI) async {
        let namespace = DownloadKey.namespace(for: api.instance)
        guard !flushing, entries.contains(where: { $0.namespace == namespace }) else { return }
        flushing = true
        defer { flushing = false }
        discardExpired()
        // Saved once at the end, not after every listen sent.
        defer { save() }
        for entry in entries where entry.namespace == namespace {
            do {
                try await api.scrobble(entry.songID, at: entry.date)
            } catch  where Self.isConnectionProblem(error) {
                break
            } catch { /* Refused by the server: drop it like a sent one. */  }
            entries.removeAll { $0 == entry }
        }
    }

    /// Forgets a removed server's saved listens.
    func remove(namespace: String) {
        entries.removeAll { $0.namespace == namespace }
        save()
    }

    private func keep(_ entry: Entry) {
        entries.append(entry)
        discardExpired()
        if entries.count > Self.maximumCount { entries.removeFirst(entries.count - Self.maximumCount) }
        save()
    }

    private func discardExpired() {
        let cutoff = Date().addingTimeInterval(-Self.maximumAge)
        entries.removeAll { $0.date < cutoff }
    }

    private func save() {
        try? JSONEncoder().encode(entries).write(to: url, options: .atomic)
    }

    /// No connection, or a proxy in front of the server that's down: worth trying again later.
    private static func isConnectionProblem(_ error: Error) -> Bool {
        if error is URLError { return true }
        if case GevunError.http(let status) = error { return status >= 500 }
        return false
    }
}
