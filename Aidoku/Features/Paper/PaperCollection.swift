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
        guard BookLookup.isValidISBN(volume.isbn),
              !volume.series.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (0...9999).contains(volume.number) else { throw CocoaError(.fileReadCorruptFile) }
        volumes.removeAll { $0.isbn == volume.isbn }
        volumes.append(volume)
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
