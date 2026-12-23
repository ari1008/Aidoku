import SwiftUI

/// The scanned books, with what was found for each and one button to search again for the others.
struct BookScansView: View {
    @ObservedObject private var scanner = BookScanner.shared
    @State private var camera: Bool
    @State private var token = MetronToken.load() ?? ""
    @State private var renamed: BookScan?
    @State private var names: [String: String] = [:]
    private let search: (String) -> Void

    init(startsWithCamera: Bool = false, search: @escaping (String) -> Void) {
        _camera = State(initialValue: startsWithCamera)
        self.search = search
    }

    private func sourceName(_ key: String) -> String {
        names[key] ?? key
    }

    var body: some View {
        let scans = scanner.visible
        List {
            Section {
                Button { camera = true } label: { Label("SCAN_BARCODE", systemImage: "barcode.viewfinder") }
                if scanner.missing > 0 {
                    Button { scanner.retryAll() } label: {
                        Label("SCAN_RETRY_ALL_\(scanner.missing)", systemImage: "arrow.clockwise")
                    }
                }
                if scans.contains(where: { $0.status == .needsToken }) {
                    SecureField("METRON_TOKEN", text: $token).textInputAutocapitalization(.never).disableAutocorrection(true)
                        .onSubmit {
                            guard (try? MetronToken.save(token)) != nil else { return }
                            scanner.retryAll()
                        }
                }
            } footer: {
                if scans.isEmpty { Text("SCAN_EMPTY") }
            }
            section("SCAN_PENDING", scans.filter(\.isPending))
            section("SCAN_CHOOSE", scans.filter { if case .choice = $0.status { true } else { false } })
            section("SCAN_MISSING", scans.filter(\.isMissing))
            section("SCAN_FOUND", scans.filter { if case .linked = $0.status { true } else { false } })
        }
        .navigationTitle("SCANS")
        .fullScreenCover(isPresented: $camera) { BookCamera() }
        .sheet(item: $renamed) { RenameView(scan: $0) }
        .onAppear { scanner.start() }
        .task {
            let sources = await SourceManager.shared.getLoadedSources()
            names = Dictionary(sources.map { ($0.key, $0.name) }) { first, _ in first }
        }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ scans: [BookScan]) -> some View {
        if !scans.isEmpty {
            Section(title) {
                ForEach(scans) { scan in
                    row(scan).swipeActions {
                        Button("SCAN_UNDO", role: .destructive) { scanner.undo(scan.code) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ scan: BookScan) -> some View {
        switch scan.status {
            case .choice(let candidates):
                Menu {
                    ForEach(candidates, id: \.self) { candidate in
                        Button(candidate.title + " · " + sourceName(candidate.id.sourceKey)) { scanner.choose(candidate, for: scan.code) }
                    }
                    Button("SCAN_RENAME") { renamed = scan }
                } label: { ScanRow(scan: scan) }
            case .linked(let series):
                Button { search(series.title) } label: { ScanRow(scan: scan) }.foregroundColor(.primary)
            case .unknown, .noSource, .unreachable:
                Button { renamed = scan } label: { ScanRow(scan: scan) }.foregroundColor(.primary)
            case .waiting, .searching, .needsToken:
                ScanRow(scan: scan)
        }
    }
}

extension UIViewController {
    /// Opens the camera over the list of the scanned books.
    func showBookScans(search: @escaping (String) -> Void) {
        let scans = BookScansView(startsWithCamera: true) { [weak self] title in
            self?.dismiss(animated: true) { search(title) }
        }
        let root = NavigationView { ClosableScans(content: scans) }.navigationViewStyle(.stack)
        present(UIHostingController(rootView: root), animated: true)
    }
}

private struct ClosableScans: View {
    let content: BookScansView
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        content.toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("DONE") { dismiss() } }
        }
    }
}

private struct ScanRow: View {
    let scan: BookScan

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                if let book = scan.book, let title = book.titles.first {
                    Text(title + (book.number.map { " · \($0)" } ?? "")).font(.headline)
                } else {
                    Text(scan.code).font(.headline)
                }
                status.font(.subheadline).foregroundColor(.secondary)
                if scan.book != nil { Text(scan.code).font(.caption).foregroundColor(.secondary) }
            }
            Spacer()
            if scan.isPending { ProgressView() }
        }
        .multilineTextAlignment(.leading)
    }

    private var status: Text {
        switch scan.status {
            case .waiting: Text("SCAN_WAITING")
            case .searching: Text("SCAN_SEARCHING")
            case .unknown: Text("SCAN_UNKNOWN")
            case .unreachable: Text("SCAN_UNREACHABLE")
            case .needsToken: Text("SCAN_TOKEN")
            case .noSource(let silent):
                if silent == 0 {
                    Text("SCAN_NO_SOURCE")
                } else {
                    Text("SCAN_NO_SOURCE") + Text(verbatim: " · ") + Text("SCAN_SILENT_\(silent)")
                }
            case .choice: Text("SCAN_WHICH")
            case .linked(let series): Text("SCAN_LINKED_\(series.title)")
        }
    }
}

private struct RenameView: View {
    let scan: BookScan
    @State private var title: String
    @Environment(\.dismiss) private var dismiss

    init(scan: BookScan) {
        self.scan = scan
        _title = State(initialValue: scan.book?.titles.first ?? "")
    }

    var body: some View {
        NavigationView {
            Form {
                Section(scan.code) { TextField("PAPER_SERIES", text: $title) }
            }
            .navigationTitle("SCAN_RENAME")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("CANCEL") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("SEARCH") {
                        BookScanner.shared.rename(scan.code, to: title)
                        dismiss()
                    }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

/// The camera, with the last books and what was found for them.
private struct BookCamera: View {
    @ObservedObject private var scanner = BookScanner.shared

    var body: some View {
        ZStack(alignment: .bottom) {
            Camera { scanner.add($0) }.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 8) {
                ForEach(scanner.visible.prefix(3)) { ScanRow(scan: $0) }
            }
            .padding()
            .frame(maxWidth: 500)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .padding()
            .opacity(scanner.visible.isEmpty ? 0 : 1)
        }
    }

    private struct Camera: UIViewControllerRepresentable {
        let onScan: (String) -> Void

        func makeUIViewController(context: Context) -> UINavigationController {
            UINavigationController(rootViewController: BarcodeScannerViewController(onScan: onScan))
        }

        func updateUIViewController(_ controller: UINavigationController, context: Context) {}
    }
}
