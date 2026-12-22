@testable import Aidoku
import Testing

struct TitleMatchTests {
    @Test func normalizationAndRanking() {
        #expect(TitleMatch.score("L’Attaque des Titans", query: "lattaque des titans") == 4)
        #expect(TitleMatch.score("Été", query: "ete") == 4)
        #expect(TitleMatch.score("Naruto", query: "narutp") == 1)
        #expect(TitleMatch.score("Naruto", query: "naruo") == 1)
        #expect(TitleMatch.score("Naruto", query: "Bleach") == 0)
    }

    @Test func conservativeIdentity() {
        #expect(TitleMatch.Identity(title: "Solo", authors: nil) == nil)
        let first = TitleMatch.Identity(title: "One Piece", authors: ["Oda"])
        #expect(first == TitleMatch.Identity(title: "ONE PIECE", authors: ["ODA"]))
        #expect(first != TitleMatch.Identity(title: "One Piece", authors: ["Other"]))
    }
}
