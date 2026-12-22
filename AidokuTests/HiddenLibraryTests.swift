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

    @Test func adultSeriesAreHiddenApart() throws {
        let id = MangaIdentifier(sourceKey: "a", mangaKey: "1")
        let rules = HiddenLibrary(adult: [id])
        #expect(rules.contains(id))
        let row = ["sourceId": "a", "mangaId": "1"] as NSDictionary
        #expect(try !#require(rules.visiblePredicate).evaluate(with: row))
        // rules saved before adult series were kept apart
        let old = try JSONDecoder().decode(HiddenLibrary.self, from: Data(#"{"sources": ["b"], "series": []}"#.utf8))
        #expect(old == HiddenLibrary(sources: ["b"]))
    }

    @Test func predicateFollowsARelationship() throws {
        let rules = HiddenLibrary(sources: ["b"], adult: [.init(sourceKey: "a", mangaKey: "1")])
        let predicate = try #require(rules.visiblePredicate(prefix: "history."))
        for (source, manga, visible) in [("a", "1", false), ("a", "2", true), ("b", "1", false)] {
            #expect(predicate.evaluate(with: ["history": ["sourceId": source, "mangaId": manga]]) == visible)
        }
    }

    @Test func hiddenModeEndsAfterInactivity() {
        let minute = 60 * NSEC_PER_SEC
        #expect(HiddenMode.remaining(since: minute, now: 3 * minute, minutes: 5) == 3 * minute)
        #expect(HiddenMode.remaining(since: minute, now: 6 * minute, minutes: 5) == 0)
        #expect(HiddenMode.remaining(since: minute, now: 0, minutes: 5) == 5 * minute)
    }
}
