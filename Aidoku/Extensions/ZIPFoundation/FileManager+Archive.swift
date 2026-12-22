import Foundation
import ZIPFoundation

/// Readium's ZIPFoundation fork adds async `zipItem` and `unzipItem` methods with the same signatures, which the
/// compiler prefers in async contexts. These synchronous wrappers always select the original implementation.
extension FileManager {
    func extractArchive(at source: URL, to destination: URL) throws {
        try unzipItem(at: source, to: destination)
    }

    func archiveContents(of directory: URL, to destination: URL) throws {
        try zipItem(at: directory, to: destination, shouldKeepParent: false)
    }
}
