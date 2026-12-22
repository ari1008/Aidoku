import AidokuRunner
import CoreData

/// Finds the adult series for the hidden mode, from what their source says about them.
enum AdultContent {
    private static let shownKey = "Library.adultShown.v1"
    private static let firstNoticeKey = "Library.adultNotice.v1"

    /// Tags that only describe explicit works. "Ecchi" or "Mature" cover too many ordinary series.
    private static let tags: Set = [
        "hentai", "smut", "adult", "adulte", "adults only", "pour adultes", "porn", "pornographic", "pornographique",
        "erotica", "erotique", "18+", "+18", "r18", "r-18", "nsfw"
    ]

    static func matches(rating: AidokuRunner.ContentRating, tags: [String], source: AidokuRunner.SourceContentRating?) -> Bool {
        if rating == .nsfw || source == .primarilyNsfw { return true }
        return tags.contains { tag in
            let name = tag.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            return self.tags.contains(name.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// Series that the person chose to always show, never hidden again by this rule.
    static func shown(in defaults: UserDefaults = .standard) -> Set<MangaIdentifier> {
        defaults.data(forKey: shownKey).flatMap { try? JSONDecoder().decode(Set<MangaIdentifier>.self, from: $0) } ?? []
    }

    static func keepShown(_ id: MangaIdentifier, in defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(shown(in: defaults).union([id])) else { return }
        defaults.set(data, forKey: shownKey)
    }

    /// Whether the source itself stays out of sight, with the series that nothing else describes.
    static func matches(source: SourceInfo) -> Bool {
        AppSettings.library.hideAdult.get() && source.contentRating == .primarilyNsfw
    }

    /// Series that iCloud or a source just brought, which the rules do not know yet.
    struct NewSeries {
        private let applies = !HiddenMode.isOn && AppSettings.library.hideAdult.get()
        private let shown = AdultContent.shown()

        func contains(_ object: MangaObject) -> Bool {
            applies && !shown.contains(object.identifier) && AdultContent.matches(
                rating: AidokuRunner.ContentRating(rawValue: UInt8(object.nsfw + 1)) ?? .unknown, tags: object.tags ?? [], source: nil
            )
        }
    }

    /// Looks through all known series, as a source can rate one after it was added or read.
    @MainActor
    static func hide() async {
        let found = await find()
        var rules = HiddenLibrary.load()
        // the first version kept these series with those hidden by hand
        if UserDefaults.standard.bool(forKey: firstNoticeKey) {
            rules.series.subtract(found)
            UserDefaults.standard.removeObject(forKey: firstNoticeKey)
        }
        rules.adult = found.filter { !rules.sources.contains($0.sourceKey) && !rules.series.contains($0) }
        if rules != HiddenLibrary.load() { rules.commitVisibility() }
    }

    /// The series the rule applies to: none when it is off.
    @MainActor
    private static func find() async -> Set<MangaIdentifier> {
        guard AppSettings.library.hideAdult.get() else { return [] }
        let sources = await SourceManager.shared.getSourceInfos(sorted: false)
        let ratings = Dictionary(sources.map { ($0.sourceId, $0.contentRating) }) { first, _ in first }
        return await CoreDataManager.shared.container.performBackgroundTask { context in
            let series = ((try? context.fetch(MangaObject.fetchRequest())) ?? []).map { $0.toNewManga() }
            let adult = series.filter {
                matches(rating: $0.contentRating, tags: $0.tags ?? [], source: ratings[$0.sourceKey])
            }.map(\.identifier)

            // history can outlive its series: without an installed source, nothing tells what it was
            let request = NSFetchRequest<NSDictionary>(entityName: "History")
            request.resultType = .dictionaryResultType
            request.propertiesToFetch = ["sourceId", "mangaId"]
            request.returnsDistinctResults = true
            let read = ((try? context.fetch(request)) ?? []).compactMap { row -> MangaIdentifier? in
                guard let source = row["sourceId"] as? String, let manga = row["mangaId"] as? String else { return nil }
                return MangaIdentifier(sourceKey: source, mangaKey: manga)
            }
            let orphans = Set(read).subtracting(series.map(\.identifier)).filter { id in
                guard Backup.isExternal(id.sourceKey) else { return false }
                return ratings[id.sourceKey].map { $0 == .primarilyNsfw } ?? true
            }
            return orphans.union(adult)
        }.subtracting(shown())
    }
}
