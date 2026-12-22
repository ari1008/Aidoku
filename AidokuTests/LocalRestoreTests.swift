@testable import Aidoku
import Foundation
import Testing

struct LocalRestoreTests {
    @Test func filesFindTheirChapter() {
        let files = ["Tome 1.cbz", "Tome 2.cbz", "Été.zip", "Inconnu.cbz"].map { URL(fileURLWithPath: "/Local/Série/" + $0) }
        // no title: the chapter already has its file
        let titles = ["Tome 2", nil, "Tome 1", "Tome 1", "E\u{301}te\u{301}"]
        let matches = LocalFileDataManager.matchFiles(files, withTitles: titles)
        #expect(matches[0]?.lastPathComponent == "Tome 2.cbz" && matches[2]?.lastPathComponent == "Tome 1.cbz")
        #expect(matches[4]?.lastPathComponent == "Été.zip")
        #expect(matches[1] == nil && matches[3] == nil)
    }
}
