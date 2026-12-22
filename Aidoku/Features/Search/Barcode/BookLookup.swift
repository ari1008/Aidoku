//
//  BookLookup.swift
//  Aidoku
//
//  Resolves the ISBN barcode of a physical volume to series titles that can be searched in sources.
//

import Foundation

enum BookLookup {
    struct Edition {
        var titles: [String] = []
        var number: Int?
    }

    static func edition(isbn: String) async -> Edition {
        guard isValidISBN(isbn) else { return Edition() }
        let french = isbn.hasPrefix("9782") || isbn.hasPrefix("97910")
        let providers: [(String) async -> Edition] = french
            ? [bnfTitle, openLibrary, googleBooks]
            : [openLibrary, googleBooks, bnfTitle]
        for provider in providers {
            guard !Task.isCancelled else { break }
            var book = await provider(isbn)
            if let title = book.titles.first, !title.isEmpty {
                book.titles = unique([title] + (await alternativeTitles(for: title)))
                return book
            }
        }
        return Edition()
    }

    private static func openLibrary(isbn: String) async -> Edition {
        Edition(titles: [await openLibraryTitle(isbn: isbn)].compactMap { $0 })
    }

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

    private static func fetch(_ request: URLRequest) async -> Data? {
        var request = request
        request.timeoutInterval = 10
        guard
            let (data, response) = try? await URLSession.shared.data(for: request),
            (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return data
    }

    private static func fetch(_ url: String, query: [String: String] = [:]) async -> Data? {
        guard var components = URLComponents(string: url) else { return nil }
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components.url else { return nil }
        return await fetch(URLRequest(url: url))
    }
}

// MARK: - Providers
extension BookLookup {
    private static func bnfTitle(isbn: String) async -> Edition {
        let data = await fetch("https://catalogue.bnf.fr/api/SRU", query: [
            "version": "1.2",
            "operation": "searchRetrieve",
            "query": "bib.isbn adj \"\(isbn)\"",
            "recordSchema": "unimarcxchange",
            "maximumRecords": "1"
        ])
        let parser = UnimarcTitleParser()
        guard let data, let title = parser.seriesTitle(from: data) else { return Edition() }
        return Edition(titles: [title], number: parser.number)
    }

    private static func openLibraryTitle(isbn: String) async -> String? {
        struct Edition: Decodable {
            let title: String
        }
        guard let data = await fetch("https://openlibrary.org/isbn/\(isbn).json") else { return nil }
        return (try? JSONDecoder().decode(Edition.self, from: data)).map { cleanTitle($0.title) }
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

    /// Finds the english and romaji titles, since sources in another language won't know the scanned one.
    static func alternativeTitles(for title: String) async -> [String] {
        struct Response: Decodable {
            struct Content: Decodable {
                struct Media: Decodable {
                    struct Title: Decodable {
                        let english: String?
                        let romaji: String?
                    }
                    let title: Title
                }
                let media: Media?

                enum CodingKeys: String, CodingKey {
                    case media = "Media"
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
            query: "query ($search: String) { Media(search: $search, type: MANGA) { title { english romaji } } }",
            variables: ["search": title]
        ))
        guard
            let data = await fetch(request),
            let media = (try? JSONDecoder().decode(Response.self, from: data))?.data.media
        else { return [] }
        return [media.title.english, media.title.romaji].compactMap { $0 }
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
    var number: Int? { setNumber ?? seriesNumber }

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
                subfields[code] = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } else if elementName == "datafield" {
            let volume = subfields["v"]?.split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) }
            switch tag {
                case "461":
                    setNumber = setNumber ?? volume
                    setTitle = setTitle ?? subfields["t"]
                case "225" where subfields["v"] != nil:
                    seriesNumber = seriesNumber ?? volume
                    numberedSeriesTitle = numberedSeriesTitle ?? subfields["a"]
                case "200":
                    mainTitle = mainTitle ?? subfields["a"]
                default:
                    break
            }
        }
    }
}
