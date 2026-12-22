@testable import Aidoku
import CoreData
import Testing

/// Two devices are two stores that hold the same records, in a different order.
@MainActor
struct LibraryMergeTests {
    private static let model: NSManagedObjectModel? = Bundle(for: MangaObject.self)
        .url(forResource: "Aidoku", withExtension: "momd").flatMap(NSManagedObjectModel.init)

    private func makeDevice() throws -> NSManagedObjectContext {
        let container = NSPersistentContainer(name: "Aidoku", managedObjectModel: try #require(Self.model))
        // the model has a derived attribute, which only this kind of store can hold
        let store = NSPersistentStoreDescription(
            url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("sqlite")
        )
        container.persistentStoreDescriptions = [store]
        container.loadPersistentStores { _, error in #expect(error == nil) }
        return container.newBackgroundContext()
    }

    private func make<T: NSManagedObject>(_ name: String, in context: NSManagedObjectContext) -> T? {
        NSEntityDescription.insertNewObject(forEntityName: name, into: context) as? T
    }

    private func all<T: NSManagedObject>(_ name: String, in context: NSManagedObjectContext) throws -> [T] {
        try context.fetch(NSFetchRequest<T>(entityName: name))
    }

    /// A series with one chapter, read to a page. `device` names its records.
    private func addSeries(
        device: String, page: Int16, completed: Bool = false, added: TimeInterval, in context: NSManagedObjectContext
    ) throws {
        let manga: MangaObject = try #require(make("Manga", in: context))
        (manga.sourceId, manga.id, manga.title) = ("source", "series", device)
        let item: LibraryMangaObject = try #require(make("LibraryManga", in: context))
        item.manga = manga
        item.dateAdded = Date(timeIntervalSince1970: added)
        let category: CategoryObject = try #require(make("Category", in: context))
        category.title = "Common"
        item.categories = [category]
        let history: HistoryObject = try #require(make("History", in: context))
        (history.sourceId, history.mangaId, history.chapterId) = ("source", "series", "1")
        (history.progress, history.completed, history.dateRead) = (page, completed, Date(timeIntervalSince1970: added))
        let session: ReadingSessionObject = try #require(make("ReadingSession", in: context))
        session.startDate = Date(timeIntervalSince1970: added)
        session.history = history
        let chapter: ChapterObject = try #require(make("Chapter", in: context))
        (chapter.sourceId, chapter.mangaId, chapter.id, chapter.title) = ("source", "series", "1", device)
        (chapter.manga, chapter.history) = (manga, history)
    }

    private func check(_ context: NSManagedObjectContext, page: Int16, completed: Bool = false) throws -> String {
        let series: [MangaObject] = try all("Manga", in: context), items: [LibraryMangaObject] = try all("LibraryManga", in: context)
        let chapters: [ChapterObject] = try all("Chapter", in: context), read: [HistoryObject] = try all("History", in: context)
        let categories: [CategoryObject] = try all("Category", in: context)
        let counts = [series.count, items.count, chapters.count, read.count, categories.count]
        #expect(counts == [1, 1, 1, 1, 1])
        let manga = try #require(series.first), history = try #require(read.first)
        #expect(manga.libraryObject == items.first)
        #expect(manga.chapters?.count == 1)
        #expect(chapters.first?.history == history)
        #expect(items.first?.dateAdded == Date(timeIntervalSince1970: 100))
        #expect(items.first?.categories?.count == 1)
        #expect(history.progress == page && history.completed == completed)
        return manga.title
    }

    /// The record names of iCloud: both devices know the copy of "a" and that of "b" under the same names.
    private func names(in context: NSManagedObjectContext) throws -> [NSManagedObjectID: String] {
        var names: [NSManagedObjectID: String] = [:]
        for name in LibraryMerge.entities {
            for object in try context.fetch(NSFetchRequest<NSManagedObject>(entityName: name)) {
                let owner = switch object {
                    case let manga as MangaObject: manga.title
                    case let chapter as ChapterObject: chapter.title ?? ""
                    case let history as HistoryObject: history.chapter?.title ?? ""
                    case let session as ReadingSessionObject: session.history?.chapter?.title ?? ""
                    case let category as CategoryObject: (category.libraryObjects?.anyObject() as? LibraryMangaObject)?.manga?.title ?? ""
                    default: ""
                }
                names[object.objectID] = owner + name
            }
        }
        return names
    }

    @Test(arguments: [false, true])
    func devicesKeepTheSameCopy(completed: Bool) throws {
        var kept: Set<String> = []
        for order in [["a", "b"], ["b", "a"]] {
            let context = try makeDevice()
            for device in order {
                // "b" is the furthest, and "a" the one that the names keep
                try addSeries(
                    device: device, page: device == "a" ? 12 : (completed ? 3 : 30), completed: device == "b" && completed,
                    added: device == "a" ? 200 : 100, in: context
                )
                try context.save()
            }
            let names = try names(in: context)
            #expect(LibraryMerge(context: context) { names[$0] }.run().isEmpty)
            try context.save()
            kept.insert(try check(context, page: completed ? 3 : 30, completed: completed))
            let sessions: [ReadingSessionObject] = try all("ReadingSession", in: context)
            #expect(sessions.filter { $0.history != nil }.count == 2)
        }
        #expect(kept == ["a"])
    }

    @Test func copiesThatICloudDoesNotKnowWait() throws {
        let context = try makeDevice()
        for device in ["a", "b"] { try addSeries(device: device, page: 1, added: 100, in: context) }
        try context.save()
        let waiting = LibraryMerge(context: context) { _ in nil }.run()
        #expect(waiting.isSuperset(of: ["Manga", "History"]))
        #expect(!context.hasChanges)
    }

    @Test func aRestoreOnlyAdds() throws {
        let context = try makeDevice()
        try addSeries(device: "here", page: 30, added: 100, in: context)
        let other: MangaObject = try #require(make("Manga", in: context))
        (other.sourceId, other.id, other.title) = ("source", "only here", "only here")
        try context.save()
        try addSeries(device: "backup", page: 4, added: 100, in: context)
        LibraryMerge(context: context) { _ in nil }.run()
        try context.save()
        context.delete(other)
        #expect(try check(context, page: 30) == "here")
        let sessions: [ReadingSessionObject] = try all("ReadingSession", in: context)
        #expect(sessions.count == 1)
    }
}
