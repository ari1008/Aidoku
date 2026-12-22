import AidokuRunner
import CoreData
import Foundation

/// Tracks on the device the series that no public service covers.
final class LocalTracker: EnhancedTracker {
    static let trackerId = "liseron"
    private static let types: Set<SeriesType> = [.comic, .bandeDessinee, .press]

    let id = LocalTracker.trackerId
    var name: String { NSLocalizedString("LOCAL_TRACKING") }
    let icon: PlatformImage? = .trackerIcon(symbol: "books.vertical.fill", color: .systemPurple)
    let isLoggedIn = true
    private let store: TrackStore
    private let highestVolume: @Sendable (String) async -> Int?

    init(
        store: TrackStore = .shared,
        highestVolume: @escaping @Sendable (String) async -> Int? = { await LocalTracker.highestVolume(trackId: $0) }
    ) {
        self.store = store
        self.highestVolume = highestVolume
    }

    func getTrackerInfo() -> TrackerInfo {
        .init(supportedStatuses: TrackStatus.defaultStatuses, scoreType: .tenPoint)
    }

    func canRegister(mangaId: MangaIdentifier) -> Bool {
        SeriesTypes.load().override(for: mangaId).map(Self.types.contains) ?? false
    }

    func search(for manga: AidokuRunner.Manga, includeNsfw: Bool) -> [TrackSearchItem] {
        [TrackSearchItem(id: Self.trackId(manga.identifier), title: manga.title, tracked: true)]
    }

    /// Details from an earlier tracking of the same series are kept.
    func register(trackId: String, highestChapterRead: Float?, earliestReadDate: Date?) async throws -> String? {
        let volume = await highestVolume(trackId)
        try await store.update(trackId) { track in
            if track.status == nil {
                track.status = (earliestReadDate == nil ? TrackStatus.planning : .reading).rawValue
            }
            track.chapter = track.chapter ?? highestChapterRead
            track.volume = track.volume ?? volume
            track.started = track.started ?? earliestReadDate
        }
        return nil
    }

    func update(trackId: String, update: TrackUpdate) async throws {
        try await store.update(trackId) { $0.apply(update) }
    }

    func getState(trackId: String) async -> TrackState {
        await store.track(trackId)?.state ?? TrackState(status: .planning)
    }

    func getUrl(trackId: String) -> URL? { nil }

    func logout() {}

    func removeTrackItems(sourceKey: String) async {
        await CoreDataManager.shared.container.performBackgroundTask { context in
            for track in CoreDataManager.shared.getTracks(trackerId: Self.trackerId, context: context) where track.sourceId == sourceKey {
                context.delete(track)
            }
            try? context.save()
        }
    }
}

extension LocalTracker {
    static func trackId(_ id: MangaIdentifier) -> String {
        id.sourceKey + "/" + id.mangaKey
    }

    static func series(_ trackId: String) -> MangaIdentifier? {
        guard let slash = trackId.firstIndex(of: "/") else { return nil }
        return MangaIdentifier(sourceKey: String(trackId[..<slash]), mangaKey: String(trackId[trackId.index(after: slash)...]))
    }

    static func highestVolume(trackId: String) async -> Int? {
        guard let id = series(trackId) else { return nil }
        return await CoreDataManager.shared.container.performBackgroundTask { context in
            let request = NSFetchRequest<HistoryObject>(entityName: "History")
            request.predicate = NSPredicate(
                format: "mangaId == %@ AND sourceId == %@ AND completed == YES AND chapter.volume > 0", id.mangaKey, id.sourceKey
            )
            request.sortDescriptors = [NSSortDescriptor(key: "chapter.volume", ascending: false)]
            request.fetchLimit = 1
            return (try? context.fetch(request))?.first?.chapter?.volume?.intValue
        }
    }
}

extension TrackerManager {
    /// Attaches the automatic trackers after a change of type, for one series or for its whole source.
    func bindEnhancedTrackers(afterTypeChange id: MangaIdentifier, source: Bool) async {
        let series = await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.getLibraryManga(sourceKey: id.sourceKey, context: context)
                .compactMap { $0.manga }
                .filter { source || $0.identifier == id }
                .map { $0.toNewManga() }
        }
        for manga in series { await bindEnhancedTrackers(manga: manga) }
    }
}
