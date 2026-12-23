@testable import Aidoku
import AidokuRunner
import Foundation
import Testing

struct BookScanTests {
    private let hitman = BookLookup.Edition(
        titles: ["The hitman's fave"], number: 1, authors: ["Rintarō Ooshima"],
        otherTitles: ["The Hitman Stans", "Koroshiya no Oshi"], isVerified: true
    )

    @Test func scansAreKeptOnce() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var list = BookScanList()
        let added = ["9782811678128", "9782811678128", "1929979004002"].map { list.add($0) }
        #expect(added == [true, false, false])
        list.update("9782811678128") {
            $0.book = hitman
            $0.status = .choice([.init(id: .init(sourceKey: "a", mangaKey: "1"), title: "A")])
        }
        list.save(to: defaults)
        #expect(BookScanList.load(from: defaults) == list)
    }

    @Test func retryGoesBackToTheStepThatFailed() {
        var list = BookScanList()
        for code in ["9782811678128", "9791042020118", "9782505129080"] { _ = list.add(code) }
        list.update("9782811678128") { $0.status = .unreachable }
        list.update("9791042020118") {
            $0.book = hitman
            $0.status = .noSource(silent: 2)
        }
        list.update("9782505129080") { $0.status = .linked(.init(id: .init(sourceKey: "a", mangaKey: "1"), title: "A")) }
        list.retryAll()
        #expect(list["9782811678128"]?.status == .waiting)
        #expect(list["9791042020118"]?.status == .searching)
        #expect(list["9782505129080"]?.isPending == false)
    }

    @Test func authorDecides() {
        let match = BookMatch(hitman)
        #expect(match.certainty(title: "Koroshiya no Oshi", authors: ["Ōshima Rintarō"]) == .certain)
        #expect(match.certainty(title: "The Hitman’s Fave", authors: ["Someone Else"]) == .possible)
        #expect(match.certainty(title: "The Hitman Stans", authors: []) == .certain)
        #expect(match.certainty(title: "The Hitman", authors: ["Rintarou Ooshima"]) == .none)
        let short = BookMatch(.init(titles: ["Anthologie"], authors: ["Tatsuki Fujimoto"]))
        #expect(short.certainty(title: "Anthologie", authors: []) == .possible)
    }

    @Test func namesInAnyOrder() {
        #expect(BookMatch.key("Tatsuki Fujimoto tanpenshu : 17-21") == BookMatch.key("Fujimoto Tatsuki Tanpenshuu: 17-21"))
        #expect(BookMatch.key("Gloutons & dragons") == BookMatch.key("Gloutons et Dragons"))
        #expect(BookMatch.key("Tanpenshuu: 17-21") != BookMatch.key("Tanpenshuu: 22-26"))
        #expect(BookMatch.shareAuthor(["One"], ["ONE"]))
        #expect(!BookMatch.shareAuthor(["One"], []))
    }

    @Test func recordGivesPartAuthorAndOriginalTitle() {
        let xml = """
        <record><datafield tag="200"><subfield code="a">Anthologie</subfield><subfield code="i">17-21</subfield></datafield>
        <datafield tag="454"><subfield code="t">Tatsuki Fujimoto tanpenshu : 17-21</subfield></datafield>
        <datafield tag="700"><subfield code="a">Fujimoto</subfield><subfield code="b">Tatsuki</subfield></datafield></record>
        """
        let book = UnimarcTitleParser().edition(from: Data(xml.utf8))
        #expect(book?.titles == ["Anthologie : 17-21"])
        #expect(book?.otherTitles == ["Tatsuki Fujimoto tanpenshu : 17-21"])
        #expect(book?.authors == ["Tatsuki Fujimoto"])
        let numbered = #"<record><datafield tag="200"><subfield code="a">Bug ego</subfield><subfield code="h">1</subfield></datafield></record>"#
        #expect(UnimarcTitleParser().edition(from: Data(numbered.utf8))?.number == 1)
        let marked = "<record><datafield tag=\"200\"><subfield code=\"a\">\u{88}Le \u{89}marchand</subfield></datafield></record>"
        #expect(UnimarcTitleParser().edition(from: Data(marked.utf8))?.titles == ["Le marchand"])
    }

    private func source(_ runner: SearchRunner) -> AidokuRunner.Source {
        .init(url: nil, key: "test", name: "Test", version: 1, languages: ["multi"], contentRating: .safe, runner: runner)
    }

    @Test func onlyASeriesWithChaptersIsFound() async {
        let empty = source(SearchRunner(title: "Koroshiya no Oshi", chapters: 0))
        let full = source(SearchRunner(title: "The Hitman Stans", chapters: 2))
        let search = BookSearch(book: hitman)
        #expect(await search.run(in: [empty]) == .missing(silent: 0))
        guard case .found(let manga) = await search.run(in: [empty, full]) else {
            Issue.record("not found")
            return
        }
        #expect(manga.title == "The Hitman Stans" && manga.chapters?.count == 2)
    }

    @Test func anotherTitleFromTheSameAuthorIsAsked() async {
        let same = source(SearchRunner(title: "Koroshiya no Oshi", chapters: 1, shown: "Collection", author: "Rintarou Ooshima"))
        let other = source(SearchRunner(title: "Koroshiya no Oshi", chapters: 1, shown: "Collection", author: "Someone Else"))
        let search = BookSearch(book: hitman)
        guard case .possible(let choices) = await search.run(in: [same]) else {
            Issue.record("not asked")
            return
        }
        #expect(choices.map(\.title) == ["Collection"])
        #expect(await search.run(in: [other]) == .missing(silent: 0))
    }

    @Test func deadlineDoesNotWaitForDeafWork() async {
        let start = Date()
        let answer: Int? = await withDeadline(seconds: 1) {
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + 6) { continuation.resume(returning: 1) }
            }
        }
        #expect(answer == nil)
        #expect(Date().timeIntervalSince(start) < 4)
        #expect(await withDeadline(seconds: 5) { 2 } == 2)
    }

    @Test func collectionKeepsWhatWasWritten() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let mine = MangaIdentifier(sourceKey: "a", mangaKey: "mine")
        let other = MangaIdentifier(sourceKey: "a", mangaKey: "other")
        PaperCollection.edit(in: defaults) { try $0.save(.init(isbn: "9782811678128", series: "A", number: 1, digital: mine)) }
        PaperCollection.edit(in: defaults) { $0.link("9782811678128", to: other) }
        let saved = try JSONDecoder().decode(PaperCollection.self, from: #require(defaults.data(forKey: PaperCollection.key)))
        #expect(saved.volumes.first?.digital == mine)
        defaults.set(Data("broken".utf8), forKey: PaperCollection.key)
        #expect(!PaperCollection.edit(in: defaults) { $0.remove("9782811678128") })
        #expect(defaults.data(forKey: PaperCollection.key) == Data("broken".utf8))
    }
}

private final class SearchRunner: AidokuRunner.Runner {
    let features = AidokuRunner.SourceFeatures()
    let title: String
    let chapters: Int
    let shown: String
    let author: String?

    init(title: String, chapters: Int, shown: String? = nil, author: String? = nil) {
        self.title = title
        self.chapters = chapters
        self.shown = shown ?? title
        self.author = author
    }

    func getSearchMangaList(query: String?, page: Int, filters: [AidokuRunner.FilterValue]) async throws -> AidokuRunner.MangaPageResult {
        .init(entries: query == title ? [.init(sourceKey: "test", key: "1", title: shown)] : [], hasNextPage: false)
    }

    func getMangaUpdate(manga: AidokuRunner.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> AidokuRunner.Manga {
        var manga = manga
        manga.authors = author.map { [$0] }
        manga.chapters = (0..<chapters).map { .init(key: "\($0)") }
        return manga
    }

    func getPageList(manga: AidokuRunner.Manga, chapter: AidokuRunner.Chapter) async throws -> [AidokuRunner.Page] { [] }
}
