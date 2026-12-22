import Foundation
import SwiftSoup

struct FeedItem: Codable, Identifiable {
    let title: String
    let url: URL
    let body: String
    var acquisition = false
    var date: Date?
    var id: String { url.absoluteString }
}

final class Syndication: NSObject, XMLParserDelegate {
    private static let kept: Set = [
        "title", "description", "summary", "content", "encoded", "link", "pubDate", "published", "updated", "date"
    ]
    private var entries: [FeedItem] = []
    private var fields: [String: String] = [:]
    private var active = false
    private var field = ""
    private var link: String?
    private var epub: String?
    private let base: URL
    private let catalogue: Bool

    init(base: URL, catalogue: Bool) {
        self.base = base
        self.catalogue = catalogue
    }

    static func fetch(_ url: URL, catalogue: Bool = false) async throws -> [FeedItem] {
        guard url.scheme == "https", url.host != nil else { throw URLError(.badURL) }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20))
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 8_000_000 else {
            throw URLError(.badServerResponse)
        }
        return try Syndication(base: response.url ?? url, catalogue: catalogue).parse(data)
    }

    static func date(_ text: String) -> Date? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: text) { return date }
        iso.formatOptions.insert(.withFractionalSeconds)
        if let date = iso.date(from: text) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    func parse(_ data: Data) throws -> [FeedItem] {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = self
        guard parser.parse() else { throw URLError(.cannotParseResponse) }
        var seen = Set<String>()
        return entries.filter { seen.insert($0.id).inserted }
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String]
    ) {
        if name == "item" || name == "entry" {
            active = true
            fields = [:]
            field = ""
            link = nil
            epub = nil
        }
        // media:title and media:description would otherwise be appended to the article's own fields
        guard active, namespaceURI != "http://search.yahoo.com/mrss/" else { return }
        if name == "link", let href = attributes["href"] {
            let rel = attributes["rel"] ?? "alternate"
            let type = attributes["type"] ?? ""
            if catalogue, type == "application/epub+zip", rel.hasPrefix("http://opds-spec.org/acquisition") {
                epub = href
            } else if catalogue ? type.contains("atom+xml") : rel == "alternate" {
                link = href
            }
        }
        if Self.kept.contains(name) { field = name }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard active, !field.isEmpty else { return }
        fields[field, default: ""] += string
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        self.parser(parser, foundCharacters: String(bytes: block, encoding: .utf8) ?? "")
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == field { field = "" }
        guard name == "item" || name == "entry" else { return }
        active = false
        guard let raw = epub ?? link ?? fields["link"], !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: base)?.absoluteURL,
              url.scheme == "https", let title = fields["title"] else { return }
        let html = fields["encoded"] ?? fields["content"] ?? fields["description"] ?? fields["summary"] ?? ""
        let body = (try? SwiftSoup.parseBodyFragment(html).text()) ?? ""
        entries.append(FeedItem(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines), url: url,
            body: String(body.prefix(100_000)), acquisition: epub != nil,
            date: (fields["pubDate"] ?? fields["published"] ?? fields["updated"] ?? fields["date"]).flatMap(Self.date)
        ))
    }
}
