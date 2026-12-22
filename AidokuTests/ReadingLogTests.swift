@testable import Aidoku
import Foundation
import Testing

struct ReadingLogTests {
    @Test func yearBounds() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let year = try #require(ReadingLog.interval(of: 2026, calendar: calendar))
        #expect(year.start == Date(timeIntervalSince1970: 1_767_225_600))
        #expect(year.duration == 365 * 86400)
    }

    @Test func safeCSV() throws {
        let row = ReadingLog(title: "=A\"B", type: .comic, number: 2, date: Date(), paper: true)
        #expect(ReadingLog.csv([row]).contains("\"'=A\"\"B\""))
        #expect(ReadingLog.year(1990, in: [row]).isEmpty)
        let payload = try JSONEncoder().encode(Scrobble(issueID: 1, dateRead: "date", rating: 5))
        #expect(String(decoding: payload, as: UTF8.self).contains("issue_id"))
    }
}
