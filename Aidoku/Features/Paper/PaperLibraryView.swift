import SwiftUI
import UniformTypeIdentifiers

private struct PaperDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let contents: Data

    init(data: Data) { contents = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        contents = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: contents)
    }
}

struct PaperLibraryView: View {
    @AppStorage(PaperCollection.key) private var data = Data()
    @State private var draft: PaperVolume?
    @State private var importing = false
    @State private var exporting = false
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    init(volume: PaperVolume? = nil) {
        _draft = State(initialValue: volume)
    }

    static func find(_ isbn: String) -> PaperVolume? {
        guard let data = UserDefaults.standard.data(forKey: PaperCollection.key) else { return nil }
        return try? JSONDecoder().decode(PaperCollection.self, from: data).volumes.first { $0.isbn == isbn }
    }

    private var books: PaperCollection? {
        data.isEmpty ? PaperCollection() : try? JSONDecoder().decode(PaperCollection.self, from: data)
    }

    var body: some View {
        NavigationView {
            List {
                if let books {
                    let rules = HiddenLibrary.onScreen()
                    let visible = books.volumes.filter { $0.digital.map(rules.contains) != true }
                    let groups = Dictionary(grouping: visible, by: \.series)
                    ForEach(groups.keys.sorted(), id: \.self) { title in
                        Section(title) {
                            ForEach((groups[title] ?? []).sorted { $0.number < $1.number }) { volume in
                                Button {
                                    draft = volume
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text("#\(volume.number) · \(volume.isbn)")
                                        Text(volume.added, style: .date).font(.caption)
                                        if let name = volume.borrower { Text(name).font(.caption) }
                                        if let date = volume.loanDate { Text(date, style: .date).font(.caption) }
                                    }
                                }
                            }
                            let gaps = books.missing(in: title)
                            if !gaps.isEmpty {
                                Text(NSLocalizedString("PAPER_GAPS") + " " + gaps.map(String.init).joined(separator: ", "))
                            }
                        }
                    }
                } else {
                    Text("PAPER_ERROR")
                }
                Section {
                    Button("PAPER_IMPORT") { importing = true }
                    Button("PAPER_EXPORT") { exporting = true }.disabled(data.isEmpty)
                }
            }
            .navigationTitle("PAPER_LIBRARY")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("DONE") { dismiss() }
                }
            }
            .sheet(item: $draft) { item in
                PaperEditor(volume: item) { volume in
                    guard var updated = books else { throw CocoaError(.fileReadCorruptFile) }
                    try updated.save(volume)
                    data = try JSONEncoder().encode(updated)
                }
            }
            .fileExporter(isPresented: $exporting, document: PaperDocument(data: data), contentType: .json, defaultFilename: "Collection") {
                if case .failure = $0 { failed = true }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    guard var updated = books else { throw CocoaError(.fileReadCorruptFile) }
                    try updated.merge(Data(contentsOf: url))
                    data = try JSONEncoder().encode(updated)
                } catch {
                    failed = true
                }
            }
            .alert("PAPER_ERROR", isPresented: $failed) { Button("OK") {} }
        }
        .navigationViewStyle(.stack)
    }
}

private struct PaperEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var volume: PaperVolume
    @State private var failed = false
    @State private var options: [MangaInfo] = []
    let save: (PaperVolume) throws -> Void

    var body: some View {
        NavigationView {
            Form {
                Text(volume.isbn)
                TextField("PAPER_SERIES", text: $volume.series)
                TextField("PAPER_NUMBER", value: $volume.number, format: .number).keyboardType(.numberPad)
                Picker("PAPER_LINK", selection: $volume.digital) {
                    Text("PAPER_NO_LINK").tag(nil as MangaIdentifier?)
                    ForEach(options, id: \.id) { item in
                        Text((item.title ?? "") + " · " + item.id.sourceKey).tag(Optional(item.id))
                    }
                }
                Toggle("PAPER_LOAN", isOn: Binding(
                    get: { volume.loanDate != nil },
                    set: { volume.loanDate = $0 ? Date() : nil; volume.borrower = nil }
                ))
                if volume.loanDate != nil {
                    TextField("PAPER_WHO", text: Binding(get: { volume.borrower ?? "" }, set: { volume.borrower = $0 }))
                    DatePicker("PAPER_SINCE", selection: Binding(
                        get: { volume.loanDate ?? Date() }, set: { volume.loanDate = $0 }
                    ), displayedComponents: .date)
                }
            }
            .task {
                let db = CoreDataManager.shared
                let rules = HiddenLibrary.onScreen()
                options = db.getLibraryManga(context: db.context).compactMap { object in
                    guard let manga = object.manga, !rules.contains(manga.identifier) else { return nil }
                    return MangaInfo(id: manga.identifier, title: manga.title)
                }.sorted { ($0.title ?? "") < ($1.title ?? "") }
            }
            .navigationTitle("PAPER_OWN")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("CANCEL") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("SAVE") {
                        do {
                            try save(volume)
                            dismiss()
                        } catch {
                            failed = true
                        }
                    }
                }
            }
            .alert("PAPER_ERROR", isPresented: $failed) { Button("OK") {} }
        }
        .navigationViewStyle(.stack)
    }
}
