import SwiftUI
import UniformTypeIdentifiers

/// One series followed on the device, as shown and exported.
struct LocalTrackingRow: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let type: SeriesType
    let track: SavedTrack

    static func csv(_ rows: [Self]) -> String {
        let formatter = ISO8601DateFormatter()
        let lines = rows.map { row in
            let track = row.track
            let fields: [String?] = [
                row.type.rawValue, track.status.map { statusName($0) }, track.volume.map(String.init),
                track.chapter.map { MetronTracker.number($0) }, track.score.map(String.init),
                track.started.map(formatter.string(from:)), track.finished.map(formatter.string(from:))
            ]
            return ([ReadingLog.csvText(row.title)] + fields.map { $0 ?? "" }).joined(separator: ",")
        }
        return (["title,type,status,volume,number,score,started,finished"] + lines).joined(separator: "\r\n")
    }

    /// Names that do not change with the language of the app.
    private static func statusName(_ value: Int) -> String {
        let names = ["reading", "planning", "completed", "paused", "dropped", "rereading"]
        return names[safe: value - 1] ?? ""
    }

    /// Hidden series are left out.
    static func load() async -> [Self] {
        let tracks = await TrackStore.shared.all()
        return await CoreDataManager.shared.container.performBackgroundTask { context in
            let hidden = HiddenLibrary.onScreen()
            let types = SeriesTypes.load()
            return CoreDataManager.shared.getTracks(trackerId: LocalTracker.trackerId, context: context).compactMap { object in
                guard let sourceKey = object.sourceId, let mangaKey = object.mangaId, let id = object.id else { return nil }
                let series = MangaIdentifier(sourceKey: sourceKey, mangaKey: mangaKey)
                guard !hidden.contains(series), let track = tracks[id] else { return nil }
                return Self(id: id, title: object.title ?? mangaKey, type: types.resolve(series, viewer: 0), track: track)
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }
}

struct LocalTrackingView: View {
    @State private var rows: [LocalTrackingRow]?
    @State private var exporting = false
    @State private var failed = false
    @State private var format = UTType.json
    @State private var document = SpaceDocument(Data())

    var body: some View {
        List {
            if let rows {
                if rows.isEmpty { Text("LOCAL_TRACKING_EMPTY").foregroundColor(.secondary) }
                ForEach(SeriesType.allCases, id: \.self) { type in
                    let series = rows.filter { $0.type == type }
                    if !series.isEmpty {
                        Section(type.title) { ForEach(series) { row($0) } }
                    }
                }
                if !rows.isEmpty {
                    Section {
                        Button("CSV") { export(Data(LocalTrackingRow.csv(rows).utf8), as: .commaSeparatedText) }
                        Button("JSON") {
                            guard let data = try? JSONEncoder().encode(rows) else { return failed = true }
                            export(data, as: .json)
                        }
                        if failed { Text("PAPER_ERROR") }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("LOCAL_TRACKING")
        .task { rows = await LocalTrackingRow.load() }
        .fileExporter(isPresented: $exporting, document: document, contentType: format, defaultFilename: "Liseron") {
            if case .failure = $0 { failed = true }
        }
    }

    private func row(_ item: LocalTrackingRow) -> some View {
        VStack(alignment: .leading) {
            Text(item.title)
            HStack {
                if let status = item.track.status { Text(TrackStatus(status).toString()) }
                if let volume = item.track.volume { Text("LOCAL_VOLUME \(volume)") }
                if let number = item.track.chapter { Text("#" + MetronTracker.number(number)) }
                if let score = item.track.score { Text("★ \(score)/10") }
            }
            .font(.caption)
            .foregroundColor(.secondary)
        }
    }

    private func export(_ data: Data, as type: UTType) {
        failed = false
        document = SpaceDocument(data)
        format = type
        exporting = true
    }
}
