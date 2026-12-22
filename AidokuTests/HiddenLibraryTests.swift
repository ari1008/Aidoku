@testable import Aidoku
import Foundation
import Testing

struct HiddenLibraryTests {
    @Test func independentScopes() throws {
        let first = MangaIdentifier(sourceKey: "a.b", mangaKey: "c")
        let second = MangaIdentifier(sourceKey: "a", mangaKey: "b.c")
        var rules = HiddenLibrary(sources: ["a.b"], series: [first])
        #expect(!rules.contains(second))
        rules.sources.remove("a.b")
        #expect(rules.contains(first))
        #expect(!rules.contains(.init(sourceKey: "a.b", mangaKey: "other")))
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try rules.save(to: defaults)
        #expect(HiddenLibrary.load(from: defaults) == rules)
    }

    @Test func paginationUsesSameRules() throws {
        let rules = HiddenLibrary(sources: ["all"], series: [.init(sourceKey: "one", mangaKey: "1")])
        let predicate = try #require(rules.visiblePredicate)
        for source in ["all", "one", "other"] {
            for manga in ["1", "2"] {
                let row = ["sourceId": source, "mangaId": manga] as NSDictionary
                let id = MangaIdentifier(sourceKey: source, mangaKey: manga)
                #expect(predicate.evaluate(with: row) == !rules.contains(id))
            }
        }
        #expect(HiddenLibrary().visiblePredicate == nil)
    }
}
