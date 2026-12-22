@testable import Aidoku
import Foundation
import Testing

struct BackupFolderTests {
    @Test func preservesBothDevices() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let source = folder.appendingPathComponent("same.aib")
        for value in ["phone", "tablet"] {
            try Data(value.utf8).write(to: source)
            try BackupFolder.copy(source, to: folder)
        }
        let copies = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter {
            $0.lastPathComponent != source.lastPathComponent
        }
        #expect(copies.count == 2)
        let values = try copies.map { try String(contentsOf: $0, encoding: .utf8) }
        #expect(Set(values) == ["phone", "tablet"])
    }
}
