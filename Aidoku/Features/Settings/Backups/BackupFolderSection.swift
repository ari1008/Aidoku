import SwiftUI
import UniformTypeIdentifiers

struct BackupFolderSection: View {
    @AppStorage(BackupFolder.nameKey) private var name = ""
    @AppStorage(BackupFolder.statusKey) private var timestamp: Double = 0
    @State private var choosing = false
    @State private var failed = false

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
                Button(NSLocalizedString("BACKUP_FOLDER_STOP"), role: .destructive) {
                    BackupFolder.disconnect()
                }
            }
        } footer: {
            Text(NSLocalizedString("BACKUP_FOLDER_INFO"))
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
