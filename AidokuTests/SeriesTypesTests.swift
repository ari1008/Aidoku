@testable import Aidoku
import Foundation
import Testing

struct SeriesTypesTests {
    @Test func precedenceAndPersistence() throws {
        let id = MangaIdentifier(sourceKey: "a", mangaKey: "1")
        var types = SeriesTypes()
        #expect(types.resolve(id, viewer: 4) == .webtoon)
        #expect(types.resolve(id, viewer: 1) == .manga)
        #expect(types.resolve(id, viewer: 2) == .undefined)
        types.sources["a"] = .comic
        #expect(types.resolve(id, viewer: 4) == .comic)
        types.series[id] = .bandeDessinee
        #expect(types.resolve(id, viewer: 4) == .bandeDessinee)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try types.save(to: defaults)
        #expect(SeriesTypes.load(from: defaults) == types)
    }

    @Test func pressKeepsTheChosenType() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = MangaIdentifier(sourceKey: "local", mangaKey: "le monde")
        try SeriesTypes.markPress(id, in: defaults)
        #expect(SeriesTypes.load(from: defaults).override(for: id) == .press)
        var types = SeriesTypes.load(from: defaults)
        types.series[id] = .comic
        try types.save(to: defaults)
        try SeriesTypes.markPress(id, in: defaults)
        #expect(SeriesTypes.load(from: defaults).override(for: id) == .comic)
    }

    @Test func clearingTheFilterKeepsTheTypes() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var types = SeriesTypes(sources: ["a": .comic], filter: .webtoon)
        try types.save(to: defaults)
        SeriesTypes.clearFilter(in: defaults)
        types.filter = nil
        #expect(SeriesTypes.load(from: defaults) == types)
    }
}
