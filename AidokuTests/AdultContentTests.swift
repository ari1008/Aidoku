@testable import Aidoku
import AidokuRunner
import Foundation
import Testing

struct AdultContentTests {
    @Test func usesRatingTagsAndSource() {
        #expect(AdultContent.matches(rating: .nsfw, tags: [], source: .safe))
        #expect(AdultContent.matches(rating: .unknown, tags: ["Drama", " Érotique "], source: nil))
        #expect(AdultContent.matches(rating: .safe, tags: [], source: .primarilyNsfw))
        #expect(!AdultContent.matches(rating: .suggestive, tags: ["Ecchi", "Mature", "Seinen"], source: .containsNsfw))
        #expect(!AdultContent.matches(rating: .safe, tags: ["Young Adult"], source: .safe))
    }

    @Test func remembersCorrections() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = MangaIdentifier(sourceKey: "a", mangaKey: "1")
        #expect(AdultContent.shown(in: defaults).isEmpty)
        AdultContent.keepShown(id, in: defaults)
        #expect(AdultContent.shown(in: defaults) == [id])
    }
}
