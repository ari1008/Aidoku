import Foundation

struct PaperVolume: Codable, Equatable, Identifiable {
    var id: String { isbn }
    let isbn: String
    var series: String
    var number: Int
    var added = Date()
    var borrower: String?
    var loanDate: Date?
    var digital: MangaIdentifier?
}

struct PaperCollection: Codable, Equatable {
    private(set) var volumes: [PaperVolume] = []

    func missing(in series: String) -> [Int] {
        let numbers = Set(volumes.filter { $0.series == series }.map(\.number))
        guard let low = numbers.min(), let high = numbers.max() else { return [] }
        return (low...high).filter { !numbers.contains($0) }
    }

    mutating func save(_ volume: PaperVolume) throws {
        guard BookScanList.accepts(volume.isbn),
              !volume.series.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (0...9999).contains(volume.number) else { throw CocoaError(.fileReadCorruptFile) }
        volumes.removeAll { $0.isbn == volume.isbn }
        volumes.append(volume)
    }

    mutating func remove(_ isbn: String) { volumes.removeAll { $0.isbn == isbn } }

    /// Links a volume to its series, unless the person already chose one.
    mutating func link(_ isbn: String, to series: MangaIdentifier) {
        guard let index = volumes.firstIndex(where: { $0.isbn == isbn && $0.digital == nil }) else { return }
        volumes[index].digital = series
    }

    static let key = "Library.paper.v1"

    /// Changes the saved collection, and leaves it alone when it cannot be read.
    @discardableResult
    static func edit(in defaults: UserDefaults = .standard, _ change: (inout Self) throws -> Void) -> Bool {
        do {
            let data = defaults.data(forKey: key) ?? Data()
            var books = data.isEmpty ? Self() : try JSONDecoder().decode(Self.self, from: data)
            try change(&books)
            defaults.set(try JSONEncoder().encode(books), forKey: key)
            return true
        } catch {
            return false
        }
    }

    mutating func merge(_ data: Data) throws {
        let imported = try JSONDecoder().decode(Self.self, from: data)
        var merged = self
        var seen = Set(volumes.map(\.isbn))
        for volume in imported.volumes where seen.insert(volume.isbn).inserted {
            try merged.save(volume)
        }
        self = merged
    }
}
