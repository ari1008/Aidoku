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
            var title = row.title.replacingOccurrences(of: "\"", with: "\"\"")
            if let first = title.trimmingCharacters(in: .whitespacesAndNewlines).first, "=+-@".contains(first) {
                title = "'" + title
            }
            return "\"\(title)\",\(row.type.rawValue),\(row.number),\(formatter.string(from: row.date)),\(row.paper)"
        }
        return (["title,type,number,date,paper"] + lines).joined(separator: "\r\n")
    }

    static func year(_ year: Int, in rows: [Self], calendar: Calendar = .current) -> [Self] {
        rows.filter { calendar.component(.year, from: $0.date) == year }
    }
}

struct Scrobble: Encodable {
    let issueID: Int
    let dateRead: String
    let rating: Int

    enum CodingKeys: String, CodingKey {
        case issueID = "issue_id"
        case dateRead = "date_read"
        case rating
    }
}

actor MetronClient {
    static let shared = MetronClient()
    private var resumeAfter = Date.distantPast
    enum Failure: Error { case limited, unavailable }

    func request(path: String, token: String, body: Data? = nil) async throws -> Data {
        guard Date() >= resumeAfter else { throw Failure.limited }
        guard !token.isEmpty, let url = URL(string: "https://metron.cloud/api/" + path) else { throw Failure.unavailable }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("Liseron/2 (github.com/ari1008/Aidoku)", forHTTPHeaderField: "User-Agent")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.unavailable }
        if http.statusCode == 429 {
            let delay = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 60
            resumeAfter = Date().addingTimeInterval(max(1, delay))
            throw Failure.limited
        }
        guard (200..<300).contains(http.statusCode) else { throw Failure.unavailable }
        return data
    }
}
