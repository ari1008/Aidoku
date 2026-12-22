import AidokuRunner
import SwiftUI

/// All excerpts, by series, book or article.
struct ClipsView: View {
    @AppStorage(ClipStore.key) private var data = Data()
    @State private var query = ""
    @State private var reminding = false
    @State private var exporting = false
    @State private var failed = false

    private var clips: [Clip] { ClipStore.onScreen(ClipStore.decode(data)).filter { $0.matches(query) } }

    var body: some View {
        let clips = clips
        let groups = Dictionary(grouping: clips, by: \.reference)
        // the last one kept comes first
        let order = clips.reduce(into: [String]()) { if $0.last != $1.reference, !$0.contains($1.reference) { $0.append($1.reference) } }
        List {
            if clips.isEmpty { Text(query.isEmpty ? "CLIPS_EMPTY" : "NO_RESULTS").foregroundColor(.secondary) }
            ForEach(order, id: \.self) { reference in
                Section(groups[reference]?.first?.title ?? "") {
                    ForEach(groups[reference] ?? []) { clip in
                        NavigationLink(destination: ClipView(clip: clip)) { ClipRow(clip: clip) }
                            .swipeActions {
                                Button(role: .destructive) { remove(clip) } label: { Image(systemName: "trash") }
                            }
                    }
                }
            }
        }
        .searchable(text: $query)
        .navigationTitle("CLIPS")
        .toolbar {
            Button { reminding = true } label: { Label("CLIP_REMINDER", systemImage: "bell") }
            Button { exporting = true } label: { Label("CLIP_EXPORT", systemImage: "square.and.arrow.up") }.disabled(clips.isEmpty)
        }
        .sheet(isPresented: $reminding) { ClipReminderView() }
        .fileExporter(
            isPresented: $exporting,
            document: SpaceDocument(Data(clips.map(\.markdown).joined(separator: "\n").utf8)),
            contentType: .init(filenameExtension: "md") ?? .plainText,
            defaultFilename: "Liseron.md"
        ) { if case .failure = $0 { failed = true } }
        .alert("SPACE_FAILED", isPresented: $failed) { Button("OK") {} }
    }

    private func remove(_ clip: Clip) {
        do { try ClipStore.remove(clip) } catch { failed = true }
    }
}

private struct ClipRow: View {
    let clip: Clip

    var body: some View {
        HStack(spacing: 12) {
            if let image = clip.uiImage {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 64, height: 64).clipped().cornerRadius(6)
            }
            VStack(alignment: .leading, spacing: 4) {
                if !clip.excerpt.isEmpty { Text(clip.excerpt).lineLimit(3) }
                if !clip.comment.isEmpty { Text(clip.comment).font(.subheadline).foregroundColor(.secondary).lineLimit(2) }
                if let place = clip.place { Text(place).font(.caption).foregroundColor(.secondary) }
            }
        }
    }
}

extension Clip {
    var uiImage: UIImage? { ClipStore.imageFile(self).flatMap { UIImage(contentsOfFile: $0.path) } }
}

struct ClipView: View {
    @State var clip: Clip
    @Environment(\.dismiss) private var dismiss
    @State private var destination: Destination?
    @State private var opening = false
    @State private var sharing = false
    @State private var missing = false
    @State private var failed = false

    private enum Destination: Identifiable {
        case page(AidokuRunner.Manga, AidokuRunner.Chapter)
        case book(ShelfEntry)

        var id: String {
            switch self {
                case let .page(_, chapter): chapter.key
                case let .book(book): book.id.uuidString
            }
        }
    }

    private var book: ShelfEntry? {
        clip.series == nil ? Bookshelf.load().first { $0.id.uuidString == clip.reference && $0.file != nil } : nil
    }

