import AidokuRunner
import UIKit

/// Hides the adult series of the library, from what their source says about them.
enum AdultContent {
    private static let shownKey = "Library.adultShown.v1"
    private static let firstNoticeKey = "Library.adultNotice.v1"
    private static let noticeKey = "Library.adultNotice.v2"

    /// True while the person has the adult series shown in the library, until they hide them again or quit the app.
    static var revealed: Bool {
        get { lock.withLock { isRevealed } }
        set { lock.withLock { isRevealed = newValue } }
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var isRevealed = false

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
    /// - Parameter announce: Says how many series are hidden, even if the person was already told about the rule.
    @MainActor
    static func hide(announce: Bool = false) async {
        let found = await find()
        var rules = HiddenLibrary.load()
        // the first version kept these series with those hidden by hand
        if UserDefaults.standard.bool(forKey: firstNoticeKey) {
            rules.series.subtract(found)
            UserDefaults.standard.removeObject(forKey: firstNoticeKey)
        }
        rules.adult = found.filter { !rules.sources.contains($0.sourceKey) && !rules.series.contains($0) }
        if rules != HiddenLibrary.load() { rules.commitVisibility() }
        guard !rules.adult.isEmpty, announce || !UserDefaults.standard.bool(forKey: noticeKey) else { return }
        let count = rules.adult.count
        Task { await tell(count) }
    }

    /// The series the rule applies to: none when it is off.
    @MainActor
    private static func find() async -> Set<MangaIdentifier> {
        guard AppSettings.library.hideAdult.get() else { return [] }
        let sources = await SourceManager.shared.getSourceInfos(sorted: false)
        let ratings = Dictionary(sources.map { ($0.sourceId, $0.contentRating) }) { first, _ in first }
        return await CoreDataManager.shared.container.performBackgroundTask { context in
            let series = CoreDataManager.shared.getLibraryManga(context: context).compactMap { $0.manga?.toNewManga() }
            return Set(series.filter {
                matches(rating: $0.contentRating, tags: $0.tags ?? [], source: ratings[$0.sourceKey])
            }.map(\.identifier))
        }.subtracting(shown())
    }

    /// Says how many series are hidden and how to see them, without titles.
    @MainActor
    private static func tell(_ count: Int) async {
        guard let delegate = UIApplication.shared.appDelegate else { return }
        // an alert presented over another one is lost
        while delegate.topViewController == nil || delegate.topViewController is UIAlertController {
            guard (try? await Task.sleep(nanoseconds: 500_000_000)) != nil else { return }
        }
        delegate.presentAlert(
            title: NSLocalizedString("HIDE_ADULT"),
            message: String(format: NSLocalizedString("HIDE_ADULT_NOTICE_%lld"), count),
            completion: { UserDefaults.standard.set(true, forKey: noticeKey) }
        )
    }
}
