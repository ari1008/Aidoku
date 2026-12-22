import AidokuRunner
import UIKit

/// Something kept while reading: a quote, or a piece of a page.
struct Clip: Codable, Identifiable, Equatable {
    var id = UUID()
    /// What it comes from: a book, an article or a series.
    let reference: String
    let title: String
    var excerpt = ""
    var comment = ""

    // what follows is absent from the notes of earlier versions
    var date: Date?
    /// Chapter and page, as shown to the person.
    var place: String?
    /// File name in `ClipStore.folder`.
    var image: String?
    var series: MangaIdentifier?
    var chapter: String?
    /// Starts at 1, like the reader.
    var page: Int?
    /// Position in a book, as Readium writes it.
    var locator: String?
    /// The series was adult when this was kept, even if it is not in the library.
    var adult: Bool?

    var markdown: String {
        let heading = "## " + title + (place.map { " · " + $0 } ?? "")
        let quoted = excerpt.isEmpty ? "" : excerpt.components(separatedBy: .newlines).map { "> " + $0 }.joined(separator: "\n")
        return [heading, quoted, comment].filter { !$0.isEmpty }.joined(separator: "\n\n") + "\n"
    }

    func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || [title, excerpt, comment, place ?? ""].contains { $0.localizedStandardContains(query) }
    }

    func isHidden(by rules: HiddenLibrary, adultRule: Bool, shown: Set<MangaIdentifier>) -> Bool {
        guard let series else { return false }
        return rules.contains(series) || (adult == true && adultRule && !shown.contains(series))
    }
}

extension Clip {
    /// - Parameter page: Starts at 1.
    @MainActor
    init(manga: AidokuRunner.Manga, chapter: AidokuRunner.Chapter?, chapterKey: String, page: Int) {
        reference = manga.sourceKey + "/" + manga.key
        title = manga.title
        place = [chapter?.formattedTitle(), "p. \(page)"].compactMap { $0 }.joined(separator: " · ")
        series = manga.identifier
        self.chapter = chapterKey
        self.page = page
        adult = AdultContent.matches(
            rating: manga.contentRating, tags: manga.tags ?? [],
            source: SourceManager.shared.store.source(for: manga.sourceKey)?.contentRating
        )
    }
}

enum ClipStore {
    static let key = "Library.clips.v3"
    static let folder = FileManager.default.applicationSupportDirectory.appendingPathComponent("Clips", isDirectory: true)
    private static let largestSide: CGFloat = 1600

    static func load(from defaults: UserDefaults = .standard) -> [Clip] {
        defaults.data(forKey: key).map(decode) ?? []
    }

    static func decode(_ data: Data) -> [Clip] {
        (try? JSONDecoder().decode([Clip].self, from: data)) ?? []
    }

    static func save(_ clips: [Clip], to defaults: UserDefaults = .standard) throws {
        defaults.set(try JSONEncoder().encode(clips), forKey: key)
        Task { await ClipReminder.reschedule() }
    }

    static func add(_ clip: Clip) throws {
        var clip = clip
        clip.date = Date()
        try save([clip] + load())
    }

    static func update(_ clip: Clip) throws {
        try save(load().map { $0.id == clip.id ? clip : $0 })
    }

    static func remove(_ clip: Clip) throws {
        try save(load().filter { $0.id != clip.id })
        if let file = imageFile(clip) { try? FileManager.default.removeItem(at: file) }
    }

    /// What the screens show: nothing of the hidden series while the hidden mode is off.
    static func onScreen(_ clips: [Clip]) -> [Clip] {
        HiddenMode.isOn ? clips : withoutHidden(clips)
    }

    /// For the reminders, which show outside the app.
    static func withoutHidden(_ clips: [Clip]) -> [Clip] {
        let rules = HiddenLibrary.load(), adultRule = AppSettings.library.hideAdult.get(), shown = AdultContent.shown()
        return clips.filter { !$0.isHidden(by: rules, adultRule: adultRule, shown: shown) }
    }

    // MARK: Images

    static func imageFile(_ clip: Clip) -> URL? {
        // the name can come from a backup, and must stay in the folder
        clip.image.map { folder.appendingPathComponent(($0 as NSString).lastPathComponent) }
    }

    /// - Parameter area: The part to keep, in coordinates from 0 to 1.
    /// - Returns: The name of the new file.
    static func write(_ image: UIImage, area: CGRect) throws -> String {
        guard let data = crop(image, to: area).jpegData(compressionQuality: 0.85) else { throw CocoaError(.fileWriteUnknown) }
        let name = UUID().uuidString + ".jpg"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(name), options: .atomic)
        return name
    }

    static func crop(_ image: UIImage, to area: CGRect) -> UIImage {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let part = CGSize(width: max(1, pixels.width * area.width), height: max(1, pixels.height * area.height))
        let factor = min(1, largestSide / max(part.width, part.height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: max(1, (part.width * factor).rounded()), height: max(1, (part.height * factor).rounded()))
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(
                x: -area.minX * pixels.width * factor, y: -area.minY * pixels.height * factor,
                width: pixels.width * factor, height: pixels.height * factor
            ))
        }
    }

    // MARK: Backups

    static func exportImages() -> [String: Data] {
        load().reduce(into: [:]) { images, clip in
            guard let file = imageFile(clip), let data = try? Data(contentsOf: file) else { return }
            images[file.lastPathComponent] = data
        }
    }

    static func importImages(_ images: [String: Data]) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (name, data) in images {
                let name = (name as NSString).lastPathComponent
                guard name.hasSuffix(".jpg") else { continue }
                try data.write(to: folder.appendingPathComponent(name), options: .atomic)
            }
        } catch {
            LogManager.logger.error("Could not restore the images of excerpts: \(error)")
        }
    }
}
