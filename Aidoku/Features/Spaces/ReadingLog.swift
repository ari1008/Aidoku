import CoreData
import Foundation

struct ReadingLog: Codable, Identifiable {
    var id = UUID()
    let title: String
    let type: SeriesType
    let number: Int
    let date: Date
    let paper: Bool
    var series: MangaIdentifier?

    static func csv(_ rows: [Self]) -> String {
        let formatter = ISO8601DateFormatter()
        let lines = rows.map { row in
            "\(csvText(row.title)),\(row.type.rawValue),\(row.number),\(formatter.string(from: row.date)),\(row.paper)"
        }
        return (["title,type,number,date,paper"] + lines).joined(separator: "\r\n")
    }

    /// Quoted text that spreadsheets do not run as a formula.
    static func csvText(_ text: String) -> String {
        var text = text.replacingOccurrences(of: "\"", with: "\"\"")
        if let first = text.trimmingCharacters(in: .whitespacesAndNewlines).first, "=+-@".contains(first) {
            text = "'" + text
        }
        return "\"\(text)\""
    }

    static func interval(of year: Int, calendar: Calendar = .current) -> DateInterval? {
        calendar.date(from: DateComponents(year: year, month: 7, day: 1)).flatMap { calendar.dateInterval(of: .year, for: $0) }
    }

    /// Chapters finished in the app during the year, by series type. Hidden series are left out.
    static func chapters(in year: Int) async -> [SeriesType: Int] {
        guard let interval = interval(of: year) else { return [:] }
        return await CoreDataManager.shared.container.performBackgroundTask { context in
            let request = NSFetchRequest<HistoryObject>(entityName: "History")
            request.predicate = NSPredicate(
                format: "completed == YES AND dateRead >= %@ AND dateRead < %@", interval.start as NSDate, interval.end as NSDate
            )
            let hidden = HiddenLibrary.onScreen()
            let types = SeriesTypes.load()
            let history = ((try? context.fetch(request)) ?? []).map { MangaIdentifier(sourceKey: $0.sourceId, mangaKey: $0.mangaId) }
            var result: [SeriesType: Int] = [:]
            for (id, rows) in Dictionary(grouping: history, by: { $0 }) where !hidden.contains(id) {
                let viewer = CoreDataManager.shared.getManga(mangaId: id, context: context)?.viewer ?? 0
                result[types.resolve(id, viewer: viewer), default: 0] += rows.count
            }
            return result
        }
    }

    static func year(_ year: Int, in rows: [Self], calendar: Calendar = .current) -> [Self] {
        rows.filter { calendar.component(.year, from: $0.date) == year }
    }
}
