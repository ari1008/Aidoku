import Foundation

/// How a file dropped in the watched folder is filed in the local library.
struct VolumeName: Equatable {
    let series: String
    let title: String
    var volume: Float?
    var chapter: Float?
    /// The file is named after a date, as newspapers are.
    var dated = false

    /// - Parameter path: Path components relative to the watched folder, file name included.
    init?(path: [String]) {
        guard let file = path.last else { return nil }
        title = (file as NSString).deletingPathExtension
        let issue = Self.issue(title)
        let parsed = LocalFileNameParser.parseMangaSeries(from: title)
        if path.count > 1 {
            series = path[0]
        } else if let name = issue?.name, !name.isEmpty {
            series = name
        } else {
            series = parsed.isEmpty ? title : parsed
        }
        if let issue {
            chapter = issue.number
            dated = true
        } else {
            volume = LocalFileNameParser.getMangaVolumeNumber(from: title)
            chapter = LocalFileNameParser.getMangaChapterNumber(from: title)
        }
    }

    /// Newspapers are named after their date. The number is yymmdd, which sorts well and fits exactly in a Float.
    private static func issue(_ title: String) -> (name: String, number: Float)? {
        let patterns = [
            #"(?<!\d)(?:19|20)(?<y>\d{2})[-_. ]?(?<m>0[1-9]|1[0-2])[-_. ]?(?<d>0[1-9]|[12]\d|3[01])(?!\d)"#,
            #"(?<!\d)(?<d>0[1-9]|[12]\d|3[01])[-_. ](?<m>0[1-9]|1[0-2])[-_. ](?:19|20)(?<y>\d{2})(?!\d)"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
                  let whole = Range(match.range, in: title) else { continue }
            let digits = ["y", "m", "d"].compactMap { Range(match.range(withName: $0), in: title).map { String(title[$0]) } }
            guard let number = Float(digits.joined()) else { continue }
            let name = title[..<whole.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: " -_.,("))
            return (name, number)
        }
        return nil
    }
}

/// Imports the files that the person drops in a folder, usually in iCloud Drive. The folder is only ever read.
actor WatchedFolder {
    static let shared = WatchedFolder()
    static let nameKey = "WatchedFolder.name"
    private static let bookmarkKey = "WatchedFolder.bookmark"
    private static let doneKey = "WatchedFolder.done"
    static let supported: Set = ["cbz", "zip", "cbr", "pdf", "epub"]

    struct Report {
        var imported = 0
        /// Files that iCloud has not finished downloading, imported by a later scan.
        var waiting = 0
        var failed: [String] = []
    }

    private var scanning = false

    static func select(_ folder: URL) throws {
        guard folder.startAccessingSecurityScopedResource() else { throw CocoaError(.fileReadNoPermission) }
        defer { folder.stopAccessingSecurityScopedResource() }
        let defaults = UserDefaults.standard
        defaults.set(try folder.bookmarkData(options: .minimalBookmark), forKey: bookmarkKey)
        defaults.set(folder.lastPathComponent, forKey: nameKey)
    }

    static func disconnect() {
        for key in [bookmarkKey, nameKey, doneKey] { UserDefaults.standard.removeObject(forKey: key) }
    }

    /// Returns nil when no folder is set or when a scan is already running.
    func scan() async throws -> Report? {
        let defaults = UserDefaults.standard
        guard !scanning, let bookmark = defaults.data(forKey: Self.bookmarkKey) else { return nil }
        scanning = true
        defer { scanning = false }
        var stale = false
        let folder = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        guard folder.startAccessingSecurityScopedResource() else { throw CocoaError(.fileReadNoPermission) }
        defer { folder.stopAccessingSecurityScopedResource() }
        if stale { defaults.set(try folder.bookmarkData(options: .minimalBookmark), forKey: Self.bookmarkKey) }

        var report = Report()
        var done = Set(defaults.stringArray(forKey: Self.doneKey) ?? [])
        for (url, path) in try Self.files(in: folder) {
            guard Self.isDownloaded(url) else {
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                report.waiting += 1
                continue
            }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            let mark = path.joined(separator: "/") + "|\(size)"
            guard !done.contains(mark), let name = VolumeName(path: path) else { continue }
            do {
                try await Self.add(url, as: name)
                report.imported += 1
                done.insert(mark)
                defaults.set(Array(done), forKey: Self.doneKey)
            } catch {
                LogManager.logger.error("Failed to import a file from the watched folder: \(error)")
                report.failed.append(name.title)
            }
        }
        return report
    }

    /// Supported files with their path relative to the folder. Files still in iCloud can appear as `.name.icloud`.
    static func files(in folder: URL) throws -> [(URL, [String])] {
        guard let walker = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .ubiquitousItemDownloadingStatusKey]
        ) else { throw CocoaError(.fileReadUnknown) }
        let depth = folder.resolvingSymlinksInPath().pathComponents.count
        var result: [(URL, [String])] = []
        for case let url as URL in walker {
            var path = Array(url.resolvingSymlinksInPath().pathComponents.dropFirst(depth))
            guard var name = path.last else { continue }
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                name = String(name.dropFirst().dropLast(7))
                path[path.count - 1] = name
            }
            guard !name.hasPrefix("."), supported.contains((name as NSString).pathExtension.lowercased()) else { continue }
            result.append((url, path))
        }
        return result.sorted { $0.1.joined(separator: "/").localizedStandardCompare($1.1.joined(separator: "/")) == .orderedAscending }
    }

    private static func isDownloaded(_ url: URL) -> Bool {
        guard url.pathExtension != "icloud" else { return false }
        let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
        return status == nil || status == .current
    }

    private static func add(_ url: URL, as name: VolumeName) async throws {
        switch url.pathExtension.lowercased() {
            case "epub": try Bookshelf.insert(EpubFiles.add(url))
            case "cbz", "zip": try await LocalFileManager.shared.file(url, as: name)
            default: try await VolumeConverter.shared.convert(url, as: name)
        }
    }
}

extension LocalFileManager {
    /// Adds an archive to its series, created on the first volume.
    func file(_ archive: URL, as name: VolumeName) async throws {
        let id = name.series.normalized
        let exists = await LocalFileDataManager.shared.hasSeries(id: id)
        try await uploadFile(
            from: archive, mangaId: exists ? id : nil, mangaName: name.series, chapterName: name.title,
            volume: name.volume, chapter: name.chapter
        )
        if name.dated { try SeriesTypes.markPress(MangaIdentifier(sourceKey: LocalSourceRunner.sourceKey, mangaKey: id)) }
        await shelve(id)
    }

    /// Shows an imported series in the library. Only the local source can open it, so that comes first.
    func shelve(_ id: String) async {
        if await SourceManager.shared.source(for: LocalSourceRunner.sourceKey) == nil {
            await SourceManager.shared.createCustomSource(.local)
        }
        let known = await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.hasLibraryManga(mangaId: .init(sourceKey: LocalSourceRunner.sourceKey, mangaKey: id), context: context)
        }
        if known {
            NotificationCenter.default.post(name: .updateLibrary, object: nil)
        } else if let series = await LocalFileDataManager.shared.fetchLocalSeries(id: id) {
            await MangaManager.shared.addToLibrary(
                manga: series, chapters: LocalFileDataManager.shared.fetchChapters(mangaId: id)
            )
        }
    }
}
