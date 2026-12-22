import SwiftUI
import UniformTypeIdentifiers

struct BackupFolderSection: View {
    @AppStorage(BackupFolder.nameKey) private var name = ""
    @AppStorage(BackupFolder.statusKey) private var timestamp: Double = 0
    @State private var choosing = false
    @State private var failed = false

    @State private var transferring = false
    @State private var confirmBackup = false
    @State private var copied: Int?

    private func transfer(_ direction: ReadingFiles.Direction) {
        transferring = true
        copied = nil
        Task {
            defer { transferring = false }
            do {
                copied = try await ReadingFiles.shared.transfer(direction)
            } catch {
                failed = true
            }
        }
    }

    var body: some View {
        Section {
            Button(NSLocalizedString("BACKUP_FOLDER_PICK")) { choosing = true }
            if !name.isEmpty {
                Text(name)
                if timestamp > 0 {
                    Text(Date(timeIntervalSince1970: timestamp).formatted())
                        .foregroundStyle(.secondary)
                } else if timestamp < 0 {
                    Text(NSLocalizedString("BACKUP_FOLDER_FAILED")).foregroundStyle(.red)
                }
                Button(NSLocalizedString("FILES_COPY")) { confirmBackup = true }
                Button(NSLocalizedString("FILES_RESTORE")) { transfer(.restore) }
                if transferring { ProgressView() }
                if let copied {
                    Text(String(format: NSLocalizedString("FILES_COPIED_%i"), copied))
                }
                Button(NSLocalizedString("BACKUP_FOLDER_STOP"), role: .destructive) {
                    BackupFolder.disconnect()
                }
            }
        } footer: {
            Text(NSLocalizedString("BACKUP_FOLDER_INFO"))
        }
        .disabled(transferring)
        .confirmationDialog(NSLocalizedString("FILES_NOTICE"), isPresented: $confirmBackup, titleVisibility: .visible) {
            Button(NSLocalizedString("FILES_COPY")) { transfer(.backup) }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            do {
                try BackupFolder.select(result.get())
            } catch {
                failed = true
            }
        }
        .alert(NSLocalizedString("BACKUP_FOLDER_FAILED"), isPresented: $failed) {
            Button(NSLocalizedString("OK"), role: .cancel) {}
        }
    }
}
