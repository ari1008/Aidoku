import SwiftUI
import AidokuRunner
import UniformTypeIdentifiers
import UserNotifications

struct SpaceDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText, .plainText, UTType(filenameExtension: "md") ?? .plainText] }
    var data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct ReadingSpaces: View {
    let read: (TravelSeries, AidokuRunner.Chapter) -> Void
    let migrate: (TravelSeries) -> Void
    let search: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                NavigationLink(destination: Bookshelf()) { Label("SPACE_BOOKS", systemImage: "book") }
                NavigationLink(destination: PressView()) { Label("SPACE_PRESS", systemImage: "newspaper") }
                NavigationLink(destination: ClipsView()) { Label("CLIPS", systemImage: "quote.bubble") }
                NavigationLink(destination: WatchedFolderView()) { Label("FOLDER_TITLE", systemImage: "folder.badge.plus") }
                Section("SPACE_BUBBLES") {
                    LocalVolumeImport()
                    NavigationLink(destination: TravelView(read: read, migrate: migrate)) {
                        Label("TRAVEL", systemImage: "suitcase")
                    }
                    NavigationLink(destination: CatalogueView(search: search)) { Label("SPACE_DISCOVER", systemImage: "barcode") }
                    NavigationLink(destination: ReadingJournal()) { Label("SPACE_LOG", systemImage: "book.closed") }
                    NavigationLink(destination: PublicationReminder()) { Label("SPACE_DATE", systemImage: "bell") }
                }
            }
            .navigationTitle("SPACE_HOME")
            .toolbar { Button("DONE") { dismiss() } }
        }
        .navigationViewStyle(.stack)
    }
}

extension LibraryViewController {
    func scanAction() -> UIAction {
        UIAction(title: NSLocalizedString("SCAN_BOOKS"), image: UIImage(systemName: "barcode.viewfinder")) { [weak self] _ in
            self?.showBookScans { (self?.tabBarController as? TabBarController)?.search(for: $0) }
        }
    }

    func spacesAction() -> UIAction {
        UIAction(title: NSLocalizedString("SPACE_HOME"), image: UIImage(systemName: "square.grid.2x2")) { [weak self] _ in
            let spaces = ReadingSpaces { item, chapter in
                self?.dismiss(animated: true) {
                    guard !HiddenLibrary.onScreen().contains(item.id) else { return }
                    let controller = MangaViewController(
                        manga: item.manga, parent: self, chapterKey: chapter.key, openAction: .read
                    )
                    self?.navigationController?.pushViewController(controller, animated: true)
                }
            } migrate: { item in
                self?.dismiss(animated: true) {
                    let view = MigrateSelectDestinationView(selectedSeries: [item.manga])
                    self?.present(SwiftUINavigationViewController(rootView: view), animated: true)
                }
            } search: { query in
                self?.dismiss(animated: true) { (self?.tabBarController as? TabBarController)?.search(for: query) }
            }
            self?.present(UIHostingController(rootView: spaces), animated: true)
        }
    }
}

private struct ReadingJournal: View {
    @AppStorage("Library.journal.v2") private var data = Data()
    @State private var title = ""
    @State private var type = SeriesType.bandeDessinee
    @State private var number = 1
    @State private var date = Date()
    @State private var paper = true
    @State private var year = Calendar.current.component(.year, from: Date())
    @State private var token = MetronToken.load() ?? ""
    @State private var issue = ""
    @State private var rating = 5
    @State private var chapters: [SeriesType: Int] = [:]
    @State private var articles = 0
    @State private var busy = false
    @State private var status = ""
    @State private var exporting = false
    @State private var format = UTType.json
    @State private var document = SpaceDocument(Data())

    private var entries: [ReadingLog] {
        (try? JSONDecoder().decode([ReadingLog].self, from: data)) ?? []
    }

    private var visible: [ReadingLog] {
        let hidden = HiddenLibrary.onScreen()
        return entries.filter { $0.series.map(hidden.contains) != true }
    }

