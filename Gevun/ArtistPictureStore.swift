import GevunCore
import Observation
import UIKit

/// Artists' photos, colours and lettering from Apple Music, found by name. Artists it doesn't know keep the
/// picture the server has.
@MainActor
final class ArtistPictureStore {
    fileprivate struct Entry: Codable, Sendable {
        let pictures: AppleMusicClient.ApplePictures
        let checked: Date
        var isFresh: Bool { Date().timeIntervalSince(checked) < (pictures.photo == nil ? 7 : 30) * 86400 }
    }

    /// What's known about one artist. Views only follow the artists they show, so a lookup that finishes
    /// doesn't update every photo on screen.
    @Observable
    final class Record {
        fileprivate var entry: Entry?
        /// Whether a lookup has ended, even if it found nothing out.
        fileprivate var tried = false
        fileprivate var photoFailed = false
        /// The colour at the photo's edges if it came without one, and the photo that was taken from.
        fileprivate var edge: PageColor?
        @ObservationIgnored fileprivate var edgeSource: URL?
        fileprivate var logo: UIImage?
        /// The lettering's own colour, unless it's white or has several.
        fileprivate var logoColor: PageColor?
        @ObservationIgnored fileprivate var logoSource: URL?
        /// When a lookup last failed, so scrolling without a connection doesn't try again and again.
        @ObservationIgnored fileprivate var failed: Date?
    }

    private var records: [String: Record] = [:]
    private let client: AppleMusicClient
    private let index = URL.cachesDirectory.file("ArtistPictures.json")
    private let disk = ArtworkDiskCache(folder: "ArtistPictures")
    private let images = NSCache<NSString, UIImage>()
    private var photoTasks: [String: Task<UIImage?, Never>] = [:]
    /// Artists waiting to be looked up, which only works a few at a time. The last ones asked for are likely
    /// still on screen, so they go first.
    private var waiting: [String] = []
    private var finding: Task<Void, Never>?
    /// Reading saved lookups, which happens off the main thread after launch.
    private var restoring: Task<Void, Never>?
    private lazy var writer = FileWriter(index)