    var body: some View {
        let image = clip.uiImage
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let image { Image(uiImage: image).resizable().scaledToFit().cornerRadius(8) }
                if !clip.excerpt.isEmpty { Text(clip.excerpt).font(.title3).textSelection(.enabled) }
                if let place = clip.place { Text(place).font(.caption).foregroundColor(.secondary) }
                if clip.chapter != nil || book != nil {
                    Button { open() } label: { Label("CLIP_OPEN", systemImage: "book") }.disabled(opening)
                }
                TextField("CLIP_NOTE", text: $clip.comment).textFieldStyle(.roundedBorder)
            }
            .frame(maxWidth: 700, alignment: .leading)
            .padding()
        }
        .navigationTitle(clip.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { sharing = true } label: { Label("SHARE", systemImage: "square.and.arrow.up") }
            Button(role: .destructive) { remove() } label: { Label("DELETE", systemImage: "trash") }
        }
        .onChange(of: clip) { changed in
            do { try ClipStore.update(changed) } catch { failed = true }
        }
        .sheet(isPresented: $sharing) { ShareSheet(items: image.map { [$0] } ?? [clip.markdown]) }
        .fullScreenCover(item: $destination) { destination in
            switch destination {
                case let .page(manga, chapter):
                    SwiftUIReaderNavigationController(
                        source: SourceManager.shared.store.source(for: manga.sourceKey), manga: manga, chapter: chapter,
                        startPage: clip.page, keepsPosition: true
                    ).ignoresSafeArea()
                case let .book(book):
                    EpubReader(book: book, start: clip.locator)
            }
        }
        .alert("CLIP_MISSING", isPresented: $missing) { Button("OK") {} }
        .alert("SPACE_FAILED", isPresented: $failed) { Button("OK") {} }
    }

    private func open() {
        if let book { destination = .book(book); return }
        guard let series = clip.series, let key = clip.chapter else { return }
        opening = true
        Task {
            defer { opening = false }
            var (manga, chapters) = await CoreDataManager.shared.container.performBackgroundTask { [title = clip.title] context in
                (
                    CoreDataManager.shared.getManga(mangaId: series, context: context)?.toNewManga()
                        ?? AidokuRunner.Manga(sourceKey: series.sourceKey, key: series.mangaKey, title: title),
                    CoreDataManager.shared.getChapters(mangaId: series, context: context).map { $0.toNewChapter() }
                )
            }
            if !chapters.contains(where: { $0.key == key }), let source = SourceManager.shared.store.source(for: series.sourceKey) {
                let updated = try? await source.getMangaUpdate(manga: manga, needsDetails: false, needsChapters: true)
                chapters = updated?.chapters ?? []
            }
            guard let chapter = chapters.first(where: { $0.key == key }) else { missing = true; return }
            manga.chapters = chapters
            destination = .page(manga, chapter)
        }
    }

    private func remove() {
        do {
            try ClipStore.remove(clip)
            dismiss()
        } catch {
            failed = true
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct ClipReminderView: View {
    @State private var reminder = ClipReminder.load()
    @State private var refused = false
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: reminder.hour, minute: reminder.minute, second: 0, of: Date()) ?? Date()
        } set: {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
            reminder.hour = parts.hour ?? 0
            reminder.minute = parts.minute ?? 0
        }
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    Picker("CLIP_REMINDER", selection: $reminder.frequency) {
                        Text("NEVER").tag(ClipReminder.Frequency.never)
                        Text("DAILY").tag(ClipReminder.Frequency.daily)
                        Text("WEEKLY").tag(ClipReminder.Frequency.weekly)
                    }
                    .pickerStyle(.segmented)
                    if reminder.frequency == .weekly {
                        Picker("CLIP_REMINDER_DAY", selection: $reminder.weekday) {
                            ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1].capitalized).tag($0) }
                        }
                    }
                    if reminder.frequency != .never {
                        DatePicker("CLIP_REMINDER_TIME", selection: time, displayedComponents: .hourAndMinute)
                    }
                } footer: {
                    Text(refused ? "CLIP_REMINDER_REFUSED" : "CLIP_REMINDER_TEXT")
                }
            }
            .navigationTitle("CLIP_REMINDER")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("DONE") { dismiss() } }
            .alert("SPACE_FAILED", isPresented: $failed) { Button("OK") {} }
        }
        .navigationViewStyle(.stack)
        .onChange(of: reminder) { changed in
            Task {
                refused = false
                if changed.frequency != .never { refused = !(await NotificationManager.shared.requestAuthorization()) }
                do { try changed.save() } catch { failed = true }
                ClipReminder.reschedule()
            }
        }
    }
}

extension AppDelegate {
    /// From a reminder. Shows nothing if the excerpt is gone or hidden.
    @MainActor
    func openClip(_ id: String) {
        guard let clip = ClipStore.onScreen(ClipStore.load()).first(where: { $0.id.uuidString == id }) else { return }
        var top = UIApplication.shared.firstKeyWindow?.rootViewController
        while let next = top?.presentedViewController { top = next }
        top?.present(UIHostingController(rootView: ClipSheet(clip: clip)), animated: true)
    }
}

private struct ClipSheet: View {
    let clip: Clip
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            ClipView(clip: clip).toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("DONE") { dismiss() } }
            }
        }
        .navigationViewStyle(.stack)
    }
}
