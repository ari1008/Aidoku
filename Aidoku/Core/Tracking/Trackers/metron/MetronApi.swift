import Foundation

struct MetronPage<Item: Decodable>: Decodable {
    let next: String?
    let results: [Item]
}

struct MetronSeries: Decodable {
    struct Publisher: Decodable { let name: String }

    let id: Int
    /// Name with the first year, only in lists.
    let series: String?
    let yearEnd: Int?
    let issueCount: Int?
    let publisher: Publisher?

    enum CodingKeys: String, CodingKey {
        case id, series, publisher
        case yearEnd = "year_end"
        case issueCount = "issue_count"
    }
}

struct MetronIssue: Decodable {
    let id: Int
    let number: String
}

struct MetronCollectionItem: Decodable {
    let id: Int
    let issue: MetronIssue
    let rating: Int?
}

struct Scrobble: Encodable {
    let issueID: Int
    let dateRead: String
    var rating: Int?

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

    static func path(_ endpoint: String, _ query: KeyValuePairs<String, String>) -> String {
        var components = URLComponents()
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        // servers read a plus sign as a space
        let encoded = (components.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        return endpoint + "?" + encoded
    }

    @discardableResult
    func request(path: String, token: String, method: String = "POST", body: Data? = nil) async throws -> Data {
        guard Date() >= resumeAfter else { throw Failure.limited }
        guard !token.isEmpty, let url = URL(string: "https://metron.cloud/api/" + path) else { throw Failure.unavailable }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("Liseron/2", forHTTPHeaderField: "User-Agent")
        if let body {
            request.httpMethod = method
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
