import Foundation

/// Tracking details kept on the device, for what a service does not store.
struct SavedTrack: Codable, Equatable {
    var score: Int?
    var status: Int?
    var chapter: Float?
    var volume: Int?
    var started: Date?
    var finished: Date?

    mutating func apply(_ update: TrackUpdate) {
        if let score = update.score { self.score = score == 0 ? nil : score }
        if let status = update.status { self.status = status.rawValue }
        if let chapter = update.lastReadChapter { self.chapter = chapter }
        if let volume = update.lastReadVolume { self.volume = volume }
        // the tracking sheet clears a date by sending 1970
        if let date = update.startReadDate { started = date.timeIntervalSince1970 == 0 ? nil : date }
        if let date = update.finishReadDate { finished = date.timeIntervalSince1970 == 0 ? nil : date }
    }

    var state: TrackState {
        TrackState(
            score: score, status: status.map { TrackStatus($0) }, lastReadChapter: chapter, lastReadVolume: volume,
            startReadDate: started, finishReadDate: finished
        )
    }
}

actor TrackStore {
    static let shared = TrackStore()
    private static let key = "Library.tracking.v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func all() -> [String: SavedTrack] {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: SavedTrack].self, from: $0) } ?? [:]
    }

    func track(_ id: String) -> SavedTrack? {
        all()[id]
    }

    func update(_ id: String, _ change: (inout SavedTrack) -> Void) throws {
        var tracks = all()
        change(&tracks[id, default: SavedTrack()])
        defaults.set(try JSONEncoder().encode(tracks), forKey: Self.key)
    }
}
