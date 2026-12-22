import SwiftUI
import ReadiumShared
import ReadiumNavigator
import ReadiumStreamer

enum EpubFiles {
    static var folder: URL { FileManager.default.documentDirectory.appendingPathComponent("Books", isDirectory: true) }

    static func local(_ entry: ShelfEntry) -> URL {
        folder.appendingPathComponent(entry.id.uuidString + ".epub")
    }

    /// Deletes the imported file with its saved position and highlights.
    static func remove(_ entry: ShelfEntry) {
        guard entry.file != nil else { return }
        try? FileManager.default.removeItem(at: local(entry))
        let key = positionKey(entry)
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.removeObject(forKey: key + ".marks")
    }

    static func positionKey(_ entry: ShelfEntry) -> String { "Library.epub." + entry.id.uuidString }

    static func add(_ url: URL, title: String? = nil) throws -> ShelfEntry {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let manager = FileManager.default
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink == false else { throw CocoaError(.fileReadCorruptFile) }
        var entry = ShelfEntry(title: title ?? url.deletingPathExtension().lastPathComponent)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = local(entry)
        try manager.copyItem(at: url, to: file)
        entry.file = file.lastPathComponent
        return entry
    }
}

private struct NavigatorContainer: UIViewControllerRepresentable {
    let navigator: EPUBNavigatorViewController
    func makeUIViewController(context: Context) -> EPUBNavigatorViewController { navigator }
    func updateUIViewController(_ controller: EPUBNavigatorViewController, context: Context) {}
}

/// Publishes the synthesizer state, which Readium only reports through a delegate.
private final class SpeechState: ObservableObject, PublicationSpeechSynthesizerDelegate {
    @Published var speaking = false
    @Published var position: Locator?

    func publicationSpeechSynthesizer(
        _ synthesizer: PublicationSpeechSynthesizer, stateDidChange state: PublicationSpeechSynthesizer.State
    ) {
        if case let .playing(utterance, _) = state {
            if position != utterance.locator { position = utterance.locator }
            speaking = true
        } else {
            speaking = false
        }
    }

    func publicationSpeechSynthesizer(
        _ synthesizer: PublicationSpeechSynthesizer, utterance: PublicationSpeechSynthesizer.Utterance,
        didFailWithError error: PublicationSpeechSynthesizer.Error
    ) {
        synthesizer.stop()
    }
}

struct EpubReader: View {
    let book: ShelfEntry
    /// Opens there instead of the saved position, which then stays as it is.
    var start: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var reader: EPUBNavigatorViewController?
    @State private var voice: PublicationSpeechSynthesizer?
    @StateObject private var speech = SpeechState()
    @State private var removing: String?
    @State private var quote: Quote?
    @State private var failed = false
    @AppStorage("Library.epubSize") private var scale: Double = 1
    @AppStorage("Library.epubDark") private var dark = false
    @AppStorage("Library.epubSerif") private var serif = true

    private var key: String { EpubFiles.positionKey(book) }

    private var preferences: EPUBPreferences {
        var settings = EPUBPreferences()
        settings.fontSize = scale
        settings.fontFamily = serif ? .serif : .sansSerif
        settings.theme = dark ? .dark : .light
        return settings
    }

