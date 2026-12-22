import SwiftUI

struct WatchedFolderView: View {
    @AppStorage(WatchedFolder.nameKey) private var name = ""
    @State private var choosing = false
    @State private var busy = false
    @State private var report: WatchedFolder.Report?
    @State private var error = false

    var body: some View {
        Form {
            Section {
                if !name.isEmpty { Label(name, systemImage: "folder") }
                Button("FOLDER_CHOOSE") { choosing = true }
                if !name.isEmpty {
                    Button("FOLDER_SCAN") { scan() }
                    Button("FOLDER_STOP", role: .destructive) { WatchedFolder.disconnect(); report = nil }
                }
            } footer: { Text("FOLDER_INFO") }
            .disabled(busy)
            if busy { ProgressView() }
            if let report {
                Section {
                    row("FOLDER_IMPORTED", report.imported)
                    row("FOLDER_WAITING", report.waiting)
                }
                if !report.failed.isEmpty {
                    Section("FOLDER_FAILED") { ForEach(report.failed, id: \.self) { Text($0) } }
                }
            }
        }
        .navigationTitle("FOLDER_TITLE")
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            do {
                try WatchedFolder.select(result.get())
                scan()
            } catch {
                self.error = true
            }
        }
        .alert("SPACE_FAILED", isPresented: $error) { Button("OK") {} }
    }

    private func row(_ title: LocalizedStringKey, _ count: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(String(count)).foregroundColor(.secondary)
        }
    }

    private func scan() {
        busy = true
        Task {
            defer { busy = false }
            do {
                report = try await WatchedFolder.shared.scan()
            } catch {
                self.error = true
            }
        }
    }
}
