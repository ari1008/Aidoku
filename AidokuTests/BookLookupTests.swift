@testable import Aidoku
import Foundation
import Testing

struct BookLookupTests {
    @Test(arguments: ["9780306406157", "9791090636071"])
    func acceptsBooks(_ isbn: String) {
        #expect(BookLookup.isValidISBN(isbn))
    }

    @Test(arguments: ["", "978030640615", "9780306406158", "1929979004002", "978030640615７"])
    func rejectsNonBooks(_ value: String) {
        #expect(!BookLookup.isValidISBN(value))
    }

    @Test func removesVolumeSuffix() {
        #expect(BookLookup.cleanTitle("One Piece, tome 1 : Romance Dawn") == "One Piece")
        #expect(BookLookup.cleanTitle("Kaiju No. 8, Vol. 12") == "Kaiju No. 8")
        #expect(BookLookup.cleanTitle("Naruto 01") == "Naruto")
    }

    @Test func prefersSeriesToVolume() {
        let volume = #"<datafield tag="200"><subfield code="a">Romance Dawn</subfield></datafield>"#
        let series = #"<datafield tag="461"><subfield code="t">One Piece</subfield></datafield>"#
        let number = #"<subfield code="v">1</subfield>"#
        func title(_ extra: String, _ suffix: String = "") -> String? {
            let xml = """
            <record xmlns="urn:marc">
            \(volume)
            <datafield tag="225"><subfield code="a">Collection</subfield>\(extra)</datafield>
            \(suffix)
            </record>
            """
            return UnimarcTitleParser().seriesTitle(from: Data(xml.utf8))
        }
        #expect(title("") == "Romance Dawn")
        #expect(title(number) == "Collection")
        #expect(title(number, series) == "One Piece")
    }
}
