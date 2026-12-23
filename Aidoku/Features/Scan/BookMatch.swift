import AidokuRunner
import Foundation

/// Tells whether a series of a source is the scanned one.
struct BookMatch {
    enum Certainty { case none, possible, certain }

    let names: Set<String>
    let authors: [String]
    /// Whether a second catalog knows this title from this author.
    let isVerified: Bool

    init(_ book: BookLookup.Edition) {
        names = Set((book.titles + book.otherTitles).map(Self.key)).subtracting([""])
        authors = book.authors
        isVerified = book.isVerified
    }

    func certainty(title: String, authors found: [String]) -> Certainty {
        guard names.contains(Self.key(title)) else { return .none }
        if !authors.isEmpty, !found.isEmpty {
            return Self.shareAuthor(authors, found) ? .certain : .possible
        }
        // without an author, a short title could be that of another series
        return isVerified && TitleMatch.normalized(title).count >= 8 ? .certain : .possible
    }

    /// The words of a title, whatever their order, accents or way to write long vowels ("Tanpenshū", "Tanpenshuu").
    static func key(_ title: String) -> String {
        words(title).filter { !["et", "and"].contains($0) }.sorted().joined(separator: " ")
    }

    /// Catalogs name an author by family name first or last, or by a pen name alone.
    static func shareAuthor(_ first: [String], _ second: [String]) -> Bool {
        first.contains { one in
            second.contains { other in
                let one = Set(words(one)), other = Set(words(other))
                guard !one.isEmpty, !other.isEmpty else { return false }
                return one.isSubset(of: other) || other.isSubset(of: one)
            }
        }
    }

    private static func words(_ text: String) -> [String] {
        let plain = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "['’]", with: "", options: .regularExpression)
        return plain.split { !$0.isLetter && !$0.isNumber }.map {
            $0.replacingOccurrences(of: "ou|oo", with: "o", options: .regularExpression).replacingOccurrences(of: "uu", with: "u")
        }
    }
}

/// Looks for a scanned book in the sources, one group at a time, until one surely has it.
struct BookSearch {
    enum Result: Equatable {
        case found(AidokuRunner.Manga)
        case possible([AidokuRunner.Manga])
        case missing(silent: Int)
    }

    let book: BookLookup.Edition
    private let match: BookMatch
    private static let width = 8

    init(book: BookLookup.Edition) {
        self.book = book
        match = BookMatch(book)
    }

    func run(in sources: [AidokuRunner.Source]) async -> Result {
        var possible: [AidokuRunner.Manga] = []
        var silent = 0
        for start in stride(from: 0, to: sources.count, by: Self.width) {
            guard !Task.isCancelled else { break }
            let group = Array(sources[start..<min(start + Self.width, sources.count)])
            let answers = await withTaskGroup(of: (Int, Answer?).self) { tasks in
                for (index, source) in group.enumerated() {
                    tasks.addTask { (index, await search(source)) }
                }
                return await tasks.reduce(into: [Int: Answer]()) { $0[$1.0] = $1.1 }
            }
            silent += group.count - answers.count
            // the first sources are those the person would rather read
            for index in group.indices {
                if let manga = answers[index]?.certain { return .found(manga) }
                possible += answers[index]?.possible ?? []
            }
        }
        return possible.isEmpty ? .missing(silent: silent) : .possible(Array(possible.prefix(12)))
    }

    private struct Answer {
        var certain: AidokuRunner.Manga?
        var possible: [AidokuRunner.Manga] = []
    }

    /// - Returns: Nil when the source did not answer in time.
    private func search(_ source: AidokuRunner.Source) async -> Answer? {
        await withDeadline(seconds: 20) { try? await ask(source) }
    }

    private func ask(_ source: AidokuRunner.Source) async throws -> Answer {
        var answer = Answer()
        var seen: Set<String> = []
        for title in queries(for: source) {
            try Task.checkCancellation()
            let page = try await source.getSearchMangaList(query: title, page: 1, filters: [])
            for (index, manga) in page.entries.prefix(20).enumerated() where seen.insert(manga.key).inserted {
                let isNamed = match.certainty(title: manga.title, authors: []) != .none
                // a source can file several books under a title of its own, which its first answer may be
                guard isNamed || (index == 0 && book.isVerified) else { continue }
                // lists often leave the author out, and some series have nothing left to read
                let full = try await source.getMangaUpdate(manga: manga, needsDetails: true, needsChapters: true)
                guard full.chapters?.isEmpty == false else { continue }
                let authors = (full.authors ?? []) + (full.artists ?? [])
                guard isNamed else {
                    if BookMatch.shareAuthor(book.authors, authors) { answer.possible.append(full) }
                    continue
                }
                switch match.certainty(title: manga.title, authors: authors) {
                    case .certain:
                        answer.certain = full
                        return answer
                    case .possible: answer.possible.append(full)
                    case .none: break
                }
            }
        }
        return answer
    }

    /// The title of the cover first for a source in its language, and the others elsewhere.
    private func queries(for source: AidokuRunner.Source) -> [String] {
        let languages = source.getSelectedLanguages()
        let speaksFrench = languages.contains { $0.hasPrefix("fr") || $0 == "multi" }
        let titles = speaksFrench ? book.titles + book.otherTitles : book.otherTitles + book.titles
        var seen: Set<String> = []
        return Array(titles.filter { seen.insert(BookMatch.key($0)).inserted }.prefix(3))
    }
}
