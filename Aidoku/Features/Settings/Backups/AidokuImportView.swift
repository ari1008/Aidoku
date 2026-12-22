import SwiftUI

struct AidokuImportView: View {
    @State private var choosing = false
    @State private var busy = false
    @State private var contents: AidokuImport.Contents?
    @State private var confirming = false
    @State private var message = ""

    var body: some View {
        Form {
            Section {
                Text("AIDOKU_STEP_BACKUP")
                Text("AIDOKU_STEP_FOLDER")
                Button("AIDOKU_CHOOSE") { choosing = true }.disabled(busy)
                if busy { ProgressView() }
            } footer: {
                Text("AIDOKU_INFO")
            }
            if let contents {
                Section {
                    Text("AIDOKU_FILES \(contents.files)")
                    if let date = contents.date {
                        Text("AIDOKU_BACKUP_FOUND") + Text(" " + date.formatted())
                        Button("AIDOKU_RESTORE") { confirming = true }.disabled(busy)
                    } else {
                        Text("AIDOKU_NO_BACKUP")
                    }
                }
            }
            if !message.isEmpty { Text(message) }
        }
        .navigationTitle("AIDOKU_IMPORT")
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            guard case let .success(folder) = result else { return }
            run {
                contents = try await AidokuImport.shared.read(folder)
                await DownloadManager.shared.reloadCache()
            }
        }
        .alert("AIDOKU_RESTORE", isPresented: $confirming) {
            Button("CANCEL", role: .cancel) {}
            Button("AIDOKU_RESTORE", role: .destructive) {
                guard let backup = contents?.backup else { return }
                run {
                    guard await BackupManager.shared.restore(from: backup) else { throw CocoaError(.fileReadCorruptFile) }
                    message = NSLocalizedString("DONE")
                }
            }
        } message: {
            Text("AIDOKU_RESTORE_WARNING")
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        busy = true
        message = ""
        Task { @MainActor in
            defer { busy = false }
            do {
                try await action()
            } catch {
                LogManager.logger.error("Failed to import from Aidoku: \(error)")
                message = NSLocalizedString("AIDOKU_FAILED")
            }
        }
    }
}
