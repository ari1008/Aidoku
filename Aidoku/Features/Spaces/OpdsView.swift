import SwiftUI

struct OpdsView: View {
    let add: (ShelfEntry) -> Void
    @AppStorage("Library.opds.v3") private var address = ""
    @State private var entries: [FeedItem] = []
    @State private var history: [String] = []
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        List {
            TextField("https://", text: $address)
                .textInputAutocapitalization(.never).disableAutocorrection(true).keyboardType(.URL)
            Button("SEARCH") { load(address) }.disabled(address.isEmpty || busy)
            if let previous = history.last {
                Button("OPDS_BACK") { load(previous) { history.removeLast() } }.disabled(busy)
            }
            if busy { ProgressView() }
            if !message.isEmpty { Text(message) }
            ForEach(entries) { item in
                Button {
                    if item.acquisition {
                        download(item)
                    } else {
                        let current = address
                        load(item.id) { history.append(current) }
                    }
                } label: {
                    Label(item.title, systemImage: item.acquisition ? "arrow.down.circle" : "folder")
                }.disabled(busy)
            }
        }.navigationTitle("OPDS")
    }

    private func load(_ value: String, then succeed: @escaping () -> Void = {}) {
        guard let url = URL(string: value) else { message = NSLocalizedString("SPACE_FAILED"); return }
        busy = true
        message = ""
        Task {
            defer { busy = false }
            do {
                entries = try await Syndication.fetch(url, catalogue: true)
                address = value
                succeed()
                if entries.isEmpty { message = NSLocalizedString("BOOK_NOT_FOUND") }
            } catch {
                message = NSLocalizedString("SPACE_FAILED")
            }
        }
    }

    private func download(_ item: FeedItem) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let (local, response) = try await URLSession.shared.download(from: item.url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                add(try EpubFiles.add(local, title: item.title))
                message = NSLocalizedString("DONE")
            } catch {
                message = NSLocalizedString("SPACE_FAILED")
            }
        }
    }
}
