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

        let downloads = documents.appendingPathComponent("Downloads")
        let contents = try AidokuImport.read(aidoku, documents: documents, downloads: downloads, temporary: root)
        #expect(contents.files == 1)
        #expect(contents.date == Date(timeIntervalSince1970: 2000))
        #expect(Backup.load(from: try #require(contents.backup))?.name == "new")
        #expect(manager.fileExists(atPath: documents.appendingPathComponent("Downloads/source/series/1/001.png").path))
        #expect(manager.fileExists(atPath: chapter.appendingPathComponent("001.png").path))

        // a second pass has nothing left to copy, and one folder can be given alone
        #expect(try AidokuImport.read(
            aidoku.appendingPathComponent("Downloads"), documents: documents, downloads: downloads, temporary: root
        ).files == 0)
        #expect(throws: (any Error).self) { try AidokuImport.read(chapter, documents: documents, downloads: downloads, temporary: root) }
        #expect(throws: (any Error).self) { try AidokuImport.read(documents, documents: documents, downloads: downloads, temporary: root) }
    }

    @Test func keepsTheBackupWhenChaptersCannotBeCopied() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let aidoku = root.appendingPathComponent("Aidoku")
        let documents = root.appendingPathComponent("Liseron")
        let locked = aidoku.appendingPathComponent("Downloads/source/locked.png")
        let backups = aidoku.appendingPathComponent("Backups")
        defer {
            try? manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path)
            try? manager.removeItem(at: root)
        }
        for folder in [locked.deletingLastPathComponent(), backups, documents] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        for name in ["locked.png", "page.png"] {
            try Data("page".utf8).write(to: locked.deletingLastPathComponent().appendingPathComponent(name))
        }
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        let file = backups.appendingPathComponent("backup.aib")
        try PropertyListEncoder().encode(Backup(date: Date(timeIntervalSince1970: 1000), name: "kept")).write(to: file)

        let downloads = documents.appendingPathComponent("Downloads")
        let contents = try AidokuImport.read(aidoku, documents: documents, downloads: downloads, temporary: root)
        #expect(contents.files == 1)
        #expect(contents.skipped == 1)
        #expect(contents.reason != nil)
        #expect(Backup.load(from: try #require(contents.backup))?.name == "kept")
        #expect(try AidokuImport.readBackup(file, temporary: root).date == Date(timeIntervalSince1970: 1000))
        #expect(throws: AidokuImport.Failure.self) { try AidokuImport.readBackup(locked, temporary: root) }
        #expect(throws: AidokuImport.Failure.self) { try AidokuImport.read(root, documents: documents, downloads: downloads, temporary: root) }
    }

    @Test func namesTheSourcesABackupNeeds() throws {
        let json = """
        {"date": 0, "history": [
            {"dateRead": 0, "sourceId": "fr.example", "chapterId": "1", "mangaId": "a", "completed": false},
            {"dateRead": 0, "sourceId": "local", "chapterId": "1", "mangaId": "b", "completed": false},
            {"dateRead": 0, "sourceId": "press.example", "chapterId": "1", "mangaId": "c", "completed": false}
        ]}
        """
        let backup = try JSONDecoder().decode(Backup.self, from: Data(json.utf8))
        #expect(backup.externalSourceKeys == ["fr.example"])
    }

    @Test func namesOnlyOrdinarySources() throws {
        func manga(_ source: String, nsfw: Int) -> String {
            #"{"id": "1", "sourceId": "\#(source)", "title": "t", "status": 0, "nsfw": \#(nsfw), "viewer": 0}"#
        }
        let json = #"{"date": 0, "manga": [\#(manga("test.plain", nsfw: 0)), \#(manga("test.adult", nsfw: 2))]}"#
        let backup = try JSONDecoder().decode(Backup.self, from: Data(json.utf8))
        // nothing tells what the last one holds
        #expect(backup.presentable(["test.plain", "test.adult", "test.unknown"]) == ["test.plain"])
    }

    @Test func movesDownloadsOutOfTheDocuments() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let documents = root.appendingPathComponent("Documents"), support = root.appendingPathComponent("Support")
        func write(_ text: String, _ path: String) throws {
            let file = documents.appendingPathComponent(path)
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        func text(_ path: String) -> String? { try? String(contentsOf: support.appendingPathComponent(path), encoding: .utf8) }

        try write("one", "Downloads/source/series/chapter/001.png")
        let folder = manager.privateDirectory("Downloads", from: documents, to: support)
        #expect(folder.path == support.appendingPathComponent("Downloads").path)
        #expect(text("Downloads/source/series/chapter/001.png") == "one")
        #expect(!documents.appendingPathComponent("Downloads").exists)

        // files put back by hand join the others, and never replace one
        try write("two", "Downloads/source/series/other/001.png")
        try write("changed", "Downloads/source/series/chapter/001.png")
        _ = manager.privateDirectory("Downloads", from: documents, to: support)
        #expect(text("Downloads/source/series/other/001.png") == "two")
        #expect(text("Downloads/source/series/chapter/001.png") == "one")
        #expect(documents.appendingPathComponent("Downloads/source/series/chapter/001.png").exists)
    }
}
