//
//  BookLookup.swift
//  Aidoku
//
//  Resolves the ISBN barcode of a physical volume to series titles that can be searched in sources.
//

import Foundation

enum BookLookup {
    struct Edition: Codable, Equatable {
        /// The title on the cover first.
        var titles: [String] = []
        var number: Int?
        var authors: [String] = []
        /// How sources in other languages can call the series.
        var otherTitles: [String] = []
        /// Whether a second catalog knows this title from this author.
        var isVerified = false
        /// Whether a catalog that could know the book did not answer.
        var isIncomplete = false
    }

    private enum Answer {
        case data(Data)
        case absent
        case failed
    }

    static func edition(isbn: String) async -> Edition {
        guard isValidISBN(isbn) else { return Edition() }
        let french = isbn.hasPrefix("9782") || isbn.hasPrefix("97910")
        let providers = french ? [bnf, openLibrary, googleBooks] : [openLibrary, googleBooks, bnf]
        var isIncomplete = false
        for provider in providers {
            guard !Task.isCancelled else { break }
            let book = await provider(isbn)
            if !book.titles.isEmpty { return await completed(book) }
            isIncomplete = isIncomplete || book.isIncomplete
        }
        return Edition(isIncomplete: isIncomplete)
    }

    private static func openLibrary(isbn: String) async -> Edition {
        struct Book: Decodable { let title: String }
        switch await answer("https://openlibrary.org/isbn/\(isbn).json") {
            case .data(let data):
                let title = (try? JSONDecoder().decode(Book.self, from: data)).map { cleanTitle($0.title) }
                return Edition(titles: [title].compactMap { $0 })
            case .absent: return Edition()
            case .failed: return Edition(isIncomplete: true)
        }
    }

    /// Its daily limit is shared by everyone and often used up, so its silence says nothing about the book.
    private static func googleBooks(isbn: String) async -> Edition {
        Edition(titles: [await googleBooksTitle(isbn: isbn)].compactMap { $0 })
    }

    /// Checks that a scanned code is a book number, and not a price code or another product.
    static func isValidISBN(_ code: String) -> Bool {
        let digits = code.compactMap { $0.isASCII ? $0.wholeNumberValue : nil }
        guard
            digits.count == 13, code.count == 13,
            code.hasPrefix("978") || code.hasPrefix("979")
        else { return false }
        let sum = digits.enumerated().reduce(0) { $0 + $1.element * ($1.offset.isMultiple(of: 2) ? 1 : 3) }
        return sum.isMultiple(of: 10)
    }

