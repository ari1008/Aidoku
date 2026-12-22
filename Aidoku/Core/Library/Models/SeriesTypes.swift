import Foundation

enum SeriesType: String, Codable, CaseIterable {
    case manga, webtoon, comic, bandeDessinee, press, undefined

    var title: String { NSLocalizedString("TYPE_" + rawValue.uppercased(), comment: "") }
}

struct SeriesTypes: Codable, Equatable {
    var series: [MangaIdentifier: SeriesType] = [:]
    var sources: [String: SeriesType] = [:]
    var filter: SeriesType?

    func override(for id: MangaIdentifier) -> SeriesType? {
        series[id] ?? sources[id.sourceKey]
    }

    func resolve(_ id: MangaIdentifier, viewer: Int16) -> SeriesType {
        if let type = override(for: id) { return type }
        switch viewer {
            case 4: return .webtoon
            case 1: return .manga
            default: return .undefined
        }
    }

    /// Files a newly imported series as press, unless the person chose a type for it.
    static func markPress(_ id: MangaIdentifier, in defaults: UserDefaults = .standard) throws {
        var types = load(from: defaults)
        guard types.series[id] == nil else { return }
        types.series[id] = .press
        try types.save(to: defaults)
    }

    static func clearFilter(in defaults: UserDefaults = .standard) {
        var types = load(from: defaults)
        guard types.filter != nil else { return }
        types.filter = nil
        try? types.save(to: defaults)
    }

    private static let key = "Library.seriesTypes.v1"

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key) else { return Self() }
        return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }

    func save(to defaults: UserDefaults = .standard) throws {
        defaults.set(try JSONEncoder().encode(self), forKey: Self.key)
    }
}
