import SwiftUI

struct PressView: View {
    @StateObject private var store = PressStore()
    @State private var editing: PressFeed?
    @State private var keywords = ""

    var body: some View {
        List {
            NavigationLink { ArticleList(store: store, title: NSLocalizedString("ALL")) } label: {
                row(NSLocalizedString("ALL"), count: store.library.matching("", unread: true).count)
            }
            Section("PRESS_FEEDS") {
                ForEach(store.library.feeds) { feed in
                    NavigationLink { ArticleList(store: store, title: feed.title, feed: feed.id) } label: {
                        VStack(alignment: .leading) {
                            row(feed.title, count: store.library.matching("", feed: feed.id, unread: true).count)
                            if store.failed.contains(feed.id) {
                                Text("PRESS_REFRESH_ERROR").font(.caption).foregroundColor(.red)
                            }
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) { store.library.remove(feed.id) } label: { Image(systemName: "trash") }
                        Button { editing = feed } label: { Image(systemName: "pencil") }
                    }
                }
                Button("PRESS_ADD") { editing = PressFeed(title: "", address: "https://") }
            }
            Section("PRESS_FOLLOWED") {
                ForEach(store.library.searches, id: \.self) { query in
                    NavigationLink { ArticleList(store: store, title: query, query: query) } label: {
                        row(query, count: store.library.matching(query, unread: true).count)
                    }
                }
                .onDelete { store.library.searches.remove(atOffsets: $0) }
                HStack {
                    TextField("PRESS_KEYWORDS", text: $keywords)
                    Button("ADD") {
                        store.library.searches.append(trimmed)
                        keywords = ""
                    }.disabled(trimmed.isEmpty || store.library.searches.contains(trimmed))
                }
            }
        }
        .navigationTitle("SPACE_PRESS")
        .refreshable { await store.refresh() }
        .task { await store.refresh() }
        .sheet(item: $editing) { feed in
            FeedEditor(feed: feed) { saved in
                if let index = store.library.feeds.firstIndex(where: { $0.id == saved.id }) {
                    store.library.feeds[index] = saved
                } else {
                    store.library.feeds.append(saved)
                }
                Task { await store.refresh() }
            }
        }
    }

    private var trimmed: String { keywords.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func row(_ title: String, count: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            if count > 0 { Text(String(count)).foregroundColor(.secondary) }
        }
    }
}

private struct FeedEditor: View {
    @State var feed: PressFeed
    let save: (PressFeed) -> Void
    @Environment(\.dismiss) private var dismiss

    private var host: String? {
        guard let url = URL(string: feed.address), url.scheme == "https" else { return nil }
        return url.host
    }

    var body: some View {
        NavigationView {
            Form {
                TextField("NAME", text: $feed.title)
                TextField("URL", text: $feed.address)
                    .textInputAutocapitalization(.never).disableAutocorrection(true).keyboardType(.URL)
            }
            .navigationTitle("PRESS_FEEDS")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("CANCEL") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("SAVE") {
                        if feed.title.isEmpty { feed.title = host ?? feed.address }
                        save(feed)
                        dismiss()
                    }.disabled(host == nil)
                }
            }
        }.navigationViewStyle(.stack)
    }
}

private struct ArticleList: View {
    @ObservedObject var store: PressStore
    let title: String
    var feed: UUID?
    @State var query = ""
    @AppStorage("Library.pressUnread") private var unread = false

    var body: some View {
        let articles = store.library.matching(query, feed: feed, unread: unread)
        List {
            Toggle("PRESS_UNREAD_ONLY", isOn: $unread)
            if articles.isEmpty { Text("PRESS_EMPTY").foregroundColor(.secondary) }
            ForEach(articles) { article in
                NavigationLink { ArticleView(store: store, article: article) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(article.item.title).font(.headline).foregroundColor(article.read ? .secondary : .primary)
                        Text(article.date, style: .date).font(.caption).foregroundColor(.secondary)
                    }
                }
                .swipeActions {
                    Button(article.read ? "MARK_UNREAD" : "MARK_READ") {
                        store.library.update(article.id) { $0.read.toggle() }
                    }
                }
            }
        }
        .searchable(text: $query)
        .refreshable { await store.refresh() }
        .navigationTitle(title)
    }
}

private struct ArticleView: View {
    @ObservedObject var store: PressStore
    let article: PressArticle
    @State private var page: String?
    @State private var loading = false
    @State private var failed = false
    @State private var quote: Quote?
    @State private var selection = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(article.item.title).font(.title2.bold())
                Text(article.date, style: .date).font(.caption).foregroundColor(.secondary)
                SelectableText(text: page ?? article.text, selection: $selection)
                if loading {
                    ProgressView()
                } else if page == nil, article.page == nil {
                    Button("PRESS_FULL") {
                        loading = true
                        Task {
                            failed = await !store.loadPage(article)
                            page = store.library.matching("").first { $0.id == article.id }?.page
                            loading = false
                        }
                    }
                }
                if failed { Text("SPACE_FAILED").foregroundColor(.secondary) }
                Link("PRESS_ORIGINAL", destination: article.item.url)
            }
            .frame(maxWidth: 700, alignment: .leading)
            .padding()
        }
        .toolbar { Button { quote = Quote(text: selection) } label: { Image(systemName: "highlighter") } }
        .sheet(item: $quote) { quote in
            NavigationView { Notebook(reference: article.id, title: article.item.title, excerpt: quote.text) }.navigationViewStyle(.stack)
        }
        .onAppear { store.library.open(article.id) }
    }
}
