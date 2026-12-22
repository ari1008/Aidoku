import AidokuRunner
import Foundation

actor SourceSearch {
    let query: String
    private var alternative: Task<String?, Never>?

    init(query: String) {
        self.query = query
    }

    private func equivalentTitle() async -> String? {
        if let alternative { return await alternative.value }
        let task = Task { [query] in
            await BookLookup.alternativeTitles(for: query).first {
                TitleMatch.normalized($0) != TitleMatch.normalized(query)
            }
        }
        alternative = task
        return await task.value
    }

    func fetch(_ source: AidokuRunner.Source) async -> AidokuRunner.MangaPageResult? {
        await withTaskGroup(of: AidokuRunner.MangaPageResult?.self) { group in
            group.addTask { [query] in
                do {
                    try Task.checkCancellation()
                    var page = try await source.getSearchMangaList(query: query, page: 1, filters: [])
                    if page.entries.isEmpty, !Task.isCancelled, let title = await self.equivalentTitle() {
                        try Task.checkCancellation()
                        page = try await source.getSearchMangaList(query: title, page: 1, filters: [])
                    }
                    page.entries.sort { TitleMatch.score($0.title, query: query) > TitleMatch.score($1.title, query: query) }
                    return page
                } catch {
                    return nil
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                return nil
            }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
    }
}
