import Foundation

/// A barcode that was scanned, and how far its search went.
struct BookScan: Codable, Equatable, Identifiable {
    struct Candidate: Codable, Hashable {
        let id: MangaIdentifier
        let title: String
    }

    enum Status: Codable, Equatable {
        /// The catalogs come next.
        case waiting
        /// The title is known, the sources come next.
        case searching
        /// No catalog knows the code.
        case unknown
        /// A catalog did not answer.
        case unreachable
        /// A comic, which only Metron knows.
        case needsToken
        /// No source has the series, but `silent` of them did not answer.
        case noSource(silent: Int)
        /// Nothing proves that one of these is the right series.
        case choice([Candidate])
        case linked(Candidate)
    }

    var id: String { code }
    let code: String
    var date = Date()
    var book: BookLookup.Edition?
    var status = Status.waiting
    /// What the scan itself added, which undoing it takes away.
    var addedVolume = false
    var addedSeries = false

    var isPending: Bool { status == .waiting || status == .searching }

    /// Whether a new search could help.
    var isMissing: Bool {
        switch status {
            case .unknown, .unreachable, .needsToken, .noSource: true
            case .waiting, .searching, .choice, .linked: false
        }
    }

    /// Goes back to the step that failed.
    mutating func retry() {
        guard isMissing else { return }
        status = book == nil ? .waiting : .searching
    }
}

/// The scanned barcodes, kept until the person removes them.
struct BookScanList: Codable, Equatable {
    static let key = "Library.scans.v1"
    private(set) var scans: [BookScan] = []

    static func load(from defaults: UserDefaults = .standard) -> Self {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
    }

    static func accepts(_ code: String) -> Bool {
        BookLookup.isValidISBN(code) || CatalogueSearch.upc(code) != nil
    }

    subscript(code: String) -> BookScan? { scans.first { $0.code == code } }

    /// - Returns: False for a code that is already there, or that is not on a book.
    mutating func add(_ code: String) -> Bool {
        guard Self.accepts(code), self[code] == nil else { return false }
        scans.insert(BookScan(code: code), at: 0)
        return true
    }

    mutating func update(_ code: String, _ change: (inout BookScan) -> Void) {
        guard let index = scans.firstIndex(where: { $0.code == code }) else { return }
        change(&scans[index])
    }

    mutating func remove(_ code: String) { scans.removeAll { $0.code == code } }

    mutating func retryAll() {
        for index in scans.indices { scans[index].retry() }
    }
}
