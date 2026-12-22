@testable import Aidoku
import Foundation
import Testing

struct CatalogueTests {
    @Test func upc() {
        #expect(CatalogueSearch.upc("0036000291452") == "036000291452")
        #expect(CatalogueSearch.upc("036000291453") == nil)
        #expect(CatalogueSearch.upc("1929979004002") == nil)
    }

    @Test func independentRecords() throws {
        let xml = """
        <records>
        <recordData><datafield tag="461"><subfield code="t">A</subfield></datafield></recordData>
        <recordData><datafield tag="200"><subfield code="a">B</subfield></datafield></recordData>
        </records>
        """
        #expect(try CatalogueRecords().read(Data(xml.utf8)) == ["A", "B"])
    }
}
