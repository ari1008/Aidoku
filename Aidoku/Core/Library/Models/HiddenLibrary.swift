import Foundation

struct HiddenLibrary: Codable, Hashable, Sendable {
    var sources: Set<String> = []
    var series: Set<MangaIdentifier> = []

    func contains(_ id: MangaIdentifier) -> Bool {
        sources.contains(id.sourceKey) || series.contains(id)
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
    var visiblePredicate: NSPredicate? {
        var excluded: [NSPredicate] = []
        if !sources.isEmpty {
            excluded.append(NSPredicate(format: "sourceId IN %@", Array(sources)))
        }
        for (source, ids) in Dictionary(grouping: series, by: \.sourceKey) {
            excluded.append(NSPredicate(format: "sourceId == %@ AND mangaId IN %@", source, ids.map(\.mangaKey)))
        }
        guard !excluded.isEmpty else { return nil }
        return NSCompoundPredicate(notPredicateWithSubpredicate: NSCompoundPredicate(orPredicateWithSubpredicates: excluded))
    }
}
