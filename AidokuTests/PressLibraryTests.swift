@testable import Aidoku
import Foundation
import Testing

struct PressLibraryTests {
    private func item(_ name: String, body: String = "", date: Date? = nil) throws -> FeedItem {
        FeedItem(title: name, url: try #require(URL(string: "https://example.org/\(name)")), body: body, date: date)
    }

    @Test func mergeKeepsReadState() throws {
        let feed = UUID()
        var library = PressLibrary()
        library.merge([try item("a")], into: feed)
        library.update("https://example.org/a") { $0.read = true; $0.page = "text" }
        library.merge([try item("a", body: "new"), try item("b")], into: feed)
        #expect(library.articles.count == 2)
        let first = try #require(library.articles.first { $0.item.title == "a" })
        #expect(first.read && first.text == "text" && first.item.body == "new")
        #expect(library.matching("", unread: true).map(\.item.title) == ["b"])
    }

    @Test func dropsOldestArticles() throws {
        let feed = UUID()
        var library = PressLibrary()
        let items = try (0...PressLibrary.limit).map { try item(String($0), date: Date(timeIntervalSince1970: Double($0))) }
        library.merge(items, into: feed)
        #expect(library.articles.count == PressLibrary.limit)
        #expect(!library.articles.contains { $0.item.title == "0" })
    }

    @Test func searchIgnoresAccentsAndOrder() throws {
        var library = PressLibrary()
        library.merge([try item("x", body: "La forêt d'Orléans")], into: UUID())
        #expect(library.matching("ORLEANS foret").count == 1)
        #expect(library.matching("foret Paris").isEmpty)
    }

    @Test func removingAFeedRemovesItsArticles() throws {
        let feed = PressFeed(title: "A", address: "https://example.org")
        var library = PressLibrary()
        library.feeds = [feed]
        library.merge([try item("a")], into: feed.id)
        library.remove(feed.id)
        #expect(library.feeds.isEmpty && library.articles.isEmpty)
    }

    @Test func pageText() {
        #expect(PressLibrary.mainText("<p>menu</p><article><p>One</p><p>Two</p></article>") == "One\n\nTwo")
        #expect(PressLibrary.mainText("<p>menu</p>") == nil)
    }

    @Test func datesAndMediaTitles() throws {
        let base = try #require(URL(string: "https://example.org/"))
        let rss = """
        <rss xmlns:media="http://search.yahoo.com/mrss/"><channel><item><title>A</title><link>/a</link>
        <pubDate>Tue, 22 Dec 2026 14:52:37 +0000</pubDate><media:title>photo</media:title></item></channel></rss>
        """
        let article = try #require(Syndication(base: base, catalogue: false).parse(Data(rss.utf8)).first)
        #expect(article.title == "A")
        #expect(article.date == Date(timeIntervalSince1970: 1_797_951_157))
        #expect(Syndication.date("2026-12-22T14:52:37Z") == article.date)
        #expect(Syndication.date("Tue, 22 Dec 2026 14:52:37 GMT") == article.date)
    }

    @Test func countsEachArticleOnce() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let date = Date(timeIntervalSince1970: 1_767_225_600)
        let id = "https://example.org/a"
        var library = PressLibrary()
        library.merge([try item("a")], into: UUID())
        library.open(id, now: date, calendar: calendar)
        library.update(id) { $0.read = false }
        library.open(id, now: date, calendar: calendar)
        #expect(library.openedByYear == [2026: 1])
        #expect(library.articles.first?.read == true)
        let copy = try JSONDecoder().decode(PressLibrary.self, from: JSONEncoder().encode(library))
        #expect(copy.openedByYear == [2026: 1])
        let old = Data(#"{"feeds": [], "searches": [], "articles": []}"#.utf8)
        #expect(try JSONDecoder().decode(PressLibrary.self, from: old).openedByYear == nil)
    }
}
