import Foundation

enum BackupFolder {
    static let bookmarkKey = "BackupFolder.bookmark"
    static let statusKey = "BackupFolder.status"
    static let nameKey = "BackupFolder.name"

    static func select(_ folder: URL) throws {
        guard folder.startAccessingSecurityScopedResource() else { throw CocoaError(.fileWriteNoPermission) }
        defer { folder.stopAccessingSecurityScopedResource() }
        let bookmark = try folder.bookmarkData(options: .minimalBookmark)
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        UserDefaults.standard.set(folder.lastPathComponent, forKey: nameKey)
        UserDefaults.standard.removeObject(forKey: statusKey)
    }

    static func disconnect() {
        for key in [bookmarkKey, statusKey, nameKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    static func access<T>(_ action: (URL) throws -> T) throws -> T {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else { throw CocoaError(.fileNoSuchFile) }
        var stale = false
        let folder = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        guard !stale, folder.startAccessingSecurityScopedResource() else { throw CocoaError(.fileWriteNoPermission) }
        defer { folder.stopAccessingSecurityScopedResource() }
        return try action(folder)
    }

    static func mirror(_ local: URL) {
        let defaults = UserDefaults.standard
        guard defaults.data(forKey: bookmarkKey) != nil else { return }
        do {
            try access { try copy(local, to: $0) }
            defaults.set(Date.now.timeIntervalSince1970, forKey: statusKey)
        } catch {
            defaults.set(Double(-1), forKey: statusKey)
        }
    }

    static func copy(_ local: URL, to folder: URL) throws {
        let filename = local.deletingPathExtension().lastPathComponent + "-" + UUID().uuidString + ".aib"
        let target = folder.appendingPathComponent(filename)
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(writingItemAt: target, options: [], error: &coordinationError) { url in
            do {
                try FileManager.default.copyItem(at: local, to: url)
            } catch {
                copyError = error
            }
        }
        if let error = coordinationError ?? copyError { throw error }
    }
}