    /// Removes volume information from a book title ("One Piece, Vol. 1" -> "One Piece").
    static func cleanTitle(_ title: String) -> String {
        // the end of a range is not a volume number ("17-21")
        guard title.range(of: #"\d\s*[–-]\s*\d+\s*$"#, options: .regularExpression) == nil else {
            return title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // only the first match is removed, so that numbers in the series title are kept ("Kaiju No. 8, Vol. 1")
        let patterns = [
            #"[\s,.:;–-]+(?:vol(?:ume)?|tome|t|book|band)[\s.]*\d+\b.*$"#, // , Vol. 1: Romance Dawn
            #"\s*#\s*\d+.*$"#, // #1
            #"\s*[(\[]\d+[)\]].*$"#, // (1)
            #"[\s,.:;–-]+\d{1,2}\s*$"# // One Piece 01
        ]
        for pattern in patterns {
            let result = title.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
            if result != title, !result.isEmpty {
                return result.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func unique(_ titles: [String]) -> [String] {
        var seen: Set<String> = []
        return titles.filter {
            seen.insert($0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)).inserted
        }
    }

    private static func answer(_ request: URLRequest) async -> Answer {
        var request = request
        request.timeoutInterval = 10
        guard
            let (data, response) = try? await URLSession.shared.data(for: request),
            let status = (response as? HTTPURLResponse)?.statusCode
        else { return .failed }
        switch status {
            case 200: return .data(data)
            case 404: return .absent
            default: return .failed
        }
    }

    private static func answer(_ url: String, query: [String: String] = [:]) async -> Answer {
        guard var components = URLComponents(string: url) else { return .failed }
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components.url else { return .failed }
        return await answer(URLRequest(url: url))
    }

    private static func fetch(_ request: URLRequest) async -> Data? {
        if case .data(let data) = await answer(request) { data } else { nil }
    }

    private static func fetch(_ url: String, query: [String: String]) async -> Data? {
        if case .data(let data) = await answer(url, query: query) { data } else { nil }
    }
}

// MARK: - Providers
extension BookLookup {
    private static func bnf(isbn: String) async -> Edition {
        let answer = await answer("https://catalogue.bnf.fr/api/SRU", query: [
            "version": "1.2",
            "operation": "searchRetrieve",
            "query": "bib.isbn adj \"\(isbn)\"",
            "recordSchema": "unimarcxchange",
            "maximumRecords": "1"
        ])
        guard case .data(let data) = answer else { return Edition(isIncomplete: true) }
        return edition(bnf: data)
    }

    /// Only an answer that counts no record says that the book is not there.
    static func edition(bnf data: Data) -> Edition {
        if let book = UnimarcTitleParser().edition(from: data) { return book }
        let isAbsent = String(data: data, encoding: .utf8)?.contains("numberOfRecords>0<") ?? false
        return Edition(isIncomplete: !isAbsent)
    }

    private static func googleBooksTitle(isbn: String) async -> String? {
        struct Response: Decodable {
            struct Item: Decodable {
                struct Info: Decodable {
                    let title: String?
                }
                let volumeInfo: Info
            }
            let items: [Item]?
        }
        let data = await fetch("https://www.googleapis.com/books/v1/volumes", query: ["q": "isbn:\(isbn)"])
        guard let data else { return nil }
        return (try? JSONDecoder().decode(Response.self, from: data))?.items?.first?.volumeInfo.title.map(cleanTitle)
    }

    /// Adds the titles that sources in other languages use, once the author shows that it is the same series.
    static func completed(_ book: Edition) async -> Edition {
        var book = book
        // the original title is the surest one, and a part of a title only finds what the names then confirm
        for query in book.otherTitles + book.titles + book.titles.compactMap({ $0.components(separatedBy: " : ").dropFirst().last }) {
            guard let media = await series(named: query).first(where: { $0.isSame(as: book) }) else { continue }
            book.otherTitles = unique([media.title.english, media.title.romaji].compactMap { $0 } + book.otherTitles + (media.synonyms ?? []))
            book.isVerified = !book.authors.isEmpty
            break
        }
        return book
    }

    /// Finds the english and romaji titles, since sources in another language won't know the scanned one.
    static func alternativeTitles(for title: String) async -> [String] {
        guard let media = await series(named: title).first else { return [] }
        return [media.title.english, media.title.romaji].compactMap { $0 }
    }

    struct Series: Decodable {
        struct Title: Decodable {
            let english: String?
            let romaji: String?
        }
        struct Staff: Decodable {
            struct Person: Decodable {
                struct Name: Decodable { let full: String? }
                let name: Name
            }
            let nodes: [Person]
        }
        let title: Title
        let synonyms: [String]?
        let staff: Staff?

        func isSame(as book: Edition) -> Bool {
            let names = Set((book.titles + book.otherTitles).map(BookMatch.key))
            let known = [title.english, title.romaji].compactMap { $0 } + (synonyms ?? [])
            guard known.contains(where: { names.contains(BookMatch.key($0)) }) else { return false }
            return book.authors.isEmpty || BookMatch.shareAuthor(book.authors, staff?.nodes.compactMap(\.name.full) ?? [])
        }
    }

    private static func series(named title: String) async -> [Series] {
        struct Response: Decodable {
            struct Content: Decodable {
                struct Page: Decodable { let media: [Series] }
                let page: Page

                enum CodingKeys: String, CodingKey {
                    case page = "Page"
                }
            }
            let data: Content
        }
        struct Body: Encodable {
            let query: String
            let variables: [String: String]
        }
        guard let url = URL(string: "https://graphql.anilist.co") else { return [] }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(Body(
            query: """
            query ($search: String) { Page(perPage: 8) { media(search: $search, type: MANGA) {
                title { english romaji } synonyms staff(perPage: 8) { nodes { name { full } } }
            } } }
            """,
            variables: ["search": title]
        ))
        guard let data = await fetch(request) else { return [] }
        return (try? JSONDecoder().decode(Response.self, from: data))?.data.page.media ?? []
    }
}

// MARK: - UNIMARC
/// Reads the series title from a bnf record, where the main title is often the title of the volume.
final class UnimarcTitleParser: NSObject, XMLParserDelegate {
    private var tag = ""
    private var code = ""
    private var text = ""
    private var subfields: [String: String] = [:]

    private var setNumber: Int?
    private var seriesNumber: Int?
    private var ownNumber: Int? // 200$h
    var number: Int? { setNumber ?? seriesNumber ?? ownNumber }
    private var part: String? // 200$i
    private var original: String? // 454$t, or 500$a
    private var authors: [String] = [] // 700 to 702

    private var setTitle: String? // 461$t
    private var numberedSeriesTitle: String? // 225$a, only when it has a volume number
    private var mainTitle: String? // 200$a

    var resolvedTitle: String? { setTitle ?? numberedSeriesTitle ?? mainTitle }

    func seriesTitle(from data: Data) -> String? {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = self
        guard parser.parse() else { return nil }
        return resolvedTitle
    }

    func edition(from data: Data) -> BookLookup.Edition? {
        guard var title = seriesTitle(from: data) else { return nil }
        // a collection of short stories is only told apart by the name of its part
        if number == nil, let part { title += " : " + part }
        return .init(titles: [title], number: number, authors: authors, otherTitles: [original].compactMap { $0 })
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if elementName == "datafield" {
            tag = attributeDict["tag"] ?? ""
            subfields = [:]
        } else if elementName == "subfield" {
            code = attributeDict["code"] ?? ""
            text = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if elementName == "subfield" {
            // keep the first value of repeated subfields
            if subfields[code] == nil {
                // the bnf puts invisible marks around the words that its sorting skips ("The", "Le")
                subfields[code] = text.components(separatedBy: .controlCharacters).joined()
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } else if elementName == "datafield" {
            func number(_ code: String) -> Int? {
                subfields[code]?.split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) }
            }
            let volume = number("v")
            switch tag {
                case "461":
                    setNumber = setNumber ?? volume
                    setTitle = setTitle ?? subfields["t"]
                case "225" where subfields["v"] != nil:
                    seriesNumber = seriesNumber ?? volume
                    numberedSeriesTitle = numberedSeriesTitle ?? subfields["a"]
                case "200":
                    mainTitle = mainTitle ?? subfields["a"]
                    ownNumber = ownNumber ?? number("h")
                    part = part ?? subfields["i"]
                case "454":
                    original = subfields["t"] ?? original
                case "500":
                    original = original ?? subfields["a"]
                case "700", "701", "702":
                    let name = [subfields["b"], subfields["a"]].compactMap { $0 }.joined(separator: " ")
                    if !name.isEmpty { authors.append(name) }
                default:
                    break
            }
        }
    }
}
