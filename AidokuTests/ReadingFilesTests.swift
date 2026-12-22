@testable import Aidoku
import Foundation
import Testing

struct ReadingFilesTests {
    @Test func copiesOnlyMissingFiles() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let local = root.appendingPathComponent("Local")
        let remote = root.appendingPathComponent("Cloud")
        try manager.createDirectory(at: local, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let book = local.appendingPathComponent("volume.cbz")
        let copy = remote.appendingPathComponent("volume.cbz")
        try Data([1]).write(to: book)
        try Data([2]).write(to: local.appendingPathComponent(".tmp_unfinished"))
        try manager.createSymbolicLink(at: local.appendingPathComponent("shortcut"), withDestinationURL: book)
        let copied = try ReadingFiles.copyMissing(from: local, to: remote)
        #expect(copied == 1)
        try Data([3]).write(to: book)
        let second = try ReadingFiles.copyMissing(from: local, to: remote)
        #expect(second == 0)
        #expect(try Data(contentsOf: copy) == Data([1]))
        let linked = root.appendingPathComponent("link")
        try manager.createSymbolicLink(at: linked, withDestinationURL: remote)
        #expect(throws: (any Error).self) {
            _ = try ReadingFiles.copyMissing(from: local, to: linked)
        }
    }
}
