import Foundation

struct HiddenLibrary: Codable, Hashable, Sendable {
    var sources: Set<String> = []
    var series: Set<MangaIdentifier> = []
    /// Series hidden by the adult content rule.
    var adult: Set<MangaIdentifier> = []

    func contains(_ id: MangaIdentifier) -> Bool {
        sources.contains(id.sourceKey) || series.contains(id) || adult.contains(id)
    }

    /// What the screens leave out: nothing while the hidden mode is on.
    /// Trackers, notifications and exports keep to `load`, which always hides everything.
    static func onScreen() -> Self {
        HiddenMode.isOn ? Self() : load()
    }

    static let changed = Notification.Name("Library.visibilityChanged")
    static let key = "Library.hidden.v1"

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key) else { return Self() }
        return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }

    func save(to defaults: UserDefaults = .standard) throws {
        defaults.set(try JSONEncoder().encode(self), forKey: Self.key)
    }

    // Apply exclusions before Core Data pagination, including for sparse pages.
    var visiblePredicate: NSPredicate? { visiblePredicate(prefix: "") }

    /// - Parameter prefix: Path to the object that names the series, such as `history.`.
    func visiblePredicate(prefix: String) -> NSPredicate? {
        let source = prefix + "sourceId", manga = prefix + "mangaId"
        var excluded: [NSPredicate] = []
        if !sources.isEmpty {
            excluded.append(NSPredicate(format: "%K IN %@", source, Array(sources)))
        }
        for (key, ids) in Dictionary(grouping: series.union(adult), by: \.sourceKey) {
            excluded.append(NSPredicate(format: "%K == %@ AND %K IN %@", source, key, manga, ids.map(\.mangaKey)))
        }
        guard !excluded.isEmpty else { return nil }
        return NSCompoundPredicate(notPredicateWithSubpredicate: NSCompoundPredicate(orPredicateWithSubpredicates: excluded))
    }
}

extension HiddenLibrary {
    private enum CodingKeys: CodingKey { case sources, series, adult }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sources = try values.decode(Set<String>.self, forKey: .sources)
        series = try values.decode(Set<MangaIdentifier>.self, forKey: .series)
        // absent from what earlier versions saved
        adult = try values.decodeIfPresent(Set<MangaIdentifier>.self, forKey: .adult) ?? []
    }
}
