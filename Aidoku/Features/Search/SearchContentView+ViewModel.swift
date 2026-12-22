//
//  SearchContentView+ViewModel.swift
//  Aidoku
//
//  Created by Skitty on 11/14/25.
//

import AidokuRunner
import SwiftUI

extension SearchContentView {
    @MainActor
    class ViewModel: ObservableObject {
        struct SearchResult: Identifiable, Equatable {
            let source: AidokuRunner.Source
            let result: AidokuRunner.MangaPageResult

            var id: String { source.id }

            static func == (lhs: SearchResult, rhs: SearchResult) -> Bool {
                lhs.id == rhs.id
            }
        }

        var sources: [AidokuRunner.Source] = []
        var filters: [FilterValue] = []

        @Published var failures: [AidokuRunner.Source] = []
        @Published var results: [SearchResult] = []
        @Published var history: [String] = []
        @Published var isLoading: Bool = false

        static let maxHistoryEntries = 20

        private var searchQuery: String = ""
        private var searchTask: Task<Void, Never>?

        var resultsIsEmpty: Bool {
            failures.isEmpty && !results.contains(where: { !$0.result.entries.isEmpty })
        }

        init() {
            history = UserDefaults.standard.stringArray(forKey: "Search.history") ?? []
        }
    }
}

extension SearchContentView.ViewModel {
    func search(query: String, delay: Bool) {
        if !delay {
            updateHistory(query: query)
        }

        if query.isEmpty {
            searchTask?.cancel()
            searchQuery = ""
            isLoading = false
            return
        }

        guard searchQuery != query else { return }
        searchTask?.cancel()
        searchQuery = query
        isLoading = true
        searchTask = Task {
            if delay {
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
            guard !Task.isCancelled else { return }
            await fetchData(query: query)
        }
    }

    func clearHistory() {
        UserDefaults.standard.removeObject(forKey: "Search.history")
        withAnimation {
            history = []
        }
    }

    func removeHistory(item: String) {
        if let index = history.firstIndex(of: item) {
            withAnimation {
                _ = history.remove(at: index)
            }
            UserDefaults.standard.set(history, forKey: "Search.history")
        }
    }

    func updateFilters(_ filters: [FilterValue]) {
        self.filters = filters
        if !searchQuery.isEmpty {
            searchTask?.cancel()
            searchTask = Task {
                isLoading = true

                await fetchData(query: searchQuery)
            }
        }
    }

    func retry(_ source: AidokuRunner.Source) {
        guard !isLoading else { return }
        failures.removeAll { $0.id == source.id }
        isLoading = true
        searchTask = Task { await appendFetchedData(query: searchQuery, sources: [source]) }
    }

    struct Choice: Identifiable {
        let source: AidokuRunner.Source
        let manga: AidokuRunner.Manga
        var id: String { source.id }
    }

    var groups: [[Choice]] {
        var grouped: [TitleMatch.Identity: [Choice]] = [:]
        var order: [TitleMatch.Identity] = []
        for result in results {
            for manga in result.result.entries {
                guard let key = TitleMatch.Identity(title: manga.title, authors: manga.authors) else { continue }
                if grouped[key] == nil { order.append(key) }
                grouped[key, default: []].append(Choice(source: result.source, manga: manga))
            }
        }
        return order.compactMap { grouped[$0] }.filter { choices in
            choices.count > 1 && Set(choices.map(\.id)).count == choices.count
        }
    }
}

extension SearchContentView.ViewModel {
    private func updateHistory(query: String) {
        // a search made in the hidden mode leaves no trace
        guard !query.isEmpty, !HiddenMode.isOn else { return }

        var newHistory = history

        if let index = newHistory.firstIndex(of: query) {
            newHistory.remove(at: index)
        }
        newHistory.append(query)

        if newHistory.count > Self.maxHistoryEntries {
            newHistory.remove(at: 0)
        }

        UserDefaults.standard.set(newHistory, forKey: "Search.history")
        withAnimation {
            history = newHistory
        }
    }

    private func filteredSources() -> [AidokuRunner.Source] {
        sources.filter { source in
            guard HiddenMode.shows(source.toInfo()) else { return false }
            for filter in filters {
                switch filter {
                    case .multiselect(let id, let included, let excluded):
                        switch id {
                            case "contentRating":
                                let includedRatings = included.compactMap { SourceContentRating(string: $0) }
                                let excludedRatings = excluded.compactMap { SourceContentRating(string: $0) }
                                let sourceRating = source.contentRating
                                if !includedRatings.isEmpty && !includedRatings.contains(sourceRating) {
                                    return false
                                } else if !excludedRatings.isEmpty && excludedRatings.contains(sourceRating) {
                                    return false
                                }
                            case "languages":
                                let sourceLanguages = source.getSelectedLanguages()
                                if !included.isEmpty && !sourceLanguages.contains(where: { included.contains($0) }) {
                                    return false
                                } else if !excluded.isEmpty && sourceLanguages.contains(where: { excluded.contains($0) }) {
                                    return false
                                }
                            case "sources":
                                let sourceKey = source.key
                                if !included.isEmpty && !included.contains(sourceKey) {
                                    return false
                                } else if !excluded.isEmpty && excluded.contains(sourceKey) {
                                    return false
                                }
                            default:
                                continue
                        }
                    default:
                        continue
                }
            }
            return true
        }
    }

    private func fetchData(query: String) async {
        failures = []
        results = []

        guard !query.isEmpty else { return }

        let sources = filteredSources()
        await appendFetchedData(query: query, sources: sources)
    }

    private func appendFetchedData(query: String, sources: [AidokuRunner.Source]) async {
        let search = SourceSearch(query: query)
        var pages: [String: AidokuRunner.MangaPageResult] = [:]
        await withTaskGroup(of: (String, AidokuRunner.MangaPageResult?).self) { group in
            var iterator = sources.makeIterator()
            for source in sources.prefix(3) {
                _ = iterator.next()
                group.addTask { (source.id, await search.fetch(source)) }
            }
            while let (id, page) = await group.next() {
                guard !Task.isCancelled else { return }
                pages[id] = page
                if let source = iterator.next() {
                    group.addTask { (source.id, await search.fetch(source)) }
                }
            }
        }
        guard !Task.isCancelled, query == searchQuery else { return }
        let rules = HiddenLibrary.onScreen()
        for source in sources {
            if var page = pages[source.id] {
                page.entries.removeAll { rules.contains($0.identifier) }
                results.append(.init(source: source, result: page))
            } else {
                failures.append(source)
            }
        }
        isLoading = false
    }
}
