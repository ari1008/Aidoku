import AidokuRunner
import Foundation

/// Metron tracker, for comics. Metron records each issue read with its date and rating,
/// but nothing about the series itself: status and dates stay on the device.
final class MetronTracker: Tracker {
    let id = "metron"
    let name = "Metron"
    let icon: PlatformImage? = .trackerIcon(symbol: "bolt.fill", color: .systemIndigo)

    var isLoggedIn: Bool { MetronToken.load() != nil }

    func getTrackerInfo() -> TrackerInfo {
        .init(
            supportedStatuses: TrackStatus.defaultStatuses,
            scoreType: .optionList,
            scoreOptions: (1...5).map { (String(repeating: "★", count: $0), $0) }
        )
    }

    /// Checks the token with the service before keeping it.
    func login(token: String) async throws {
        try await MetronClient.shared.request(path: "series_type/", token: token)
        try MetronToken.save(token)
    }

    func logout() {
        MetronToken.remove()
    }

    /// Issues read before are not sent: Metron would date them all from today.
    func register(trackId: String, highestChapterRead: Float?, earliestReadDate: Date?) async throws -> String? {
        try await TrackStore.shared.update(key(trackId)) { track in
            if track.status == nil {
                track.status = (earliestReadDate == nil ? TrackStatus.planning : .reading).rawValue
            }
            track.started = track.started ?? earliestReadDate
        }
        return nil
    }

    func update(trackId: String, update: TrackUpdate) async throws {
        if let number = update.lastReadChapter ?? update.lastReadVolume.map(Float.init), number > 0 {
            try await read(number, series: trackId, rating: update.score)
        } else if let rating = update.score, rating > 0, let last = Self.last(try await readItems(series: trackId)) {
            try await MetronClient.shared.request(
                path: "collection/\(last.id)/", token: token(), method: "PATCH", body: JSONEncoder().encode(["rating": rating])
            )
        }
        try await TrackStore.shared.update(key(trackId)) { $0.apply(update) }
    }

    func getState(trackId: String) async throws -> TrackState {
        let series: MetronSeries = try await get("series/\(trackId)/")
        let last = Self.last(try await readItems(series: trackId))
        let saved = await TrackStore.shared.track(key(trackId))
        return TrackState(
            score: last?.rating ?? saved?.score,
            status: saved?.status.map { TrackStatus($0) } ?? (last == nil ? .planning : .reading),
            lastReadChapter: last.flatMap { Float($0.issue.number) },
            // the count of a running series is not its end
            totalChapters: series.yearEnd == nil ? nil : series.issueCount,
            startReadDate: saved?.started,
            finishReadDate: saved?.finished
        )
    }

    func getUrl(trackId: String) -> URL? {
        URL(string: "https://metron.cloud/series/\(trackId)/")
    }

    func search(for manga: AidokuRunner.Manga, includeNsfw: Bool) async throws -> [TrackSearchItem] {
        try await search(title: Self.query(manga.title), includeNsfw: includeNsfw)
    }

    func search(title: String, includeNsfw: Bool) async throws -> [TrackSearchItem] {
        let page: MetronPage<MetronSeries> = try await get(MetronClient.path("series/", ["q": title]))
        return page.results.map {
            TrackSearchItem(id: String($0.id), title: $0.series, description: $0.publisher?.name, type: .comic, tracked: false)
        }
    }
}

extension MetronTracker {
    enum Failure: Error { case loggedOut, unknownIssue }

    /// Metron looks for every word in the name, which has no year or edition in parentheses.
    static func query(_ title: String) -> String {
        let name = title.replacingOccurrences(of: #"\s*[(\[][^)\]]*[)\]]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? title : name
    }

    /// Issue number as Metron writes it: 12, or 1.5.
    static func number(_ value: Float) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }

    /// The highest issue read. Numbers such as "Annual 1" have no place in the order.
    static func last(_ items: [MetronCollectionItem]) -> MetronCollectionItem? {
        items.filter { Float($0.issue.number) != nil }.max { (Float($0.issue.number) ?? 0) < (Float($1.issue.number) ?? 0) }
    }

    private func key(_ trackId: String) -> String { id + "." + trackId }

    private func token() throws -> String {
        guard let token = MetronToken.load() else { throw Failure.loggedOut }
        return token
    }

    private func get<Value: Decodable>(_ path: String) async throws -> Value {
        try JSONDecoder().decode(Value.self, from: await MetronClient.shared.request(path: path, token: token()))
    }

    private func readItems(series: String) async throws -> [MetronCollectionItem] {
        var items: [MetronCollectionItem] = []
        var number = 1
        while true {
            let page: MetronPage<MetronCollectionItem> = try await get(
                MetronClient.path("collection/", ["issue__series": series, "is_read": "true", "page": String(number)])
            )
            items += page.results
            guard page.next != nil else { return items }
            number += 1
        }
    }

    /// Sends one reading. An issue already read is left alone, or Metron would count it twice.
    private func read(_ value: Float, series: String, rating: Int?) async throws {
        let number = Self.number(value)
        guard !(try await readItems(series: series)).contains(where: { $0.issue.number == number }) else { return }
        let page: MetronPage<MetronIssue> = try await get(MetronClient.path("issue/", ["series_id": series, "number": number]))
        guard let issue = page.results.first else { throw Failure.unknownIssue }
        let scrobble = Scrobble(
            issueID: issue.id, dateRead: ISO8601DateFormatter().string(from: Date()), rating: rating.flatMap { $0 > 0 ? $0 : nil }
        )
        try await MetronClient.shared.request(path: "collection/scrobble/", token: token(), body: JSONEncoder().encode(scrobble))
    }
}
