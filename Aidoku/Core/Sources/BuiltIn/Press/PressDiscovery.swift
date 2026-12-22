import Foundation
import SwiftSoup

/// Finds the feeds of a newspaper from the address of its site or of one feed.
enum PressDiscovery {
    static func url(_ address: String) -> URL? {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: address.contains("://") ? address : "https://" + address),
              url.scheme == "https", url.host?.contains(".") == true else { return nil }
        return url
    }

    static func channels(at url: URL) async throws -> [PressChannel] {
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20))
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 8_000_000 else { throw URLError(.badServerResponse) }
        return channels(in: data, from: response.url ?? url)
    }

    static func channels(in data: Data, from url: URL) -> [PressChannel] {
        if let items = try? Syndication(base: url, catalogue: false).parse(data), !items.isEmpty {
            return [PressChannel(title: url.host ?? url.absoluteString, url: url)]
        }
        guard let html = String(data: data, encoding: .utf8), let document = try? SwiftSoup.parse(html),
              let links = try? document.select("link[rel=alternate][type~=(rss|atom)\\+xml]").array() else { return [] }
        var seen = Set<URL>()
        return links.compactMap { link in
            guard let href = try? link.attr("href"), let feed = URL(string: href, relativeTo: url)?.absoluteURL,
                  feed.scheme == "https", seen.insert(feed).inserted else { return nil }
            let title = ((try? link.attr("title")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return PressChannel(title: title.isEmpty ? feed.lastPathComponent : title, url: feed)
        }
    }
}
