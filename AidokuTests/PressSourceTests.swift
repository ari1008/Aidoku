@testable import Aidoku
import AidokuRunner
import Foundation
import Testing

struct PressSourceTests {
    private let site = URL(string: "https://journal.example/")!

    @Test func findsTheFeedsOfASite() {
        let html = """
        <html><head>
        <link rel="alternate" type="application/rss+xml" title="À la une" href="/rss/une.xml">
        <link rel="alternate" type="application/atom+xml" href="https://journal.example/sport.atom">
        <link rel="alternate" type="application/rss+xml" title="Double" href="/rss/une.xml">
        <link rel="alternate" hreflang="en" href="/en">
        </head></html>
        """
        let channels = PressDiscovery.channels(in: Data(html.utf8), from: site)
        #expect(channels.map(\.title) == ["À la une", "sport.atom"])
        #expect(channels.first?.id == "https://journal.example/rss/une.xml")
    }

    @Test func acceptsAFeedAddress() {
        let feed = "<rss><channel><title>J</title><item><title>A</title><link>https://journal.example/a</link></item></channel></rss>"
        #expect(PressDiscovery.channels(in: Data(feed.utf8), from: site).map(\.url) == [site])
        #expect(PressDiscovery.url("journal.example")?.absoluteString == "https://journal.example")
        #expect(PressDiscovery.url("http://journal.example") == nil)
        #expect(PressDiscovery.url("journal") == nil)
    }

    @Test func keepsArticlesThatLeaveTheFeed() throws {
        func item(_ name: String, _ date: Double?) throws -> FeedItem {
            FeedItem(
                title: name, url: try #require(URL(string: "https://journal.example/" + name)), body: "",
                date: date.map { Date(timeIntervalSince1970: $0) }
            )
        }
        let first = PressArchive.merge([try item("a", 10), try item("b", nil)], into: [], now: Date(timeIntervalSince1970: 20))
        #expect(first.map(\.title) == ["b", "a"])
        let second = PressArchive.merge([try item("c", 30), try item("b", nil)], into: first, now: Date(timeIntervalSince1970: 40))
        #expect(second.map(\.title) == ["c", "b", "a"])
    }

    @Test func escapesMarkdown() throws {
        let link = try #require(URL(string: "https://journal.example/a_b"))
        let text = PressSourceRunner.markdown(title: "C#", body: "1 * 2\n\n# titre", link: link)
        #expect(text == "# C\\#\n\n1 \\* 2\n\n\\# titre\n\n[journal.example](https://journal.example/a_b)")
    }

    @Test func savedConfiguration() throws {
        let channels = [PressChannel(title: "Une", url: site)]
        let text = try PressSourceRunner.encode(channels)
        let config = CustomSourceConfig.press(.init(key: "press.j", name: "J", server: text))
        let source = try CustomSourceConfig(from: config.encode()).toSource()
        #expect(source.key == "press.j" && source.name == "J" && source.hasListings)
        #expect(PressSourceRunner.decode(text) == channels)
    }
}
