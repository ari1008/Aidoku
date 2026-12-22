import Foundation

/// Brings the library of the original Aidoku app. Its folder, seen in the Files app, is only ever read.
actor AidokuImport {
    static let shared = AidokuImport()

    struct Contents {
        /// A copy of the latest backup, as the folder is out of reach once the picker's access ends.
        var backup: URL?
        var date: Date?
        var files = 0
    }

    /// Copies the chapters missing here, and finds the latest backup.
    /// - Parameter folder: Aidoku's folder, or one of the folders it contains.
    func read(_ folder: URL) throws -> Contents {
        guard folder.startAccessingSecurityScopedResource() else { throw CocoaError(.fileReadNoPermission) }
        defer { folder.stopAccessingSecurityScopedResource() }
        return try Self.read(folder, documents: FileManager.default.documentDirectory, temporary: FileManager.default.temporaryDirectory)
    }

    static func read(_ folder: URL, documents: URL, temporary: URL) throws -> Contents {
        let own = documents.resolvingSymlinksInPath().path
        guard !(folder.resolvingSymlinksInPath().path + "/").hasPrefix(own + "/") else { throw CocoaError(.fileReadInvalidFileName) }
        func find(_ name: String) -> URL? {
            let url = folder.lastPathComponent == name ? folder : folder.appendingPathComponent(name, isDirectory: true)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        var contents = Contents()
        var found = false
        for name in ["Downloads", "Local"] {
            guard let source = find(name) else { continue }
            found = true
            contents.files += try ReadingFiles.copyMissing(
                from: source, to: documents.appendingPathComponent(name, isDirectory: true)
            )
        }
        if let backups = find("Backups") {
            found = true
            if let latest = latestBackup(in: backups) {
                let copy = temporary.appendingPathComponent("aidoku-" + UUID().uuidString).appendingPathExtension(latest.url.pathExtension)
                try FileManager.default.copyItem(at: latest.url, to: copy)
                contents.backup = copy
                contents.date = latest.date
            }
        }
        guard found else { throw CocoaError(.fileNoSuchFile) }
        return contents
    }

    private static func latestBackup(in folder: URL) -> (url: URL, date: Date)? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { ["aib", "json"].contains($0.pathExtension.lowercased()) }
            .compactMap { url in Backup.load(from: url).map { (url, $0.date) } }
            .max { $0.1 < $1.1 }
    }
}
