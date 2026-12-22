import Foundation
import SwiftSoup

struct FeedItem: Codable, Identifiable {
    let title: String
    let url: URL
    let body: String
    var acquisition = false
    var id: String { url.absoluteString }
}

final class Syndication: NSObject, XMLParserDelegate {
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
        guard active else { return }
        if name == "link", let href = attributes["href"] {
            let rel = attributes["rel"] ?? "alternate"
            let type = attributes["type"] ?? ""
            if catalogue, type == "application/epub+zip", rel.hasPrefix("http://opds-spec.org/acquisition") {
                epub = href
            } else if catalogue ? type.contains("atom+xml") : rel == "alternate" {
                link = href
            }
        }
        if ["title", "description", "summary", "content", "encoded", "link"].contains(name) { field = name }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard active, !field.isEmpty else { return }
        fields[field, default: ""] += string
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        self.parser(parser, foundCharacters: String(decoding: block, as: UTF8.self))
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
            body: String(body.prefix(100_000)), acquisition: epub != nil
        ))
    }
}
