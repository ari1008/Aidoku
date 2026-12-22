import SwiftUI
import PDFKit
import UniformTypeIdentifiers
import ZIPFoundation
import libarchive

struct LocalVolumeImport: View {
    @State private var choosing = false
    @State private var importing = false
    @State private var message = ""

    var body: some View {
        Button { choosing = true } label: { Label("SPACE_IMPORT", systemImage: "square.and.arrow.down") }
            .disabled(importing)
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.pdf, UTType(filenameExtension: "cbr") ?? .data]) { result in
                guard case .success(let url) = result else { return }
                importing = true
                message = ""
                Task {
                    defer { importing = false }
                    do {
                        try await VolumeConverter.shared.convert(url)
                        message = NSLocalizedString("DONE")
                    } catch {
                        message = NSLocalizedString("SPACE_IMPORT_ERROR")
                    }
                }
            }
        if importing { ProgressView() }
        if !message.isEmpty { Text(message).font(.caption) }
    }
}

actor VolumeConverter {
    static let shared = VolumeConverter()
    private let manager = FileManager.default
    private let invalid = CocoaError(.fileReadCorruptFile)

    func convert(_ file: URL, as name: VolumeName? = nil) async throws {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pages = root.appendingPathComponent("pages")
        try manager.createDirectory(at: pages, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        switch file.pathExtension.lowercased() {
            case "pdf": try render(file, into: pages)
            case "cbr": try unpack(file, into: pages)
            default: throw invalid
        }
        let title = file.deletingPathExtension().lastPathComponent
        let archive = root.appendingPathComponent(UUID().uuidString + ".cbz")
        try manager.archiveContents(of: pages, to: archive)
        if let name {
            try await LocalFileManager.shared.file(archive, as: name)
        } else {
            try await LocalFileManager.shared.uploadFile(from: archive, mangaName: title, chapterName: title)
            await LocalFileManager.shared.shelve(title.normalized)
        }
    }

    private func render(_ url: URL, into pages: URL) throws {
        guard let pdf = PDFDocument(url: url), !pdf.isLocked, (1...2000).contains(pdf.pageCount) else { throw invalid }
        var bytes = 0
        for index in 0..<pdf.pageCount {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = pdf.page(at: index) else { throw invalid }
                let rect = page.bounds(for: .cropBox)
                guard rect.width > 0, rect.height > 0 else { throw invalid }
                let factor = 2200 / max(rect.width, rect.height)
                let size = CGSize(width: rect.width * factor, height: rect.height * factor)
                let image = page.thumbnail(of: size, for: .cropBox)
                guard let data = image.jpegData(compressionQuality: 0.9) else { throw invalid }
                bytes += data.count
                guard bytes <= 1_000_000_000 else { throw invalid }
                try data.write(to: pages.appendingPathComponent(String(format: "%05d.jpg", index)))
            }
        }
    }

    private func unpack(_ url: URL, into pages: URL) throws {
        guard let reader = archive_read_new() else { throw invalid }
        defer { archive_read_free(reader) }
        archive_read_support_format_rar(reader)
        archive_read_support_format_rar5(reader)
        guard archive_read_open_filename(reader, url.path, 65536) == ARCHIVE_OK else { throw invalid }
        var files: [(String, URL)] = []
        var entry: OpaquePointer?
        var total = 0
        while true {
            try Task.checkCancellation()
            let status = archive_read_next_header(reader, &entry)
            if status == ARCHIVE_EOF { break }
            guard status == ARCHIVE_OK, let entry, let path = archive_entry_pathname(entry) else { throw invalid }
            let name = String(cString: path)
            let ext = (name as NSString).pathExtension.lowercased()
            guard ["jpg", "jpeg", "png", "gif", "webp", "heic", "avif"].contains(ext),
                  archive_entry_filetype(entry) == 0o100000 else { continue }
            let size = archive_entry_size(entry)
            guard size > 0, size <= 64_000_000, files.count < 2000 else { throw invalid }
            total += Int(size)
            guard total <= 1_000_000_000 else { throw invalid }
            var data = Data(count: Int(size))
            let count = data.withUnsafeMutableBytes { archive_read_data(reader, $0.baseAddress, $0.count) }
            guard count == size else { throw invalid }
            let temp = pages.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            try data.write(to: temp)
            files.append((name, temp))
        }
        guard !files.isEmpty else { throw invalid }
        files.sort { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
        for (index, item) in files.enumerated() {
            let name = String(format: "%05d", index) + "." + item.1.pathExtension
            try manager.moveItem(at: item.1, to: pages.appendingPathComponent(name))
        }
    }
}
