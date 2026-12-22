@testable import Aidoku
import Foundation
import Testing

struct LocalTrackerTests {
    @Test func identifiersRoundTrip() {
        let id = MangaIdentifier(sourceKey: "fr.source", mangaKey: "/bd/thorgal")
        #expect(LocalTracker.series(LocalTracker.trackId(id)) == id)
        #expect(LocalTracker.series("nothing") == nil)
    }

    @Test func keepsDetailsWhenTrackedAgain() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tracker = LocalTracker(store: TrackStore(defaults: defaults)) { _ in 3 }
        let id = suite + "/1"
        _ = try await tracker.register(trackId: id, highestChapterRead: nil, earliestReadDate: nil)
        #expect(await tracker.getState(trackId: id).status == .planning)
        #expect(await tracker.getState(trackId: id).lastReadVolume == 3)
        try await tracker.update(trackId: id, update: TrackUpdate(score: 8, status: .completed, lastReadVolume: 5))
        _ = try await tracker.register(trackId: id, highestChapterRead: 1, earliestReadDate: Date())
        let state = await tracker.getState(trackId: id)
        #expect(state.status == .completed)
        #expect(state.lastReadVolume == 5)
        #expect(state.score == 8)
    }

    @Test func exportsRows() {
        let track = SavedTrack(score: 8, status: 1, chapter: 2.5, volume: 3, started: Date(timeIntervalSince1970: 0))
        let row = LocalTrackingRow(id: "a", title: "=Blake, \"Mortimer\"", type: .bandeDessinee, track: track)
        let lines = LocalTrackingRow.csv([row]).components(separatedBy: "\r\n")
        #expect(lines.last == #""'=Blake, ""Mortimer""",bandeDessinee,reading,3,2.5,8,1970-01-01T00:00:00Z,"#)
    }
}
