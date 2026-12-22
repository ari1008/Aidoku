import Foundation
import SwiftSoup

struct PressFeed: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var address: String
}

struct PressArticle: Codable, Identifiable {
    var item: FeedItem
    let feed: UUID
    let received: Date
    var read = false
    /// Text extracted from the public web page, when the person asked for it.
    var page: String?
    /// Set the first time the article is opened, so that it counts once.
    var opened: Date?

    var id: String { item.id }
    var date: Date { item.date ?? received }
    var text: String { page ?? item.body }
}

/// Feeds, saved searches and the articles kept for offline reading.
struct PressLibrary: Codable {
    static let limit = 300

    var feeds: [PressFeed] = []
    var searches: [String] = []
    private(set) var articles: [PressArticle] = []
    /// Articles opened by year, kept when old articles are dropped. Optional to read files saved without it.
    private(set) var openedByYear: [Int: Int]?

    mutating func merge(_ items: [FeedItem], into feed: UUID, now: Date = Date()) {
        var known: [String: Int] = [:]
        for (index, article) in articles.enumerated() { known[article.id] = index }
        for item in items {
            if let index = known[item.id] {
                articles[index].item = item
            } else {
                known[item.id] = articles.count
                articles.append(PressArticle(item: item, feed: feed, received: now))
            }
        }
        articles.sort { $0.date > $1.date }
        let excess = Set(articles.filter { $0.feed == feed }.dropFirst(Self.limit).map(\.id))
        articles.removeAll { excess.contains($0.id) }
    }

    mutating func remove(_ feed: UUID) {
        feeds.removeAll { $0.id == feed }
        articles.removeAll { $0.feed == feed }
    }

    mutating func update(_ id: String, _ change: (inout PressArticle) -> Void) {
        guard let index = articles.firstIndex(where: { $0.id == id }) else { return }
        change(&articles[index])
    }

    mutating func open(_ id: String, now: Date = Date(), calendar: Calendar = .current) {
        update(id) { $0.read = true }
        guard let index = articles.firstIndex(where: { $0.id == id }), articles[index].opened == nil else { return }
        articles[index].opened = now
        openedByYear = (openedByYear ?? [:]).merging([calendar.component(.year, from: now): 1], uniquingKeysWith: +)
    }

    /// Articles containing every word of the query, ignoring case and accents.
    func matching(_ query: String, feed: UUID? = nil, unread: Bool = false) -> [PressArticle] {
        let words = Self.fold(query).split(separator: " ")
        return articles.filter { article in
            guard feed == nil || article.feed == feed, !unread || !article.read else { return false }
            guard !words.isEmpty else { return true }
            let content = Self.fold(article.item.title + " " + article.text)
            return words.allSatisfy { content.contains($0) }
        }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Paragraphs of the page's main article. Pages without one return nil.
    static func mainText(_ html: String) -> String? {
        guard let document = try? SwiftSoup.parse(html),
              let paragraphs = try? document.select("article p").array() else { return nil }
        let text = paragraphs.compactMap { try? $0.text() }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        return text.isEmpty ? nil : String(text.prefix(200_000))
    }
}

@MainActor
final class PressStore: ObservableObject {
    @Published var library: PressLibrary { didSet { save() } }
    @Published private(set) var failed: Set<UUID> = []
    @Published private(set) var refreshing = false
    private let file: URL

    init(file: URL = FileManager.default.applicationSupportDirectory.appendingPathComponent("Press.json")) {
        self.file = file
        library = (try? JSONDecoder().decode(PressLibrary.self, from: Data(contentsOf: file))) ?? PressLibrary()
    }

    private func save() {
        do {
            try JSONEncoder().encode(library).write(to: file, options: .atomic)
        } catch {
            LogManager.logger.error("Failed to save press articles: \(error)")
        }
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        var errors = Set<UUID>()
        for feed in library.feeds {
            do {
                guard let url = URL(string: feed.address) else { throw URLError(.badURL) }
                let items = try await Syndication.fetch(url)
                // the feed can have been deleted during the request
                if library.feeds.contains(where: { $0.id == feed.id }) { library.merge(items, into: feed.id) }
            } catch {
                errors.insert(feed.id)
            }
        }
        failed = errors
    }

    func loadPage(_ article: PressArticle) async -> Bool {
        guard let (data, response) = try? await URLSession.shared.data(from: article.item.url),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 8_000_000,
              let html = String(data: data, encoding: .utf8), let text = PressLibrary.mainText(html) else { return false }
        library.update(article.id) { $0.page = text }
        return true
    }
}
