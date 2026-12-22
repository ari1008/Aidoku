import Foundation

actor ReadingFiles {
    static let shared = ReadingFiles()

    enum Direction { case backup, restore }

    func transfer(_ direction: Direction) throws -> Int {
        let documents = FileManager.default.documentDirectory
        return try BackupFolder.access { folder in
            let remote = folder.appendingPathComponent("Liseron", isDirectory: true)
            let localPath = documents.resolvingSymlinksInPath().standardizedFileURL.path + "/"
            let remotePath = remote.resolvingSymlinksInPath().standardizedFileURL.path + "/"
            guard !remotePath.hasPrefix(localPath), !localPath.hasPrefix(remotePath) else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            if direction == .backup {
                try Self.ensureDirectory(remote)
            } else {
                try Self.checkDirectory(remote)
            }
            let folders = [
                "Downloads": DownloadManager.directory,
                "Local": documents.appendingPathComponent("Local", isDirectory: true),
                "Books": documents.appendingPathComponent("Books", isDirectory: true)
            ]
            var count = 0
            for (name, local) in folders {
                let copy = remote.appendingPathComponent(name, isDirectory: true)
                let (input, output) = direction == .backup ? (local, copy) : (copy, local)
                guard FileManager.default.fileExists(atPath: input.path) else { continue }
                count += try Self.copyMissing(from: input, to: output)
            }
            return count
        }
    }

    private static func checkDirectory(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink == false else {
            throw CocoaError(.fileReadInvalidFileName)
        }
    }

    private static func ensureDirectory(_ url: URL) throws {
        let manager = FileManager.default
        if !manager.fileExists(atPath: url.path) {
            try manager.createDirectory(at: url, withIntermediateDirectories: false)
        }
        try checkDirectory(url)
    }

    /// - Parameter skip: Receives the error of each item that cannot be copied, and the copy goes on.
    ///   Without it, the first error ends the copy. A full disk always does.
    static func copyMissing(from source: URL, to destination: URL, depth: Int = 0, skip: ((Error) -> Void)? = nil) throws -> Int {
        guard depth < 32 else { throw CocoaError(.fileReadInvalidFileName) }
        try checkDirectory(source)
        try ensureDirectory(destination)
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        let children = try manager.contentsOfDirectory(at: source, includingPropertiesForKeys: Array(keys))
        var count = 0
        for item in children {
            try Task.checkCancellation()
            let name = item.lastPathComponent
            guard !name.hasPrefix(".tmp_"), name != ".DS_Store" else { continue }
            do {
                let values = try item.resourceValues(forKeys: keys)
                guard values.isSymbolicLink == false else { continue }
                let target = destination.appendingPathComponent(name, isDirectory: values.isDirectory == true)
                if values.isDirectory == true {
                    count += try copyMissing(from: item, to: target, depth: depth + 1, skip: skip)
                } else if values.isRegularFile == true, !manager.fileExists(atPath: target.path) {
                    try copyFile(item, to: target)
                    count += 1
                }
            } catch {
                guard let skip, !(error is CancellationError), (error as? CocoaError)?.code != .fileWriteOutOfSpace else { throw error }
                skip(error)
            }
        }
        return count
    }

    private static func copyFile(_ source: URL, to destination: URL) throws {
        var coordinationError: NSError?
        var fileError: Error?
        NSFileCoordinator().coordinate(
            readingItemAt: source, options: [], writingItemAt: destination, options: [], error: &coordinationError
        ) { input, output in
            let manager = FileManager.default
            let temporary = output.deletingLastPathComponent().appendingPathComponent(".tmp_" + UUID().uuidString)
            defer { try? manager.removeItem(at: temporary) }
            do {
                try manager.copyItem(at: input, to: temporary)
                try manager.moveItem(at: temporary, to: output)
            } catch {
                fileError = error
            }
        }
        if let error = coordinationError ?? fileError { throw error }
    }
}
