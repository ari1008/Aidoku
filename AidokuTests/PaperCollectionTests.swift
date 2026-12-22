@testable import Aidoku
import Foundation
import Testing

struct PaperCollectionTests {
    @Test func roundTripAndGaps() throws {
        var books = PaperCollection()
        let first = PaperVolume(isbn: "9780306406157", series: "A", number: 2)
        try books.save(first)
        try books.save(first)
        try books.save(.init(isbn: "9791090636071", series: "A", number: 5))
        #expect(books.missing(in: "A") == [3, 4])
        let data = try JSONEncoder().encode(books)
        var imported = PaperCollection()
        try imported.merge(data)
        try imported.merge(data)
        #expect(imported == books)
        #expect(throws: CocoaError.self) {
            try imported.save(.init(isbn: "bad", series: "A", number: -1))
        }
    }

    @Test func bnfNumber() {
        let xml = """
        <record><datafield tag="461"><subfield code="t">Series</subfield>
        <subfield code="v">Tome 14</subfield></datafield></record>
        """
        let parser = UnimarcTitleParser()
        #expect(parser.seriesTitle(from: Data(xml.utf8)) == "Series")
        #expect(parser.number == 14)
    }
}
