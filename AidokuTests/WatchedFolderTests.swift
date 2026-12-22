@testable import Aidoku
import Foundation
import Testing

struct WatchedFolderTests {
    @Test func subfolderNamesTheSeries() throws {
        let name = try #require(VolumeName(path: ["Thorgal", "Integrale", "Tome 03.cbz"]))
        #expect(name.series == "Thorgal")
        #expect(name.title == "Tome 03")
    }

    @Test func comicVolumes() throws {
        let name = try #require(VolumeName(path: ["Lanfeust de Troy Tome 3.cbr"]))
        #expect(name.series == "Lanfeust de Troy")
        #expect(name.volume == 3)
        #expect(!name.dated)
    }

    @Test(arguments: ["Le Monde 2026-12-22.pdf", "Le Monde - 22.12.2026.pdf", "Le Monde_20261222.pdf"])
    func newspapers(file: String) throws {
        let name = try #require(VolumeName(path: [file]))
        #expect(name.series == "Le Monde")
        #expect(name.chapter == 261_222)
        #expect(name.volume == nil)
        #expect(name.dated)
    }

    @Test func plainTitle() throws {
        #expect(try #require(VolumeName(path: ["Persepolis.pdf"])).series == "Persepolis")
    }

    @Test func listsSupportedFiles() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        try manager.createDirectory(at: root.appendingPathComponent("Blacksad"), withIntermediateDirectories: true)
        for file in ["Blacksad/T1.cbz", ".b.pdf.icloud", "notes.txt", ".DS_Store"] {
            try Data([1]).write(to: root.appendingPathComponent(file))
        }
        let paths = try WatchedFolder.files(in: root).map(\.1)
        #expect(paths == [["b.pdf"], ["Blacksad", "T1.cbz"]])
    }
}
