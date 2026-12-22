@testable import Aidoku
import Testing

struct NotebookTests {
    @Test func progress() {
        #expect(ShelfEntry(title: "x").fraction == 0)
        #expect(ShelfEntry(title: "x", position: 99, pages: 50).fraction == 1)
        #expect(ShelfEntry(title: "x", position: 5, pages: 20).fraction == 0.25)
    }

    @Test func multilineQuote() {
        let clip = Clip(reference: "x", title: "Test", excerpt: "a\nb", comment: "c")
        #expect(clip.markdown.contains("> a\n> b"))
    }
}
