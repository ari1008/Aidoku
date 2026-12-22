import AidokuRunner
import UIKit

/// Hides the adult series of the library, from what their source says about them.
enum AdultContent {
    private static let shownKey = "Library.adultShown.v1"
    private static let noticeKey = "Library.adultNotice.v1"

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

    /// Series that the person took out of the hidden space, never hidden again by this rule.
    static func shown(in defaults: UserDefaults = .standard) -> Set<MangaIdentifier> {
        defaults.data(forKey: shownKey).flatMap { try? JSONDecoder().decode(Set<MangaIdentifier>.self, from: $0) } ?? []
    }

    static func keepShown(_ id: MangaIdentifier, in defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(shown(in: defaults).union([id])) else { return }
        defaults.set(data, forKey: shownKey)
    }

    /// Looks through the whole library, as a source can rate a series after it was added.
    @MainActor
    static func hide() async {
        guard AppSettings.library.hideAdult.get() else { return }
        let sources = await SourceManager.shared.getSourceInfos(sorted: false)
        let ratings = Dictionary(sources.map { ($0.sourceId, $0.contentRating) }) { first, _ in first }
        let found: Set<MangaIdentifier> = await CoreDataManager.shared.container.performBackgroundTask { context in
            let series = CoreDataManager.shared.getLibraryManga(context: context).compactMap { $0.manga?.toNewManga() }
            return Set(series.filter {
                matches(rating: $0.contentRating, tags: $0.tags ?? [], source: ratings[$0.sourceKey])
            }.map(\.identifier))
        }
        var rules = HiddenLibrary.load()
        let new = found.subtracting(shown()).filter { !rules.contains($0) }
        guard !new.isEmpty else { return }
        rules.series.formUnion(new)
        rules.commitVisibility()
        // said once, and without titles
        guard !UserDefaults.standard.bool(forKey: noticeKey) else { return }
        UserDefaults.standard.set(true, forKey: noticeKey)
        UIApplication.shared.appDelegate?.presentAlert(
            title: NSLocalizedString("HIDE_ADULT"), message: NSLocalizedString("HIDE_ADULT_NOTICE")
        )
    }
}
