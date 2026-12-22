import AidokuRunner
import Foundation

/// One feed of a newspaper, shown as a series whose chapters are the articles.
struct PressChannel: Codable, Hashable, Identifiable {
    var title: String
    let url: URL
    var id: String { url.absoluteString }
}

extension AidokuRunner.Source {
    /// - Parameter channels: The feeds, encoded by `PressSourceRunner.encode`.
    static func press(key: String, name: String, channels: String) -> AidokuRunner.Source {
        let channels = PressSourceRunner.decode(channels)
        return .init(
            key: key,
            name: name,
            version: 1,
            languages: ["multi"],
            urls: channels.first?.url.host.flatMap { URL(string: "https://" + $0) }.map { [$0] } ?? [],
            contentRating: .safe,
            config: .init(languageSelectType: .single),
            staticListings: [.init(id: "feeds", name: NSLocalizedString("PRESS_FEEDS"))],
            runner: PressSourceRunner(key: key, channels: channels)
        )
    }
}

final class PressSourceRunner: AidokuRunner.Runner {
    static let sourceKeyPrefix = "press"
    @MainActor static let icon = PlatformImage.trackerIcon(symbol: "newspaper.fill", color: .systemTeal)

    let features = AidokuRunner.SourceFeatures(
        providesListings: true,
        providesHome: false,
        dynamicFilters: false,
        dynamicSettings: false,
        dynamicListings: false,
        processesPages: false,
        providesImageRequests: false,
        providesPageDescriptions: false,
        providesAlternateCovers: false,
        providesBaseUrl: false,
        handlesNotifications: false,
        handlesDeepLinks: false,
        handlesBasicLogin: false,
        handlesWebLogin: false
    )

    private let key: String
    private let channels: [PressChannel]
    private let archive: PressArchive

    init(key: String, channels: [PressChannel], archive: PressArchive = .shared) {
        self.key = key
        self.channels = channels
        self.archive = archive
    }

    static func encode(_ channels: [PressChannel]) throws -> String {
        String(bytes: try JSONEncoder().encode(channels), encoding: .utf8) ?? ""
    }

    static func decode(_ text: String) -> [PressChannel] {
        (try? JSONDecoder().decode([PressChannel].self, from: Data(text.utf8))) ?? []
    }

    func getMangaList(listing: AidokuRunner.Listing, page: Int) async throws -> AidokuRunner.MangaPageResult {
        .init(entries: channels.map(series), hasNextPage: false)
    }

    /// Finds the feeds by their name, or by the words of the articles already received.
    func getSearchMangaList(query: String?, page: Int, filters: [AidokuRunner.FilterValue]) async throws -> AidokuRunner.MangaPageResult {
        let words = PressLibrary.fold(query ?? "").split(separator: " ")
        var entries: [AidokuRunner.Manga] = []
        for channel in channels {
            let texts = [channel.title] + (await archive.items(channel.url)).map { $0.title + " " + $0.body }
            if texts.map(PressLibrary.fold).contains(where: { text in words.allSatisfy { text.contains($0) } }) {
                entries.append(series(channel))
            }
        }
        return .init(entries: entries, hasNextPage: false)
    }

    func getMangaUpdate(manga: AidokuRunner.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> AidokuRunner.Manga {
        guard let channel = channels.first(where: { $0.id == manga.key }) else { throw SourceError.message("SPACE_FAILED") }
        var result = needsDetails ? series(channel) : manga
        if needsChapters {
            result.chapters = try await refresh(channel).map {
                .init(key: $0.id, title: $0.title, dateUploaded: $0.date, url: $0.url)
            }
        }
        return result
    }

    func getPageList(manga: AidokuRunner.Manga, chapter: AidokuRunner.Chapter) async throws -> [AidokuRunner.Page] {
        guard let url = URL(string: manga.key), let item = await archive.items(url).first(where: { $0.id == chapter.key }) else {
            throw SourceError.message("SPACE_FAILED")
        }
        var body = item.body
        // many feeds only carry a summary: the public page can say more
        if let page = await Self.publicText(item.url), page.count > body.count { body = page }
        return [.init(content: .text(Self.markdown(title: item.title, body: body, link: item.url)))]
    }

    /// Received articles are kept, as feeds drop them after a few days. They also serve when the feed is out of reach.
    private func refresh(_ channel: PressChannel) async throws -> [FeedItem] {
        do {
            return try await archive.merge(try await Syndication.fetch(channel.url), into: channel.url)
        } catch {
            let items = await archive.items(channel.url)
            guard !items.isEmpty else { throw error }
            return items
        }
    }

    private func series(_ channel: PressChannel) -> AidokuRunner.Manga {
        .init(
            sourceKey: key, key: channel.id, title: channel.title,
            url: channel.url.host.flatMap { URL(string: "https://" + $0) },
            status: .ongoing, contentRating: .safe, viewer: .leftToRight
        )
    }

    private static func publicText(_ url: URL) async -> String? {
        guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 15)),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 8_000_000,
              let html = String(data: data, encoding: .utf8) else { return nil }
        return PressLibrary.mainText(html)
    }

    /// The reader takes Markdown, so the marks found in an article are escaped.
    static func markdown(title: String, body: String, link: URL) -> String {
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: #"([\\`*_{}\[\]<>#+\-!|~])"#, with: #"\\$1"#, options: .regularExpression)
        }
        return "# \(escape(title))\n\n\(escape(body))\n\n[\(escape(link.host ?? link.absoluteString))](\(link.absoluteString))"
    }
}

/// Articles received from each feed.
actor PressArchive {
    static let shared = PressArchive()
    static let limit = 300
    private let file: URL
    private var feeds: [String: [FeedItem]]?

    init(file: URL = FileManager.default.applicationSupportDirectory.appendingPathComponent("PressSources.json")) {
        self.file = file
    }

    func items(_ feed: URL) -> [FeedItem] {
        load()[feed.absoluteString] ?? []
    }

    func merge(_ new: [FeedItem], into feed: URL) throws -> [FeedItem] {
        var all = load()
        let items = Self.merge(new, into: all[feed.absoluteString] ?? [], now: Date())
        all[feed.absoluteString] = items
        feeds = all
        try JSONEncoder().encode(all).write(to: file, options: .atomic)
        return items
    }

    /// Latest articles first. One without a date takes the time it was first received.
    static func merge(_ new: [FeedItem], into old: [FeedItem], now: Date) -> [FeedItem] {
        var known = Dictionary(old.map { ($0.id, $0) }) { first, _ in first }
        for var item in new {
            item.date = item.date ?? known[item.id]?.date ?? now
            known[item.id] = item
        }
        return Array(known.values.sorted { ($0.date ?? now, $1.id) > ($1.date ?? now, $0.id) }.prefix(limit))
    }

    private func load() -> [String: [FeedItem]] {
        if let feeds { return feeds }
        let saved = (try? JSONDecoder().decode([String: [FeedItem]].self, from: Data(contentsOf: file))) ?? [:]
        feeds = saved
        return saved
    }
}
