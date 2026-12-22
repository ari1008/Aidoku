import SwiftUI
import UniformTypeIdentifiers

struct AidokuImportView: View {
    @State private var choosing = false
    @State private var choosingFile = false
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
                Button("AIDOKU_CHOOSE_FILE") { choosingFile = true }.disabled(busy)
                if busy { ProgressView() }
            } footer: {
                Text("AIDOKU_INFO")
            }
            if let contents {
                Section {
                    if contents.hasFolder {
                        Text("AIDOKU_FILES \(contents.files)")
                    } else {
                        Text("AIDOKU_FILE_ONLY")
                    }
                    if contents.skipped > 0 {
                        Text("AIDOKU_SKIPPED \(contents.skipped)") + Text(" " + (contents.reason ?? ""))
                    }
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
            run {
                let folder = try result.get()
                contents = nil
                contents = try await AidokuImport.shared.read(folder)
                await DownloadManager.shared.reloadCache()
            }
        }
        .sheet(isPresented: $choosingFile) {
            // this picker hands over a copy, which works even where a whole folder stays out of reach
            DocumentPickerView(allowedContentTypes: [UTType(filenameExtension: "aib") ?? .data, .json]) { files in
                guard let file = files.first else { return }
                run {
                    contents = nil
                    contents = try AidokuImport.readBackup(file)
                }
            }
            .ignoresSafeArea()
        }
        .alert("AIDOKU_RESTORE", isPresented: $confirming) {
            Button("CANCEL", role: .cancel) {}
            Button("AIDOKU_RESTORE", role: .destructive) {
                guard let backup = contents?.backup else { return }
                run {
                    guard await BackupManager.shared.restore(from: backup) else {
                        message = NSLocalizedString("AIDOKU_RESTORE_FAILED")
                        return
                    }
                    message = NSLocalizedString("DONE")
                }
            }
        } message: {
            Text(NSLocalizedString(CoreDataManager.isSyncOn ? "RESTORE_BACKUP_TEXT_SYNC" : "AIDOKU_RESTORE_WARNING"))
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
                message = String(format: NSLocalizedString("AIDOKU_FAILED_%@"), error.localizedDescription)
            }
        }
    }
}
