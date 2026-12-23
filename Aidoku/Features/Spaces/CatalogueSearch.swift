import SwiftUI

enum CatalogueSearch {
    static func upc(_ value: String) -> String? {
        let digits = value.count == 13 && value.first == "0" ? String(value.dropFirst()) : value
        guard digits.utf8.count == 12, digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        let sum = digits.utf8.enumerated().reduce(0) { $0 + Int($1.element - 48) * ($1.offset.isMultiple(of: 2) ? 3 : 1) }
        return sum.isMultiple(of: 10) ? digits : nil
    }

    static func titles(_ value: String, publisher: Bool) async throws -> [String] {
        let field = publisher ? "bib.publisher" : "bib.author"
        let term = value.replacingOccurrences(of: "\"", with: " ")
        var url = URLComponents(string: "https://catalogue.bnf.fr/api/SRU")
        url?.queryItems = [
            .init(name: "operation", value: "searchRetrieve"),
            .init(name: "version", value: "1.2"),
            .init(name: "query", value: "\(field) all \"\(term)\""),
            .init(name: "maximumRecords", value: "40"),
            .init(name: "recordSchema", value: "unimarcxchange")
        ]
        guard let endpoint = url?.url else { throw URLError(.badURL) }
        let (data, response) = try await URLSession.shared.data(from: endpoint)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try CatalogueRecords().read(data)
    }

    static func comic(_ code: String, token: String) async throws -> BookLookup.Edition? {
        struct Response: Decodable {
            struct Issue: Decodable {
                struct Series: Decodable { let name: String }
                let series: Series
                let number: String?
            }
            let results: [Issue]
        }
        guard let upc = upc(code) else { throw URLError(.badURL) }
        let data = try await MetronClient.shared.request(path: "issue/?upc_starts_with=" + upc, token: token)
        return try JSONDecoder().decode(Response.self, from: data).results.first.map {
            .init(titles: [$0.series.name], number: $0.number.flatMap(Int.init))
        }
    }
}

final class CatalogueRecords: NSObject, XMLParserDelegate {
    private var titles: [String] = []
    private var current: UnimarcTitleParser?

    func read(_ data: Data) throws -> [String] {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = self
        guard parser.parse() else { throw URLError(.cannotParseResponse) }
        return titles
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String]
    ) {
        if name == "recordData" { current = UnimarcTitleParser() }
        current?.parser(parser, didStartElement: name, namespaceURI: namespaceURI, qualifiedName: qualifiedName, attributes: attributes)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        current?.parser(parser, foundCharacters: string)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        current?.parser(parser, didEndElement: name, namespaceURI: namespaceURI, qualifiedName: qualifiedName)
        if name == "recordData" {
            if let title = current?.resolvedTitle, !titles.contains(title) { titles.append(title) }
            current = nil
        }
    }
}

struct CatalogueView: View {
    let search: (String) -> Void
    @State private var query = ""
    @State private var publisher = false
    @State private var results: [String] = []
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        List {
            Section("BnF") {
                Picker("SEARCH", selection: $publisher) {
                    Text("SPACE_AUTHOR").tag(false)
                    Text("SPACE_PUBLISHER").tag(true)
                }.pickerStyle(.segmented)
                TextField("SEARCH", text: $query)
                Button("SEARCH") {
                    lookup { try await CatalogueSearch.titles(query, publisher: publisher) }
                }.disabled(query.isEmpty || busy)
                if !publisher {
                    Button("SPACE_ALL_SOURCES") { search(query) }.disabled(query.isEmpty)
                }
            }
            Section("SPACE_STACK") {
                NavigationLink("SCANS") { BookScansView(search: search) }
            }
            if busy { ProgressView() }
            if !message.isEmpty { Text(message) }
            ForEach(results, id: \.self) { title in
                Button(title) { search(title) }
            }
        }
        .navigationTitle("SPACE_DISCOVER")
    }

    private func lookup(_ action: @escaping @MainActor () async throws -> [String]) {
        busy = true
        message = ""
        results = []
        Task { @MainActor in
            defer { busy = false }
            do {
                results = try await action().reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
                if results.isEmpty { message = NSLocalizedString("BOOK_NOT_FOUND") }
            } catch MetronClient.Failure.limited {
                message = NSLocalizedString("SPACE_LIMIT")
            } catch {
                message = NSLocalizedString("SPACE_FAILED")
            }
        }
    }
}
