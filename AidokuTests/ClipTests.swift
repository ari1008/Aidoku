@testable import Aidoku
import Foundation
import Testing
import UIKit

struct ClipTests {
    private let series = MangaIdentifier(sourceKey: "s", mangaKey: "m")

    @Test func readsNotesOfEarlierVersions() throws {
        let old = #"[{"id":"6F1C1B3E-0B7C-4B7E-9C39-0A3C3B0B1C11","reference":"x","title":"T","excerpt":"e","comment":"c"}]"#
        let clip = try #require(ClipStore.decode(Data(old.utf8)).first)
        #expect(clip.excerpt == "e" && clip.series == nil && clip.image == nil)
    }

    @Test func hiddenSeries() {
        var clip = Clip(reference: "s/m", title: "T")
        clip.series = series
        #expect(!clip.isHidden(by: .init(), adultRule: true, shown: []))
        #expect(clip.isHidden(by: .init(series: [series]), adultRule: false, shown: []))
        // read from a source without being in the library: the rules do not know it
        clip.adult = true
        #expect(clip.isHidden(by: .init(), adultRule: true, shown: []))
        #expect(!clip.isHidden(by: .init(), adultRule: false, shown: []))
        #expect(!clip.isHidden(by: .init(), adultRule: true, shown: [series]))
    }

    @Test func search() {
        let clip = Clip(reference: "x", title: "La lande", excerpt: "Le vent", comment: "#mélancolie")
        #expect(clip.matches("") && clip.matches("melancolie") && clip.matches("VENT") && !clip.matches("mer"))
    }

    @Test func imageNameStaysInFolder() {
        var clip = Clip(reference: "x", title: "T")
        clip.image = "../../Aidoku.sqlite"
        #expect(ClipStore.imageFile(clip)?.deletingLastPathComponent().lastPathComponent == "Clips")
    }

    @Test func crop() {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: .init(width: 200, height: 4000), format: format).image { _ in }
        #expect(ClipStore.crop(image, to: .init(x: 0.5, y: 0.25, width: 0.5, height: 0.1)).size == .init(width: 100, height: 400))
        #expect(ClipStore.crop(image, to: .init(x: 0, y: 0, width: 1, height: 1)).size == .init(width: 80, height: 1600))
    }

    @Test func reminders() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
        let now = Date(timeIntervalSince1970: 1_797_970_000)
        let clips = (0..<3).map { Clip(reference: "x", title: "\($0)") }
        #expect(ClipReminder().plan(clips, after: now, calendar: calendar).isEmpty)

        let daily = ClipReminder(frequency: .daily, hour: 8, minute: 30)
        let plan = daily.plan(clips, after: now, calendar: calendar)
        #expect(plan.count == 14 && plan[0].date > now && daily.plan([], after: now, calendar: calendar).isEmpty)
        #expect(Set(plan.prefix(3).map(\.clip.id)).count == 3)
        #expect(plan.allSatisfy { calendar.component(.hour, from: $0.date) == 8 && calendar.component(.minute, from: $0.date) == 30 })
        // opening the app the next day keeps what was planned
        let later = daily.plan(clips, after: plan[0].date, calendar: calendar)
        #expect(later[0].date == plan[1].date && later[0].clip.id == plan[1].clip.id)

        let weekly = ClipReminder(frequency: .weekly, weekday: 1).plan(clips, after: now, calendar: calendar)
        #expect(weekly.count == 8 && weekly.allSatisfy { calendar.component(.weekday, from: $0.date) == 1 })
        #expect(Set(weekly.prefix(3).map(\.clip.id)).count == 3)
    }
}
