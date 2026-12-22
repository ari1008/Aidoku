import SwiftUI
import AidokuRunner

struct TravelSeries: Identifiable {
    let manga: AidokuRunner.Manga
    let chapters: [AidokuRunner.Chapter]
    let read: Set<String>
    var id: MangaIdentifier { manga.identifier }

    func identifier(_ chapter: AidokuRunner.Chapter) -> ChapterIdentifier {
        ChapterIdentifier(sourceKey: id.sourceKey, mangaKey: id.mangaKey, chapterKey: chapter.key)
    }

    var pending: [AidokuRunner.Chapter] {
        chapters.filter { !$0.locked && !read.contains($0.key) }
    }

    static func load() async -> [Self] {
        await CoreDataManager.shared.container.performBackgroundTask { context in
            let db = CoreDataManager.shared
            let rules = HiddenLibrary.onScreen()
            return db.getLibraryManga(context: context).compactMap { item -> Self? in
                guard let object = item.manga, !rules.contains(object.identifier) else { return nil }
                let id = object.identifier
                let chapters = db.getChapters(mangaId: id, context: context).map { $0.toNewChapter() }.sorted {
                    ($0.volumeNumber ?? 0, $0.chapterNumber ?? 0) < ($1.volumeNumber ?? 0, $1.chapterNumber ?? 0)
                }
                let history = db.getHistoryForManga(mangaId: id, context: context)
                let read = Set(history.filter(\.completed).map(\.chapterId))
                return Self(manga: object.toNewManga(), chapters: chapters, read: read)
            }.sorted { $0.manga.title.localizedCaseInsensitiveCompare($1.manga.title) == .orderedAscending }
        }
    }
}

enum TravelPlan {
    enum Failure: Error { case connection, download, limit }

    static func size() async -> Int64 {
        await DownloadManager.shared.getAllDownloadedManga(refresh: true).reduce(Int64(0)) { $0 + $1.totalSize }
    }

    static func prepare(_ items: [TravelSeries], limit: Int64) async throws {
        let manager = DownloadManager.shared
        for series in items {
            guard !HiddenLibrary.onScreen().contains(series.id) else { continue }
            for chapter in series.pending {
                try Task.checkCancellation()
                let id = series.identifier(chapter)
                guard manager.getDownloadStatus(for: id) == .none else { continue }
                guard Reachability.getConnectionType() == .wifi else { throw Failure.connection }
                guard await size() < limit else { throw Failure.limit }
                await manager.download(manga: series.manga, chapters: [chapter])
                do {
                    try await waitForDownload(id)
                } catch {
                    await manager.cancelDownload(for: id)
                    throw error
                }
                if await size() > limit {
                    await manager.delete(chapters: [id])
                    throw Failure.limit
                }
            }
        }
    }

    private static func waitForDownload(_ id: ChapterIdentifier) async throws {
        let manager = DownloadManager.shared
        for _ in 0..<300 {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            guard Reachability.getConnectionType() == .wifi else { throw Failure.connection }
            let queue = await manager.getDownloadQueue()
            if queue[id.sourceKey]?.contains(where: { $0.chapterIdentifier == id }) == true { continue }
            if await manager.isChapterDownloaded(chapter: id) { return }
            throw Failure.download
        }
        throw Failure.download
    }
}

struct TravelView: View {
    let read: (TravelSeries, AidokuRunner.Chapter) -> Void
    let migrate: (TravelSeries) -> Void
    @State private var series: [TravelSeries] = []
    @State private var selection = Set<MangaIdentifier>()
    @State private var limit = 10
    @State private var active: Task<Void, Never>?
    @State private var status = ""
    @State private var confirm = false
    @State private var loaded = false

    private var chosen: [TravelSeries] { series.filter { selection.contains($0.id) } }

    var body: some View {
        List {
            Section {
                Button("TRAVEL_DRAW") {
                    if let item = series.filter({ !$0.pending.isEmpty }).randomElement(), let chapter = item.pending.first {
                        read(item, chapter)
                    } else {
                        status = NSLocalizedString("TRAVEL_EMPTY")
                    }
                }
                Stepper("\(limit) GB", value: $limit, in: 1...100)
                if active != nil {
                    Button("CANCEL") { active?.cancel() }
                } else {
                    Button("TRAVEL_DOWNLOAD") { start() }.disabled(selection.isEmpty)
                    Button("TRAVEL_CLEAR", role: .destructive) { confirm = true }.disabled(selection.isEmpty)
                }
                if !status.isEmpty { Text(status) }
            } footer: {
                Text("TRAVEL_INFO")
            }
            if !loaded { ProgressView() }
            ForEach(series) { item in
                Section {
                    Toggle(item.manga.title, isOn: Binding(
                        get: { selection.contains(item.id) },
                        set: { enabled in
                            if enabled { selection.insert(item.id) } else { selection.remove(item.id) }
                        }
                    )).disabled(active != nil)
                    NavigationLink("TRAVEL_RESUME") {
                        ChapterChoice(series: item) { read(item, $0) }
                    }
                    Button("TRAVEL_BACKUP") { migrate(item) }
                } footer: { Text(item.id.sourceKey) }
            }
        }
        .navigationTitle("TRAVEL")
        .task {
            series = await TravelSeries.load()
            loaded = true
        }
        .onDisappear { active?.cancel() }
        .confirmationDialog("TRAVEL_CLEAR", isPresented: $confirm) {
            Button("TRAVEL_CLEAR", role: .destructive) {
                let ids = chosen.flatMap { item in
                    item.chapters.filter { item.read.contains($0.key) }.map(item.identifier)
                }
                Task { await DownloadManager.shared.delete(chapters: ids) }
            }
        }
    }

    private func start() {
        let items = chosen
        let bytes = Int64(limit) * 1_000_000_000
        status = ""
        active = Task {
            defer { active = nil }
            do {
                try await TravelPlan.prepare(items, limit: bytes)
                status = NSLocalizedString("DONE")
            } catch TravelPlan.Failure.limit {
                status = NSLocalizedString("TRAVEL_FULL")
            } catch is CancellationError {
                status = ""
            } catch {
                status = NSLocalizedString("SPACE_FAILED")
            }
        }
    }
}

private struct ChapterChoice: View {
    let series: TravelSeries
    let open: (AidokuRunner.Chapter) -> Void
    @State private var volume = ""
    @State private var chapter = ""
    @State private var language = ""

    var body: some View {
        List {
            TextField("PAPER_NUMBER", text: $volume).keyboardType(.numberPad)
            TextField("TRAVEL_CHAPTER", text: $chapter).keyboardType(.decimalPad)
            Picker("TRAVEL_LANGUAGE", selection: $language) {
                Text("ALL_TYPES").tag("")
                Text("Français").tag("fr")
                Text("English").tag("en")
            }.pickerStyle(.segmented)
            ForEach(series.chapters.filter(matches), id: \.key) { entry in
                Button {
                    open(entry)
                } label: {
                    Text([entry.formattedTitle(), entry.language ?? ""].joined(separator: " "))
                }.disabled(entry.locked)
            }
        }.navigationTitle(series.manga.title)
    }

    private func matches(_ entry: AidokuRunner.Chapter) -> Bool {
        (volume.isEmpty || entry.volumeNumber == Float(volume)) &&
            (chapter.isEmpty || entry.chapterNumber == Float(chapter.replacingOccurrences(of: ",", with: "."))) &&
            (language.isEmpty || entry.language?.lowercased().hasPrefix(language) == true)
    }
}
