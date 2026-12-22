@testable import Aidoku
import Foundation
import Testing

struct AidokuImportTests {
    @Test func copiesChaptersAndFindsTheLatestBackup() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let aidoku = root.appendingPathComponent("Aidoku")
        let documents = root.appendingPathComponent("Liseron")
        let chapter = aidoku.appendingPathComponent("Downloads/source/series/1")
        let backups = aidoku.appendingPathComponent("Backups")
        for folder in [chapter, backups, documents] { try manager.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data("page".utf8).write(to: chapter.appendingPathComponent("001.png"))
        for (name, date) in [("new", 2000 as Double), ("old", 1000 as Double)] {
            let backup = Backup(sourceLists: ["https://example.org/index.json"], date: Date(timeIntervalSince1970: date), name: name)
            try PropertyListEncoder().encode(backup).write(to: backups.appendingPathComponent(name + ".aib"))
        }
        try Data("broken".utf8).write(to: backups.appendingPathComponent("zzz.aib"))

        let contents = try AidokuImport.read(aidoku, documents: documents, temporary: root)
        #expect(contents.files == 1)
        #expect(contents.date == Date(timeIntervalSince1970: 2000))
        #expect(Backup.load(from: try #require(contents.backup))?.name == "new")
        #expect(manager.fileExists(atPath: documents.appendingPathComponent("Downloads/source/series/1/001.png").path))
        #expect(manager.fileExists(atPath: chapter.appendingPathComponent("001.png").path))

        // a second pass has nothing left to copy, and one folder can be given alone
        #expect(try AidokuImport.read(aidoku.appendingPathComponent("Downloads"), documents: documents, temporary: root).files == 0)
        #expect(throws: (any Error).self) { try AidokuImport.read(chapter, documents: documents, temporary: root) }
        #expect(throws: (any Error).self) { try AidokuImport.read(documents, documents: documents, temporary: root) }
    }
}