    init(client: AppleMusicClient) {
        self.client = client
        // Several screens of an iPad's artist grid, so scrolling back shows photos at once.
        images.totalCostLimit = 96 * 1024 * 1024
        let index = index, disk = disk
        restoring = Task { [weak self] in
            let saved = await Task.detached(priority: .utility) {
                (try? Data(contentsOf: index)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) }
            }.value
            guard let self else { return }
            // What was found while the file was read is newer.
            for (key, entry) in saved ?? [:] where record(key).entry == nil { record(key).entry = entry }
        }
        Task.detached(priority: .background) { await disk.trim() }
    }

    private func record(_ key: String) -> Record {
        if let record = records[key] { return record }
        let record = Record()
        records[key] = record
        return record
    }
    private func record(for artist: Artist) -> Record { record(AppleMusicClient.normalized(artist.name)) }
    private static var isEnabled: Bool {
        PreferenceKey.enrichesArtistPage
    }

    // MARK: What's known

    /// The address of the artist's photo, unless it couldn't be loaded.
    func photoURL(_ artist: Artist) -> URL? {
        let record = record(for: artist)
        return Self.isEnabled && !record.photoFailed ? record.entry?.pictures.photo : nil
    }
    /// Whether the artist has a photo to show, even if it's still loading.
    func hasPhoto(_ artist: Artist) -> Bool { photoURL(artist) != nil }
    /// Whether there's no photo to come, so far as is known.
    func lacksPhoto(_ artist: Artist) -> Bool {
        let record = record(for: artist)
        return !hasPhoto(artist) && (record.entry != nil || record.tried || !Self.isEnabled)
    }
    /// Colours for the artist's page.
    func look(_ artist: Artist) -> AppTheme? {
        let record = record(for: artist)
        guard hasPhoto(artist),
            let color = record.entry?.pictures.photoColor.flatMap(PageColor.init(hex:)) ?? record.edge
        else { return nil }
        return AppTheme(page: color.page, buttons: record.logoColor?.button)
    }
    func logoURL(_ artist: Artist) -> URL? { hasPhoto(artist) ? record(for: artist).entry?.pictures.logo : nil }
    /// The artist's own lettering, for showing in place of the name on a dark page.
    func logo(_ artist: Artist) -> UIImage? { hasPhoto(artist) ? record(for: artist).logo : nil }
    /// Whether the lettering is known but still has to load.
    func awaitsLogo(_ artist: Artist) -> Bool {
        logoURL(artist).map { $0 != record(for: artist).logoSource } ?? false
    }

    // MARK: Looking up

    /// Looks the artist up unless that was done lately. A page that opens is looked up at once, artists in
    /// lists one after another.
    func find(_ artist: Artist, atOnce: Bool = false) async {
        guard Self.isEnabled else { return }
        await restoring?.value
        let record = record(for: artist)
        if atOnce { record.photoFailed = false }
        guard record.entry?.isFresh != true, !Self.isRecent(record.failed) else { return }
        guard atOnce else { return findLater(artist.name) }
        do {
            keep(try await client.applePictures(name: artist.name, waits: false), in: record)
        } catch is AppleMusicClient.Busy {
            findLater(artist.name)
        } catch is CancellationError {
            return
        } catch {
            record.failed = Date()
        }
        record.tried = true
    }

    private func findLater(_ name: String) {
        waiting.removeAll { $0 == name }
        // Artists that scrolled past long ago aren't worth it.
        waiting = waiting.suffix(30) + [name]
        guard finding == nil else { return }
        finding = Task {
            while let name = waiting.popLast() {
                let record = record(AppleMusicClient.normalized(name))
                guard Self.isEnabled, record.entry?.isFresh != true else { continue }
                do {
                    keep(try await client.applePictures(name: name, waits: true), in: record)
                } catch { record.failed = Date() }
                record.tried = true
            }
            finding = nil
        }
    }

    private func keep(_ pictures: AppleMusicClient.ApplePictures, in record: Record) {
        record.entry = Entry(pictures: pictures, checked: Date())
        record.failed = nil
        writer.write { self.records.compactMapValues(\.entry) }
    }

    private static func isRecent(_ failure: Date?) -> Bool {
        failure.map { Date().timeIntervalSince($0) < 60 } ?? false
    }

    // MARK: Loading

    /// The size to ask for a photo that goes across an iPad.
    nonisolated static let bandPixels = 2400

    /// The saved square is enough for everything but the band across an iPad, which Apple Music crops around
    /// the faces.
    private static func address(of photo: URL, size: Int) -> URL {
        guard size == bandPixels, photo.lastPathComponent == "1200x1200cc.jpg" else { return photo }
        return photo.deletingLastPathComponent().appendingPathComponent("\(size)x\(size * 483 / 1000)va.jpg")
    }

    /// A photo already in memory at `size`, for showing in a row's first frame.
    func cachedPhoto(_ photo: URL, size: Int) -> UIImage? {
        images.object(forKey: "\(photo.absoluteString):\(size)" as NSString)
    }

    /// A smaller copy that's in memory, to show until the right one is there. The band across an iPad is cut
    /// differently, so nothing stands in for it.
    func standIn(_ photo: URL, size: Int) -> UIImage? {
        guard size != Self.bandPixels else { return nil }
        for other in [600, 300, 192] where other < size {
            if let image = cachedPhoto(photo, size: other) { return image }
        }
        return nil
    }

    /// The artist's photo scaled to `size` pixels, so list rows don't decode full-size portraits.
    func photo(_ artist: Artist, size: Int) async -> UIImage? {
        guard let photo = photoURL(artist) else { return nil }
        let key = "\(photo.absoluteString):\(size)"
        if let image = images.object(forKey: key as NSString) { return image }
        if let task = photoTasks[key] { return await task.value }
        let task = Task<UIImage?, Never> {
            let record = record(for: artist)
            guard let image = await Self.load(Self.address(of: photo, size: size), from: disk, size: size) else {
                record.photoFailed = true
                return nil
            }
            if record.entry?.pictures.photoColor == nil, record.edgeSource != photo,
                let edge = await CoverColor.edge(of: image)
            {
                record.edgeSource = photo
                record.edge = edge
            }
            images.setObject(
                image, forKey: key as NSString, cost: image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0)
            return image
        }
        photoTasks[key] = task
        let image = await task.value
        photoTasks[key] = nil
        return image
    }

    /// Loads the artist's lettering, if they have any.
    func loadLogo(_ artist: Artist) async {
        let record = record(for: artist)
        guard let url = logoURL(artist), record.logoSource != url else { return }
        let image = await Self.load(url, from: disk, size: nil)
        guard !Task.isCancelled else { return }
        // Dark lettering couldn't be read on the page.
        let lettering = await image?.lettering()
        record.logoSource = url
        record.logoColor = lettering?.color
        record.logo = lettering == nil ? nil : image
    }

    /// A picture saved earlier, or else downloaded.
    @concurrent private static func load(_ url: URL, from disk: ArtworkDiskCache, size: Int?) async -> UIImage? {
        if let data = disk.data(for: url.absoluteString), let image = await scaled(data, size: size) {
            return image
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(AppleMusicClient.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
            let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
            data.count <= 16 * 1024 * 1024, let image = await scaled(data, size: size)
        else { return nil }
        disk.store(data, for: url.absoluteString)
        return image
    }

    private nonisolated static func scaled(_ data: Data, size: Int?) async -> UIImage? {
        guard let source = UIImage(data: data) else { return nil }
        guard let size else { return await source.byPreparingForDisplay() ?? source }
        let scale = CGFloat(size) / max(1, source.size.width, source.size.height)
        let area = CGSize(width: source.size.width * scale, height: source.size.height * scale)
        return await source.byPreparingThumbnail(ofSize: area) ?? source
    }
}

private struct Lettering: Sendable {
    let color: PageColor?
}

extension UIImage {
    /// Whether enough of what's drawn on a transparent background is bright enough to read on a dark page, and
    /// the colour of those parts unless they're white or have several.
    @concurrent fileprivate func lettering() async -> Lettering? {
        guard let pixels = pixels(side: 64) else { return nil }
        var drawn = 0.0, light = 0.0, strength = 0.0
        var total = PageColor(red: 0, green: 0, blue: 0)
        for offset in stride(from: 0, to: pixels.count, by: 4) where pixels[offset + 3] > 128 {
            // The colours were multiplied by the opacity.
            let alpha = Double(pixels[offset + 3])
            let red = Double(pixels[offset]) / alpha, green = Double(pixels[offset + 1]) / alpha
            let blue = Double(pixels[offset + 2]) / alpha
            drawn += 1
            guard 0.3 * red + 0.59 * green + 0.11 * blue > 0.55 else { continue }
            light += 1
            strength += max(red, green, blue) - min(red, green, blue)
            total.red += red
            total.green += green
            total.blue += blue
        }
        guard drawn > 0, light * 5 >= drawn else { return nil }
        let color = PageColor(red: total.red / light, green: total.green / light, blue: total.blue / light)
        let brightest = max(color.red, color.green, color.blue), darkest = min(color.red, color.green, color.blue)
        // Different colours average out to a grey.
        let single = brightest - darkest > 0.7 * strength / light - 0.03
        return Lettering(color: single && darkest < 0.94 ? color : nil)
    }
}
