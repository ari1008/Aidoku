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
    /// Images of the excerpts, which are themselves among the settings.
    var clipImages: [String: Data]?
    var date: Date
    var name: String?
    var automatic: Bool?
    var version: String?

    /// External sources that the backup needs. One made without its sources still names them in its series and history.
    var externalSourceKeys: Set<String> {
        if let sources, !sources.isEmpty {
            return Set(sources.lazy.filter { $0.config == nil }.map(\.id))
        }
        return Set((library ?? []).map(\.sourceId) + (history ?? []).map(\.sourceId)).filter(Self.isExternal)
    }

    /// Whether the source has to be installed, unlike those that come with the app.
    static func isExternal(_ key: String) -> Bool {
        ![
            LocalSourceRunner.sourceKey, PressSourceRunner.sourceKeyPrefix, KomgaSourceRunner.sourceKeyPrefix,
            KavitaSourceRunner.sourceKeyPrefix, SuwayomiSourceRunner.sourceKeyPrefix
        ].contains { key == $0 || key.hasPrefix($0 + ".") }
    }

    /// Sources that a message can name without giving a hidden series away: all their series in the backup are ordinary.
    func presentable(_ keys: Set<String>) -> [String] {
        let rules = HiddenLibrary.load()
        let series = Dictionary(grouping: manga ?? [], by: \.sourceId)
        return keys.filter { key in
            guard let series = series[key], !rules.sources.contains(key) else { return false }
            return !series.contains {
                $0.nsfw == 2
                    || AdultContent.matches(rating: .safe, tags: $0.tags ?? [], source: nil)
                    || rules.contains(.init(sourceKey: key, mangaKey: $0.id))
            }
        }.sorted()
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
