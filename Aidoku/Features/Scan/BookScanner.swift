import AidokuRunner
import CoreData
import Foundation

/// Adds each scanned book to the paper collection, then looks for its series in the sources.
@MainActor
final class BookScanner: ObservableObject {
    static let shared = BookScanner()

    @Published private(set) var list = BookScanList.load() {
        didSet { if list != oldValue { list.save() } }
    }
    private var catalogTask: Task<Void, Never>?
    private var sourceTask: Task<Void, Never>?

    var missing: Int { list.scans.count(where: \.isMissing) }
    var isBusy: Bool { catalogTask != nil || sourceTask != nil }

    /// What the screens show: the series that the hidden mode leaves out stay out of the list.
    var visible: [BookScan] {
        let rules = HiddenLibrary.onScreen()
        return list.scans.filter {
            guard case .linked(let series) = $0.status else { return true }
            return !rules.contains(series.id)
        }
    }

    func add(_ code: String) {
        if !list.add(code) { list.update(code) { $0.retry() } }
        start()
    }

    func retryAll() {
        list.retryAll()
        start()
    }

    /// Searches again under another title, when nothing else worked.
    func rename(_ code: String, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let old = list[code]?.book
        let book = BookLookup.Edition(titles: [title], number: old?.number, authors: old?.authors ?? [])
        list.update(code) {
            $0.book = book
            $0.status = .searching
        }
        saveVolume(code)
        start()
    }

    func choose(_ candidate: BookScan.Candidate, for code: String) {
        Task {
            guard let source = await SourceManager.shared.source(for: candidate.id.sourceKey) else { return }
            let manga = AidokuRunner.Manga(sourceKey: candidate.id.sourceKey, key: candidate.id.mangaKey, title: candidate.title)
            guard let full = try? await source.getMangaUpdate(manga: manga, needsDetails: true, needsChapters: true) else { return }
            await link(full, to: code)
        }
    }

    /// Takes away what the scan added, except a series that another book needs or that was read since.
    func undo(_ code: String) {
        guard let scan = list[code] else { return }
        list.remove(code)
        if scan.addedVolume {
            PaperCollection.edit { $0.remove(code) }
        }
        guard scan.addedSeries, case .linked(let series) = scan.status else { return }
        if let index = list.scans.firstIndex(where: { $0.status == scan.status }) {
            list.update(list.scans[index].code) { $0.addedSeries = true }
            return
        }
        Task {
            let wasRead = await CoreDataManager.shared.container.performBackgroundTask { context in
                let request = HistoryObject.fetchRequest()
                request.predicate = NSPredicate(format: "sourceId == %@ AND mangaId == %@", series.id.sourceKey, series.id.mangaKey)
                return ((try? context.count(for: request)) ?? 0) > 0
            }
            if !wasRead { await MangaManager.shared.removeFromLibrary(mangaId: series.id) }
        }
    }

    /// Goes on with what was left, also after the app was closed.
    func start() {
        if catalogTask == nil, list.scans.contains(where: { $0.status == .waiting }) {
            catalogTask = Task {
                while let scan = list.scans.last(where: { $0.status == .waiting }) { await identify(scan.code) }
                catalogTask = nil
                objectWillChange.send()
            }
        }
        if sourceTask == nil, list.scans.contains(where: { $0.status == .searching }) {
            sourceTask = Task {
                while let scan = list.scans.last(where: { $0.status == .searching }) { await findSource(scan) }
                sourceTask = nil
                objectWillChange.send()
            }
        }
    }
}

// MARK: Steps
extension BookScanner {
    private func identify(_ code: String) async {
        var status = BookScan.Status.unknown
        var book = BookLookup.Edition()
        if BookLookup.isValidISBN(code) {
            book = await BookLookup.edition(isbn: code)
            if book.isIncomplete { status = .unreachable }
            if book.titles.isEmpty, let saved = PaperLibraryView.find(code) {
                book = await BookLookup.completed(.init(titles: [saved.series], number: saved.number))
            }
        } else if let token = MetronToken.load(), !token.isEmpty {
            do {
                book = try await CatalogueSearch.comic(code, token: token) ?? book
            } catch {
                status = .unreachable
            }
        } else {
            status = .needsToken
        }
        let isKnown = !book.titles.isEmpty
        list.update(code) {
            if isKnown { $0.book = book }
            $0.status = isKnown ? .searching : status
        }
        if isKnown {
            saveVolume(code)
            start()
        }
    }

