@testable import Aidoku
import Foundation
import Testing

struct MetronTrackerTests {
    @Test func readsTheHighestNumberedIssue() throws {
        let json = """
        {"count": 3, "next": null, "results": [
          {"id": 1, "issue": {"id": 11, "number": "9"}, "rating": null},
          {"id": 2, "issue": {"id": 12, "number": "10"}, "rating": 4},
          {"id": 3, "issue": {"id": 13, "number": "Annual 1"}, "rating": 2}
        ]}
        """
        let page = try JSONDecoder().decode(MetronPage<MetronCollectionItem>.self, from: Data(json.utf8))
        #expect(MetronTracker.last(page.results)?.id == 2)
        #expect(MetronTracker.last([]) == nil)
    }

    @Test func seriesFromListAndDetail() throws {
        let list = #"{"id": 5, "series": "Saga (2012)", "year_end": null, "issue_count": 66, "publisher": {"id": 1, "name": "Image"}}"#
        let detail = #"{"id": 6, "name": "Y", "year_end": 2008, "issue_count": 60, "publisher": {"id": 2, "name": "Vertigo"}}"#
        #expect(try JSONDecoder().decode(MetronSeries.self, from: Data(list.utf8)).series == "Saga (2012)")
        #expect(try JSONDecoder().decode(MetronSeries.self, from: Data(detail.utf8)).yearEnd == 2008)
    }

    @Test func queriesAndNumbers() {
        #expect(MetronTracker.query("Batman (2016) [VF]") == "Batman")
        #expect(MetronTracker.query("(Sic)") == "(Sic)")
        #expect(MetronTracker.number(12) == "12")
        #expect(MetronTracker.number(1.5) == "1.5")
        #expect(MetronClient.path("series/", ["q": "A+B & C"]) == "series/?q=A%2BB%20%26%20C")
    }

    @Test func savedTracksMergeUpdates() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TrackStore(defaults: defaults)
        let date = Date(timeIntervalSince1970: 1000)
        try await store.update("a") { $0.apply(TrackUpdate(score: 4, status: .reading, lastReadVolume: 2, startReadDate: date)) }
        try await store.update("a") { $0.apply(TrackUpdate(lastReadVolume: 3)) }
        #expect(await store.track("a") == SavedTrack(score: 4, status: 1, volume: 3, started: date))
        try await store.update("a") { $0.apply(TrackUpdate(score: 0, startReadDate: Date(timeIntervalSince1970: 0))) }
        #expect(await store.track("a") == SavedTrack(status: 1, volume: 3))
        #expect(await store.track("b") == nil)
    }
}