    var body: some View {
        Form {
            NavigationLink("LOCAL_TRACKING", destination: LocalTrackingView())
            Section("SPACE_LOG") {
                TextField("PAPER_SERIES", text: $title)
                Picker("SERIES_TYPE", selection: $type) {
                    ForEach(SeriesType.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Stepper("#\(number)", value: $number, in: 0...9999)
                DatePicker("LOG_DATE", selection: $date, in: ...Date())
                Toggle("PAPER_LIBRARY", isOn: $paper)
                Button("SAVE") {
                    let entry = ReadingLog(title: title, type: type, number: number, date: date, paper: paper)
                    persist([entry] + entries)
                }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if type == .comic { metron }
            if !status.isEmpty { Text(status) }
            Section("LOG_RECAP") {
                Stepper(String(year), value: $year, in: 1900...Calendar.current.component(.year, from: Date()))
                let annual = ReadingLog.year(year, in: visible)
                ForEach(SeriesType.allCases, id: \.self) { kind in
                    HStack {
                        Text(kind.title)
                        Spacer()
                        Text(String(annual.filter { $0.type == kind }.count))
                        Text("LOG_CHAPTERS \(chapters[kind] ?? 0)").foregroundColor(.secondary)
                    }
                }
                HStack {
                    Text("LOG_ARTICLES")
                    Spacer()
                    Text(String(articles))
                }
                Text("PAPER_LIBRARY") + Text(" · \(annual.filter(\.paper).count)")
                ForEach(annual) { entry in
                    VStack(alignment: .leading) {
                        Text(entry.title + " #\(entry.number)")
                        Text(entry.date, style: .date).font(.caption)
                    }
                    .swipeActions {
                        Button(role: .destructive) { persist(entries.filter { $0.id != entry.id }) } label: {
                            Image(systemName: "trash")
                        }
                    }
                }
            }
            Section {
                Button("CSV") {
                    format = .commaSeparatedText
                    document = SpaceDocument(Data(ReadingLog.csv(visible).utf8))
                    exporting = true
                }
                Button("JSON") {
                    guard let encoded = try? JSONEncoder().encode(visible) else { return }
                    document = SpaceDocument(encoded)
                    format = .json
                    exporting = true
                }
            }
        }
        .navigationTitle("SPACE_LOG")
        .task(id: year) {
            articles = PressStore().library.openedByYear?[year] ?? 0
            chapters = await ReadingLog.chapters(in: year)
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: format, defaultFilename: "Liseron") {
            if case .failure = $0 { status = NSLocalizedString("PAPER_ERROR") }
        }
    }

    private func persist(_ rows: [ReadingLog]) {
        guard let encoded = try? JSONEncoder().encode(rows) else { return }
        data = encoded
        title = ""
    }

    private var metron: some View {
        Section("Metron") {
            SecureField("METRON_TOKEN", text: $token).textInputAutocapitalization(.never).disableAutocorrection(true)
            TextField("METRON_ID", text: $issue).keyboardType(.numberPad)
            Stepper("★ \(rating)", value: $rating, in: 1...5)
            Button("METRON_SEND") {
                guard let id = Int(issue), id > 0 else { return }
                busy = true
                let payload = Scrobble(issueID: id, dateRead: ISO8601DateFormatter().string(from: date), rating: rating)
                Task {
                    defer { busy = false }
                    do {
                        _ = try await MetronClient.shared.request(
                            path: "collection/scrobble/", token: token, body: JSONEncoder().encode(payload)
                        )
                        issue = ""
                        status = NSLocalizedString("DONE")
                    } catch MetronClient.Failure.limited {
                        status = NSLocalizedString("SPACE_LIMIT")
                    } catch {
                        status = NSLocalizedString("SPACE_FAILED")
                    }
                }
            }.disabled(token.isEmpty || (Int(issue) ?? 0) <= 0 || busy)
        }
    }
}

private struct PublicationReminder: View {
    @State private var date = Date().addingTimeInterval(86400)
    @State private var title = ""
    @State private var status = ""

    var body: some View {
        Form {
            TextField("PAPER_SERIES", text: $title)
            DatePicker("SPACE_DATE", selection: $date, in: Date()...)
            Button("SAVE") {
                Task {
                    do {
                        let center = UNUserNotificationCenter.current()
                        guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                            status = NSLocalizedString("SPACE_FAILED")
                            return
                        }
                        let content = UNMutableNotificationContent()
                        content.title = NSLocalizedString("SPACE_DATE")
                        content.body = title
                        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                        try await center.add(.init(identifier: UUID().uuidString, content: content, trigger: trigger))
                        status = NSLocalizedString("DONE")
                    } catch {
                        status = NSLocalizedString("SPACE_FAILED")
                    }
                }
            }.disabled(title.isEmpty || date <= Date())
            Text(status)
        }.navigationTitle("SPACE_DATE")
    }
}
