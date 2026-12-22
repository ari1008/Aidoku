import Foundation

/// Brings the library of the original Aidoku app. Its folder, seen in the Files app, is only ever read.
actor AidokuImport {
    static let shared = AidokuImport()

    struct Contents {
        /// A copy of the latest backup, as the folder is out of reach once the picker's access ends.
        var backup: URL?
        var date: Date?
        /// False for a single backup file, which never holds the downloaded chapters.
        var hasFolder = false
        var files = 0
        /// Files left out, and the reason of the first one.
        var skipped = 0
        var reason: String?
    }

    enum Failure: LocalizedError {
        case ownFolder
        case notAidoku(String)
        case unreadable(folder: String, reason: String)
        case notBackup(String)

        var errorDescription: String? {
            switch self {
                case .ownFolder: NSLocalizedString("AIDOKU_OWN_FOLDER")
                case let .notAidoku(name): String(format: NSLocalizedString("AIDOKU_WRONG_FOLDER_%@"), name)
                case let .unreadable(name, reason): String(format: NSLocalizedString("AIDOKU_UNREADABLE_%@_%@"), name, reason)
                case let .notBackup(name): String(format: NSLocalizedString("AIDOKU_WRONG_FILE_%@"), name)
            }
        }
    }

    /// Finds the latest backup, then copies the chapters missing here.
    /// - Parameter folder: Aidoku's folder, or one of the folders it contains.
    func read(_ folder: URL) throws -> Contents {
        // a refusal is not final: the folder may be readable without it, and reading reports the real error
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        return try Self.read(
            folder,
            documents: FileManager.default.documentDirectory,
            downloads: DownloadManager.directory,
            temporary: FileManager.default.temporaryDirectory
        )
    }

    static func read(_ folder: URL, documents: URL, downloads: URL, temporary: URL) throws -> Contents {
        let own = documents.resolvingSymlinksInPath().path
        guard !(folder.resolvingSymlinksInPath().path + "/").hasPrefix(own + "/") else { throw Failure.ownFolder }
        let title = FileManager.default.displayName(atPath: folder.path)
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        } catch {
            throw Failure.unreadable(folder: title, reason: describe(error))
        }
        func find(_ name: String) -> URL? {
            let url = folder.lastPathComponent == name ? folder : folder.appendingPathComponent(name, isDirectory: true)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        let backups = find("Backups")
        let chapters = ["Downloads", "Local"].compactMap { name in find(name).map { (name, $0) } }
        guard backups != nil || !chapters.isEmpty else { throw Failure.notAidoku(title) }

        // the backup comes first, so that a chapter that cannot be copied never costs the library
        var contents = Contents(hasFolder: true)
        if let latest = backups.flatMap(latestBackup) {
            contents.backup = try copy(latest.url, to: temporary)
            contents.date = latest.date
        }
        for (name, source) in chapters {
            func skip(_ error: Error) {
                contents.skipped += 1
                contents.reason = contents.reason ?? describe(error)
            }
            do {
                contents.files += try ReadingFiles.copyMissing(
                    from: source,
                    to: name == "Downloads" ? downloads : documents.appendingPathComponent(name, isDirectory: true),
                    skip: skip
                )
            } catch {
                skip(error)
            }
        }
        return contents
    }

    /// Reads a single backup, already copied by the document picker.
    static func readBackup(_ file: URL, temporary: URL = FileManager.default.temporaryDirectory) throws -> Contents {
        guard let backup = Backup.load(from: file) else { throw Failure.notBackup(file.lastPathComponent) }
        return Contents(backup: try copy(file, to: temporary), date: backup.date)
    }

    private static func copy(_ backup: URL, to folder: URL) throws -> URL {
        let copy = folder.appendingPathComponent("aidoku-" + UUID().uuidString).appendingPathExtension(backup.pathExtension)
        try FileManager.default.copyItem(at: backup, to: copy)
        return copy
    }

    private static func describe(_ error: Error) -> String {
        let error = error as NSError
        return "\(error.localizedDescription) (\(error.domain) \(error.code))"
    }

    private static func latestBackup(in folder: URL) -> (url: URL, date: Date)? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { ["aib", "json"].contains($0.pathExtension.lowercased()) }
            .compactMap { url in Backup.load(from: url).map { (url, $0.date) } }
            .max { $0.1 < $1.1 }
    }
}
