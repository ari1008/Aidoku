@testable import Aidoku
import Foundation
import Testing

struct SyndicationTests {
    @Test func catalogAndFeed() throws {
        let base = try #require(URL(string: "https://example.org/books/"))
        let atom = """
        <feed><entry><title>A</title><link type="application/epub+zip"
          rel="http://opds-spec.org/acquisition" href="a.epub"/></entry></feed>
        """
        let book = try #require(Syndication(base: base, catalogue: true).parse(Data(atom.utf8)).first)
        #expect(book.acquisition)
        #expect(book.id == "https://example.org/books/a.epub")
        let rss = """
        <rss><channel><item><title>A</title><link>/a</link><description><![CDATA[<b>test</b>]]></description></item>
        <item><title>B</title><link>file:///tmp/x</link></item></channel></rss>
        """
        let items = try Syndication(base: base, catalogue: false).parse(Data(rss.utf8))
        #expect(items.count == 1)
        #expect(items.first?.body == "test")
    }
}
