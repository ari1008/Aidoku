import SwiftUI
import UniformTypeIdentifiers
import AVFoundation

struct ShelfEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var author = ""
    var position = 0
    var pages = 0
    var file: String?

    var fraction: Double {
        guard pages > 0 else { return 0 }
        return max(0, min(1, Double(position) / Double(pages)))
    }
}

/// What is selected when the notes open.
struct Quote: Identifiable {
    let id = UUID()
    var text = ""
    var locator: String?
}

struct Notebook: View {
    let reference: String
    let title: String
    @State var excerpt = ""
    /// Position of the excerpt in a book.
    var locator: String?
    @State private var comment = ""
    @AppStorage(ClipStore.key) private var data = Data()
    @State private var exporting = false
    @State private var error = false
    private var clips: [Clip] { ClipStore.decode(data) }
    private var selected: [Clip] { clips.filter { $0.reference == reference } }

    var body: some View {
        Form {
            Section("CLIP_QUOTE") { TextEditor(text: $excerpt).frame(minHeight: 90) }
            Section("CLIP_NOTE") { TextEditor(text: $comment).frame(minHeight: 90) }
            Button("SAVE") {
                var clip = Clip(reference: reference, title: title, excerpt: excerpt, comment: comment)
                if !excerpt.isEmpty { clip.locator = locator }
                attempt { try ClipStore.add(clip) }
                excerpt = ""
                comment = ""
            }.disabled(excerpt.isEmpty && comment.isEmpty)
            ForEach(selected) { clip in
                VStack(alignment: .leading) {
                    Text(clip.excerpt).foregroundColor(.secondary)
                    Text(clip.comment)
                }
                .swipeActions {
                    Button(role: .destructive) { attempt { try ClipStore.remove(clip) } } label: { Image(systemName: "trash") }
                }
            }
            Button("CLIP_EXPORT") { exporting = true }.disabled(selected.isEmpty)
        }
        .navigationTitle(title)
        .fileExporter(
            isPresented: $exporting,
            document: SpaceDocument(Data(selected.map(\.markdown).joined(separator: "\n").utf8)),
            contentType: UTType(filenameExtension: "md") ?? .plainText,
            defaultFilename: "Liseron.md"
        ) { if case .failure = $0 { error = true } }
        .alert("SPACE_FAILED", isPresented: $error) { Button("OK") {} }
    }

    private func attempt(_ change: () throws -> Void) {
        do { try change() } catch { self.error = true }
    }
}

struct Bookshelf: View {
    private static let key = "Library.books.v3"
    @AppStorage(Self.key) private var data = Data()
    @State private var title = ""
    @State private var author = ""
    @State private var importing = false
    @State private var error = false

    private var books: [ShelfEntry] {
        (try? JSONDecoder().decode([ShelfEntry].self, from: data)) ?? []
    }

    var body: some View {
        List {
            NavigationLink("OPDS") { OpdsView { book in store([book] + books) } }
            Button("EPUB_IMPORT") { importing = true }
                .fileImporter(isPresented: $importing, allowedContentTypes: [.epub]) { result in
                    do {
                        store([try EpubFiles.add(result.get())] + books)
                    } catch {
                        self.error = true
                    }
                }
            Section("BOOK_ADD") {
                TextField("BOOK_TITLE", text: $title)
                TextField("SPACE_AUTHOR", text: $author)
                Button("SAVE") {
                    store([ShelfEntry(title: title, author: author)] + books)
                    title = ""
                    author = ""
                }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            ForEach(books) { item in
                NavigationLink {
                    BookProgress(item: item) { updated in
                        store(books.map { $0.id == updated.id ? updated : $0 })
                    }
                } label: {
                    VStack(alignment: .leading) {
                        Text(item.title).font(.headline)
                        Text(item.author).font(.caption)
                        ProgressView(value: item.fraction)
                    }
                }
            }.onDelete { offsets in
                offsets.map { books[$0] }.forEach(EpubFiles.remove)
                var rows = books
                rows.remove(atOffsets: offsets)
                store(rows)
            }
        }
        .navigationTitle("SPACE_BOOKS")
        .alert("SPACE_FAILED", isPresented: $error) { Button("OK") {} }
    }

    static func load() -> [ShelfEntry] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([ShelfEntry].self, from: $0) } ?? []
    }

    /// Adds a book from outside the view, such as an import running in the background.
    static func insert(_ book: ShelfEntry) throws {
        let defaults = UserDefaults.standard
        let books = try defaults.data(forKey: key).map { try JSONDecoder().decode([ShelfEntry].self, from: $0) } ?? []
        defaults.set(try JSONEncoder().encode([book] + books), forKey: key)
    }

    private func store(_ rows: [ShelfEntry]) {
        guard let encoded = try? JSONEncoder().encode(rows) else { error = true; return }
        data = encoded
    }
}

private struct BookProgress: View {
    @State var item: ShelfEntry
    let save: (ShelfEntry) -> Void
    @State private var reading = false

    var body: some View {
        Form {
            if item.file != nil {
                Button("EPUB_OPEN") { reading = true }
                    .fullScreenCover(isPresented: $reading) { EpubReader(book: item) }
            }
            TextField("BOOK_TITLE", text: $item.title)
            TextField("SPACE_AUTHOR", text: $item.author)
            Section("BOOK_CURRENT") {
                TextField("BOOK_CURRENT", value: $item.position, format: .number).keyboardType(.numberPad)
            }
            Section("BOOK_PAGES") {
                TextField("BOOK_PAGES", value: $item.pages, format: .number).keyboardType(.numberPad)
                ProgressView(value: item.fraction)
            }
            NavigationLink("CLIP_NOTE") {
                Notebook(reference: item.id.uuidString, title: item.title + " · \(item.position)")
            }
        }
        .navigationTitle(item.title)
        .onChange(of: item) { updated in save(updated) }
    }
}