    private func findSource(_ scan: BookScan) async {
        guard let book = scan.book else {
            list.update(scan.code) { $0.status = .waiting }
            return
        }
        // another volume of the series may have been through here
        let sibling = list.scans.first { $0.code != scan.code && $0.book?.titles.first == book.titles.first && $0.isLinked }
        if case .linked(let series)? = sibling?.status {
            finish(scan.code, .linked(series), added: false)
            return
        }
        if let owned = await inLibrary(book) {
            finish(scan.code, .linked(owned), added: false)
            return
        }
        let result = await BookSearch(book: book).run(in: await sources())
        // the scan may have been taken away meanwhile
        guard list[scan.code]?.status == .searching else { return }
        switch result {
            case .found(let manga):
                await link(manga, to: scan.code)
            case .possible(let series):
                let rules = HiddenLibrary.onScreen()
                let choices = series.filter { !rules.contains($0.identifier) }.map { BookScan.Candidate(id: $0.identifier, title: $0.title) }
                finish(scan.code, choices.isEmpty ? .noSource(silent: 0) : .choice(choices), added: false)
            case .missing(let silent):
                finish(scan.code, .noSource(silent: silent), added: false)
        }
    }

    private func link(_ manga: AidokuRunner.Manga, to code: String) async {
        let isOwned = await CoreDataManager.shared.container.performBackgroundTask {
            CoreDataManager.shared.hasLibraryManga(mangaId: manga.identifier, context: $0)
        }
        if !isOwned { await MangaManager.shared.addToLibrary(manga: manga, chapters: manga.chapters ?? []) }
        finish(code, .linked(.init(id: manga.identifier, title: manga.title)), added: !isOwned)
    }

    private func finish(_ code: String, _ status: BookScan.Status, added: Bool) {
        list.update(code) {
            $0.status = status
            $0.addedSeries = $0.addedSeries || added
        }
        guard case .linked(let series) = status else { return }
        PaperCollection.edit { $0.link(code, to: series.id) }
    }

    /// A book that is already in the collection keeps what the person wrote about it.
    private func saveVolume(_ code: String) {
        guard let book = list[code]?.book, let title = book.titles.first else { return }
        let isNew = PaperLibraryView.find(code) == nil
        guard isNew || list[code]?.addedVolume == true else { return }
        let saved = PaperCollection.edit { try $0.save(PaperVolume(isbn: code, series: title, number: book.number ?? 1)) }
        if saved { list.update(code) { $0.addedVolume = true } }
    }

    private func inLibrary(_ book: BookLookup.Edition) async -> BookScan.Candidate? {
        let match = BookMatch(book)
        return await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.getLibraryManga(context: context).lazy.compactMap { $0.manga?.toNewManga() }.first {
                match.certainty(title: $0.title, authors: ($0.authors ?? []) + ($0.artists ?? [])) == .certain
            }.map { BookScan.Candidate(id: $0.identifier, title: $0.title) }
        }
    }

    /// Sources that the library already uses come first, then the widest one, then those in the language of the phone.
    private func sources() async -> [AidokuRunner.Source] {
        let used = await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.getLibraryManga(context: context).compactMap(\.manga?.sourceId)
                .reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        }
        let preferred = Set(Locale.preferredLanguages.map { String($0.prefix(2)) } + ["fr"])
        func rank(_ source: AidokuRunner.Source) -> Int {
            let speaks = source.getSelectedLanguages().contains { $0 == "multi" || preferred.contains(String($0.prefix(2))) }
            return (used[source.key] ?? 0) * 4 + (source.key == "multi.mangadex" ? 2 : 0) + (speaks ? 1 : 0)
        }
        // sources of the same rank keep their usual order
        return await SourceManager.shared.getLoadedSources(sorted: true)
            .filter { Backup.isExternal($0.key) && HiddenMode.shows($0.toInfo()) }
            .enumerated().map { ($0.element, -rank($0.element), $0.offset) }
            .sorted { ($0.1, $0.2) < ($1.1, $1.2) }
            .map(\.0)
    }
}

extension BookScan {
    fileprivate var isLinked: Bool {
        if case .linked = status { true } else { false }
    }
}