    var body: some View {
        VStack {
            HStack {
                Button("DONE") { savePosition(); dismiss() }
                Spacer()
                Button {
                    if speech.speaking { voice?.stop() } else { voice?.start(from: reader?.currentLocation) }
                } label: { Image(systemName: speech.speaking ? "stop.fill" : "speaker.wave.2") }
                .disabled(voice == nil)
                Button { annotate() } label: { Image(systemName: "highlighter") }
                Menu {
                    Button("A+") { scale = min(3, scale + 0.1) }
                    Button("A−") { scale = max(0.6, scale - 0.1) }
                    Toggle("EPUB_SERIF", isOn: $serif)
                    Toggle("EPUB_DARK", isOn: $dark)
                } label: { Image(systemName: "textformat.size") }
            }.padding(.horizontal)
            if let reader {
                NavigatorContainer(navigator: reader)
                HStack {
                    Button { Task { _ = await reader.goBackward(options: .init()) } } label: { Image(systemName: "chevron.left") }
                    Spacer()
                    Text(book.title).font(.caption).lineLimit(1)
                    Spacer()
                    Button { Task { _ = await reader.goForward(options: .init()) } } label: { Image(systemName: "chevron.right") }
                }.padding(.horizontal)
            } else if failed {
                Text("EPUB_ERROR")
                Spacer()
            } else {
                ProgressView()
                Spacer()
            }
        }
        .task { await load() }
        .onChange(of: scale) { _ in reader?.submitPreferences(preferences) }
        .onChange(of: dark) { _ in reader?.submitPreferences(preferences) }
        .onChange(of: serif) { _ in reader?.submitPreferences(preferences) }
        .onChange(of: speech.position) { location in
            guard let reader, let location else { return }
            Task { _ = await reader.go(to: location) }
        }
        .confirmationDialog(
            "EPUB_UNMARK", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
        ) { mark in
            Button("DELETE", role: .destructive) { remove(mark) }
        }
        .onChange(of: phase) { if $0 != .active { savePosition() } }
        .onDisappear { voice?.stop(); savePosition() }
        .sheet(item: $quote) { quote in
            NavigationView { Notebook(reference: book.id.uuidString, title: book.title, excerpt: quote.text, locator: quote.locator) }
                .navigationViewStyle(.stack)
        }
    }

    private func savePosition() {
        if start == nil, let location = reader?.currentLocation {
            UserDefaults.standard.set(location.description, forKey: key)
        }
    }

    private func annotate() {
        var quote = Quote()
        if let locator = reader?.currentSelection?.locator {
            quote = Quote(text: locator.text.highlight ?? "", locator: locator.description)
            let defaults = UserDefaults.standard
            var saved = defaults.stringArray(forKey: key + ".marks") ?? []
            if !saved.contains(locator.description) { saved.append(locator.description) }
            defaults.set(saved, forKey: key + ".marks")
            reader?.clearSelection()
            if let reader { restoreMarks(reader) }
        }
        self.quote = quote
    }

    private func remove(_ mark: String) {
        let defaults = UserDefaults.standard
        let saved = defaults.stringArray(forKey: key + ".marks") ?? []
        defaults.set(saved.filter { $0 != mark }, forKey: key + ".marks")
        if let reader { restoreMarks(reader) }
    }

    private func restoreMarks(_ navigator: EPUBNavigatorViewController) {
        let marks = UserDefaults.standard.stringArray(forKey: key + ".marks") ?? []
        let decorations = marks.compactMap { text -> Decoration? in
            guard let locator = try? Locator(legacyJSONString: text) else { return nil }
            return Decoration(id: text, locator: locator, style: .highlight(tint: .yellow, isActive: false))
        }
        navigator.apply(decorations: decorations, in: "marks")
    }

    @MainActor private func load() async {
        do {
            guard let url = FileURL(url: EpubFiles.local(book)) else { throw URLError(.badURL) }
            let client = DefaultHTTPClient()
            let retriever = AssetRetriever(httpClient: client)
            let opener = PublicationOpener(parser: DefaultPublicationParser(
                httpClient: client, assetRetriever: retriever, pdfFactory: DefaultPDFDocumentFactory()
            ))
            let asset = try await retriever.retrieve(url: url).get()
            let publication = try await opener.open(asset: asset, allowUserInteraction: false).get()
            guard !publication.isRestricted, publication.conforms(to: .epub) else { throw URLError(.cannotDecodeContentData) }
            let saved = (start ?? UserDefaults.standard.string(forKey: key)).flatMap { try? Locator(legacyJSONString: $0) }
            let navigator = try EPUBNavigatorViewController(
                publication: publication, initialLocation: saved, config: .init(preferences: preferences)
            )
            navigator.observeDecorationInteractions(inGroup: "marks") { removing = $0.decoration.id }
            voice = PublicationSpeechSynthesizer(publication: publication)
            voice?.delegate = speech
            reader = navigator
            restoreMarks(navigator)
        } catch {
            failed = true
        }
    }
}
