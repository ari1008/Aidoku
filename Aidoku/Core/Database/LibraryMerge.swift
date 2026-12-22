import CoreData

/// Joins the copies of the same series, chapter or history that several devices or a backup bring.
///
/// Every device must keep the same copy: if each kept its own and removed the other, iCloud would remove both.
/// The name of the record in iCloud is the only thing that all devices agree on.
struct LibraryMerge {
    let context: NSManagedObjectContext
    /// The name of an object in iCloud, or nil as long as it was not sent.
    let recordName: (NSManagedObjectID) -> String?

    static let entities: Set<String> = [
        "Category", "Manga", "Chapter", "History", "MangaUpdate", "ReadingSession", "Track", "Vocab"
    ]

    /// - Returns: The entities that still have copies, to join once iCloud knows them all.
    @discardableResult
    func run(_ names: Set<String> = entities) -> Set<String> {
        var waiting: Set<String> = []
        func join<T: NSManagedObject>(_ name: String, key: (T) -> [AnyHashable?], into: (T, T) -> Void) {
            guard names.contains(name), !joinCopies(name, key: key, into: into) else { return }
            waiting.insert(name)
        }
        join("Category", key: { [$0.title] }, into: joinCategories)
        join("Manga", key: { [$0.sourceId, $0.id] }, into: joinManga)
        join("Chapter", key: { [$0.sourceId, $0.mangaId, $0.id] }, into: joinChapters)
        join("History", key: { [$0.sourceId, $0.mangaId, $0.chapterId] }, into: joinHistory)
        join("MangaUpdate", key: { [$0.sourceId, $0.mangaId, $0.chapterId] }, into: joinUpdates)
        join("ReadingSession", key: { (session: ReadingSessionObject) in
            // without its history, nothing tells what a session was about
            [session.history?.objectID ?? session.objectID, session.startDate]
        }, into: { _, _ in })
        join("Track", key: { (track: TrackObject) in
            [track.trackerId, track.id, track.sourceId, track.mangaId]
        }, into: { _, _ in })
        join("Vocab", key: { (word: VocabObject) in
            [word.sourceId, word.mangaId, word.chapterId, word.page, word.word, word.createdDate]
        }, into: { _, _ in })
        return waiting
    }

    /// - Returns: False if some copies have to wait.
    private func joinCopies<T: NSManagedObject>(_ name: String, key: (T) -> [AnyHashable?], into: (T, T) -> Void) -> Bool {
        let objects = (try? context.fetch(NSFetchRequest<T>(entityName: name))) ?? []
        var complete = true
        for copies in Dictionary(grouping: objects, by: key).values where copies.count > 1 {
            func join(_ others: [T], with kept: T) {
                for other in others {
                    into(kept, other)
                    context.delete(other)
                }
            }
            // no other device knows an object that was never saved
            let saved = copies.filter { !$0.isInserted }
            if let first = saved.first {
                join(copies.filter(\.isInserted), with: first)
            }
            guard saved.count > 1 else { continue }
            let named = saved.compactMap { object in recordName(object.objectID).map { ($0, object) } }.sorted { $0.0 < $1.0 }
            guard named.count == saved.count else {
                complete = false
                continue
            }
            join(named.dropFirst().map(\.1), with: named[0].1)
        }
        return complete
    }
}

// MARK: What the kept copy takes from the other
extension LibraryMerge {
    private func joinCategories(_ kept: CategoryObject, _ other: CategoryObject) {
        for case let item as LibraryMangaObject in other.libraryObjects ?? [] {
            item.categories = NSSet(set: (item.categories ?? []).adding(kept))
        }
    }

    private func joinManga(_ kept: MangaObject, _ other: MangaObject) {
        for case let chapter as ChapterObject in other.chapters ?? [] { chapter.manga = kept }
        if kept.fileInfo == nil { kept.fileInfo = other.fileInfo }
        guard let item = other.libraryObject else { return }
        if let keptItem = kept.libraryObject {
            Self.joinLibrary(keptItem, item)
            context.delete(item)
        } else {
            kept.libraryObject = item
        }
        // removing a series removes what still belongs to it
        other.libraryObject = nil
    }

    static func joinLibrary(_ kept: LibraryMangaObject, _ other: LibraryMangaObject) {
        kept.dateAdded = min(kept.dateAdded, other.dateAdded)
        kept.lastOpened = max(kept.lastOpened, other.lastOpened)
        kept.lastUpdated = max(kept.lastUpdated, other.lastUpdated)
        kept.lastUpdatedChapters = max(kept.lastUpdatedChapters, other.lastUpdatedChapters)
        kept.lastRead = [kept.lastRead, other.lastRead].compactMap { $0 }.max()
        kept.lastChapter = [kept.lastChapter, other.lastChapter].compactMap { $0 }.max()
        kept.categories = NSSet(set: (kept.categories as? Set<NSManagedObject> ?? []).union(other.categories as? Set<NSManagedObject> ?? []))
    }

    private func joinChapters(_ kept: ChapterObject, _ other: ChapterObject) {
        if kept.manga == nil { kept.manga = other.manga }
        if kept.history == nil { kept.history = other.history }
        if kept.fileInfo == nil { kept.fileInfo = other.fileInfo }
        if kept.mangaUpdate == nil { kept.mangaUpdate = other.mangaUpdate }
        other.mangaUpdate = nil
    }

    /// Keeps the furthest place, and the time read on every device.
    private func joinHistory(_ kept: HistoryObject, _ other: HistoryObject) {
        if (other.completed ? 1 : 0, other.progress) > (kept.completed ? 1 : 0, kept.progress) {
            kept.completed = other.completed
            kept.progress = other.progress
            kept.scrollPosition = other.scrollPosition
        }
        kept.total = max(kept.total, other.total)
        kept.dateRead = [kept.dateRead, other.dateRead].compactMap { $0 }.max()
        if kept.chapter == nil { kept.chapter = other.chapter }
        for case let session as ReadingSessionObject in other.sessions ?? [] { session.history = kept }
    }

    private func joinUpdates(_ kept: MangaUpdateObject, _ other: MangaUpdateObject) {
        kept.viewed = kept.viewed || other.viewed
        if kept.chapter == nil { kept.chapter = other.chapter }
    }
}
