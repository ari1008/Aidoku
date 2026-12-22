import Foundation

enum TitleMatch {
    struct Identity: Hashable {
        let title: String
        let authors: [String]

        init?(title: String, authors: [String]?) {
            self.title = normalized(title)
            self.authors = (authors ?? []).map(normalized).filter { !$0.isEmpty }.sorted()
            guard !self.title.isEmpty, !self.authors.isEmpty else { return nil }
        }
    }

    static func normalized(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }

    static func score(_ title: String, query: String) -> Int {
        let text = normalized(title)
        let term = normalized(query)
        guard !term.isEmpty else { return 0 }
        if text == term { return 4 }
        if text.hasPrefix(term) { return 3 }
        if text.contains(term) { return 2 }
        guard term.count >= 4, abs(text.count - term.count) <= 1 else { return 0 }
        let short = Array(term.count < text.count ? term : text)
        let long = Array(term.count < text.count ? text : term)
        let mismatch = short.indices.first { short[$0] != long[$0] } ?? short.count
        let skip = short.count == long.count ? 1 : 0
        return short.dropFirst(mismatch + skip).elementsEqual(long.dropFirst(mismatch + 1)) ? 1 : 0
    }
}
