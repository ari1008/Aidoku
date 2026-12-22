//
//  Backup.swift
//  Aidoku
//
//  Created by Skitty on 2/26/22.
//

import Foundation

struct Backup: Codable, Hashable, Identifiable, Sendable {
    var id: Int { hashValue }

    var library: [BackupLibraryManga]?
    var history: [BackupHistory]?
    var manga: [BackupManga]?
    var chapters: [BackupChapter]?
    var trackItems: [BackupTrackItem]?
    var readingSessions: [BackupReadingSession]?
    var vocabulary: [BackupVocabEntry]?
    var updates: [BackupUpdate]?
    var categories: [BackupCategory]?
    var sources: [BackupSource]?
    var sourceLists: [String]?
    var settings: [String: JSONAnyValue]?
    var hiddenLibrary: HiddenLibrary?
    var date: Date
    var name: String?
    var automatic: Bool?
    var version: String?

    /// External sources that the backup needs. One made without its sources still names them in its series and history.
    var externalSourceKeys: Set<String> {
        if let sources, !sources.isEmpty {
            return Set(sources.lazy.filter { $0.config == nil }.map(\.id))
        }
        let builtIn = [
            LocalSourceRunner.sourceKey, PressSourceRunner.sourceKeyPrefix, KomgaSourceRunner.sourceKeyPrefix,
            KavitaSourceRunner.sourceKeyPrefix, SuwayomiSourceRunner.sourceKeyPrefix
        ]
        return Set((library ?? []).map(\.sourceId) + (history ?? []).map(\.sourceId)).filter { key in
            !builtIn.contains { key == $0 || key.hasPrefix($0 + ".") }
        }
    }

    static func load(from url: URL) -> Backup? {
        guard let json = try? Data(contentsOf: url) else { return nil }

        if let backup = try? PropertyListDecoder().decode(Backup.self, from: json) {
            return backup
        } else {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            return try? decoder.decode(Backup.self, from: json)
        }
    }
}
