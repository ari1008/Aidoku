//
//  SearchViewController.swift
//  Aidoku
//
//  Created by Skitty on 11/14/25.
//

import AidokuRunner
import Combine
import SwiftUI

class SearchViewController: UIViewController {
    private let viewModel = SearchContentView.ViewModel()
    private let searchController: UISearchController = .init(searchResultsController: nil)

    private var isSearchBarActive = false
    private var hasLoadedSources = false
    private var cancellables = Set<AnyCancellable>()

    private var sources: [AidokuRunner.Source] = [] {
        didSet {
            viewModel.sources = sources
            loadSourceLanguages()
        }
    }
    private var searchText: String = "" {
        didSet {
            updateHostingControllers()
        }
    }
    private var searchCommitToggle: Bool = false {
        didSet {
            updateHostingControllers()
        }
    }
    private var filters: [FilterValue] = [] {
        didSet {
            viewModel.filters = filters
            updateHostingControllers()
            saveFilters()
        }
    }
    private var sourceLanguages: [(title: String, value: String)] = [] {
        didSet {
            updateHostingControllers()
        }
    }

    private var searchTextBinding: Binding<String> {
        .init(
            get: { [weak self] in self?.searchText ?? "" },
            set: { [weak self] in
                self?.searchText = $0
                self?.searchController.searchBar.text = $0
            }
        )
    }
    private var searchCommitToggleBinding: Binding<Bool> {
        .init(
            get: { [weak self] in self?.searchCommitToggle ?? false },
            set: { [weak self] in self?.searchCommitToggle = $0 }
        )
    }
    private var filtersBinding: Binding<[FilterValue]> {
        .init(
            get: { [weak self] in self?.filters ?? [] },
            set: { [weak self] in self?.filters = $0 }
        )
    }

    private var mainView: SearchContentView {
        SearchContentView(
            viewModel: viewModel,
            searchText: searchTextBinding,
            searchCommitToggle: searchCommitToggleBinding,
            filters: filtersBinding,
            openResult: open(result:),
            dismissKeyboard: {
                self.searchController.searchBar.resignFirstResponder()
            },
            path: NavigationCoordinator(rootViewController: self)
        )
    }
    private var headerView: FilterHeaderView {
        var filters: [AidokuRunner.Filter] = [
            .init(
                id: "contentRating",
                title: NSLocalizedString("CONTENT_RATING"),
                value: .multiselect(.init(
                    canExclude: true,
                    options: SourceContentRating.allCases.map { $0.title },
                    ids: SourceContentRating.allCases.map { $0.toString() }
                ))
            )
        ]
        if !sourceLanguages.isEmpty {
            filters.append(
                .init(
                    id: "languages",
                    title: NSLocalizedString("LANGUAGES"),
                    value: .multiselect(.init(
                        canExclude: true,
                        usesTagStyle: true,
                        options: sourceLanguages.map { $0.title },
                        ids: sourceLanguages.map { $0.value }
                    ))
                )
            )
        }
        if !sources.isEmpty {
            filters.append(
                .init(
                    id: "sources",
                    title: NSLocalizedString("SOURCES"),
                    value: .multiselect(.init(
                        canExclude: true,
                        options: sources.map { $0.name },
                        ids: sources.map { $0.key }
                    ))
                )
            )
        }
        return FilterHeaderView(
            filters: filters,
            enabledFilters: filtersBinding,
            onFilterSheetDismiss: {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    if self.isSearchBarActive {
                        self.searchController.searchBar.becomeFirstResponder()
                    }
                }
            }
        )
    }

    private lazy var mainHostingController = UIHostingController(rootView: mainView)
    private lazy var headerHostingController = {
        let headerHostingController = UIHostingController(rootView: headerView)
        headerHostingController.view.backgroundColor = .clear
        headerHostingController.view.clipsToBounds = false
        headerHostingController.view.translatesAutoresizingMaskIntoConstraints = false
        return headerHostingController
    }()

    init() {
        super.init(nibName: nil, bundle: nil)
        // fix search bar not activating on first present
        navigationItem.searchController = searchController
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configure()
        constrain()
        observe()
    }

    func configure() {
        title = NSLocalizedString("SEARCH")
        view.backgroundColor = .systemBackground

        if #available(iOS 16, *) {
            navigationItem.preferredSearchBarPlacement = .stacked
        }

        let scanButton = UIBarButtonItem(
            image: UIImage(systemName: "barcode.viewfinder"),
            primaryAction: UIAction { [weak self] _ in
                self?.showBarcodeScanner()
            }
        )
        scanButton.accessibilityLabel = NSLocalizedString("SCAN_BARCODE")
        let paper = UIBarButtonItem(image: UIImage(systemName: "books.vertical"), primaryAction: UIAction { [weak self] _ in
            self?.showPaper()
        })
        paper.accessibilityLabel = NSLocalizedString("PAPER_LIBRARY")
        navigationItem.rightBarButtonItems = [scanButton, paper]

        searchController.hidesNavigationBarDuringPresentation = true
        searchController.searchBar.delegate = self

        // add search filters to scope bar
        searchController.searchBar.showsScopeBar = true
        searchController.searchBar.scopeButtonTitles = [""]
        (searchController.searchBar.value(forKey: "_scopeBar") as? UIView)?.isHidden = true

        if
            let containerView = searchController.searchBar.value(forKey: "_scopeBarContainerView") as? UIView,
            !containerView.subviews.contains(where: { String(describing: $0.classForCoder).contains("UIHostingView") })
        {
            containerView.clipsToBounds = false
            containerView.addSubview(headerHostingController.view)

            NSLayoutConstraint.activate([
                headerHostingController.view.topAnchor.constraint(equalTo: containerView.topAnchor),
                headerHostingController.view.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
                headerHostingController.view.leadingAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.leadingAnchor),
                headerHostingController.view.trailingAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.trailingAnchor)
            ])
        }

        addChild(mainHostingController)
        view.addSubview(mainHostingController.view)
        mainHostingController.didMove(toParent: self)

        let filtersData = UserDefaults.standard.data(forKey: "Search.filters")
        if let filtersData {
            let enabledFilters = try? JSONDecoder().decode([FilterValue].self, from: filtersData)
            filters = enabledFilters ?? []
        }

        Task {
            await loadSources()
        }
    }

    func constrain() {
        mainHostingController.view.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            mainHostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
            mainHostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            mainHostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mainHostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    func observe() {
        NotificationCenter.default.publisher(for: HiddenLibrary.changed)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.viewModel.search(query: "", delay: true)
                self.viewModel.results = []
                self.searchController.searchBar.text = ""
                self.searchText = ""
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .updateSourceList)
            .sink { [weak self] _ in
                guard let self else { return }
                Task {
                    await self.loadSources()
                }
            }
            .store(in: &cancellables)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // fixes scope bar being hidden when dismissing and re-presenting the view
        if let containerView = searchController.searchBar.value(forKey: "_scopeBarContainerView") as? UIView {
            containerView.alpha = 1
            containerView.isHidden = false
        }
    }

    func search(for query: String) {
        loadViewIfNeeded()
        viewModel.isLoading = !query.isEmpty
        searchText = query
        searchController.searchBar.text = query

        Task {
            if !hasLoadedSources {
                await loadSources()
            }
            guard searchText == query else { return }
            viewModel.search(query: query, delay: false)
        }
    }

    private func updateHostingControllers() {
        mainHostingController.rootView = mainView
        headerHostingController.rootView = headerView
    }

    private func loadSources() async {
        sources = await SourceManager.shared.getLoadedSources(sorted: true).filter { HiddenMode.shows($0.toInfo()) }
        hasLoadedSources = true

        // ensure filters don't reference removed sources
        filters = filters.compactMap {
            switch $0 {
                case let .multiselect(id, included, excluded):
                    if id == "sources" {
                        let validSourceIds = Set(sources.map { $0.key })
                        let filteredIncluded = included.filter { validSourceIds.contains($0) }
                        let filteredExcluded = excluded.filter { validSourceIds.contains($0) }
                        if filteredIncluded.isEmpty && filteredExcluded.isEmpty {
                            return nil
                        }
                        return .multiselect(
                            id: id,
                            included: filteredIncluded,
                            excluded: filteredExcluded
                        )
                    }
                default:
                    break
            }
            return $0
        }
    }

    private func loadSourceLanguages() {
        var languages: Set<String> = []
        for source in viewModel.sources {
            languages.formUnion(source.getSelectedLanguages())
        }
        let hasMulti = languages.remove("multi") != nil
        var sortedLanguages = languages.sorted()
        if hasMulti {
            sortedLanguages.insert("multi", at: 0)
        }
        sourceLanguages = sortedLanguages.map { code in
            (
                title: SourceLanguage.displayName(for: code),
                value: code
            )
        }

        // ensure filters don't reference removed languages
        filters = filters.compactMap {
            switch $0 {
                case let .multiselect(id, included, excluded):
                    if id == "languages" {
                        let validLanguages = Set(sourceLanguages.map { $0.value })
                        let filteredIncluded = included.filter { validLanguages.contains($0) }
                        let filteredExcluded = excluded.filter { validLanguages.contains($0) }
                        if filteredIncluded.isEmpty && filteredExcluded.isEmpty {
                            return nil
                        }
                        return .multiselect(
                            id: id,
                            included: filteredIncluded,
                            excluded: filteredExcluded
                        )
                    }
                default:
                    break
            }
            return $0
        }
    }

    private func saveFilters() {
        let filtersData = try? JSONEncoder().encode(filters)
        if let filtersData {
            UserDefaults.standard.setValue(filtersData, forKey: "Search.filters")
        }
    }

    private func open(result: SearchContentView.ViewModel.SearchResult) {
        if let legacySource = result.source.legacySource {
            let sourceController = SourceViewController(source: legacySource)
            sourceController.hidesListings = true
            sourceController.navigationItem.searchController?.searchBar.text = searchText
            Task {
                await sourceController.viewModel.setTitleQuery(searchText)
                await sourceController.viewModel.setCurrentPage(1)
                await sourceController.viewModel.setManga(result.result.entries.map { $0.toOld().toInfo() })
                await sourceController.viewModel.setHasMore(result.result.hasNextPage)
                navigationController?.pushViewController(sourceController, animated: true)
            }
        } else {
            let sourceController = NewSourceViewController(source: result.source, onlySearch: true, searchQuery: searchText)
            navigationController?.pushViewController(sourceController, animated: true)
        }
    }
}

// MARK: Barcode Scanning
extension SearchViewController {
    private func showBarcodeScanner() {
        let scanner = BarcodeScannerViewController { [weak self] isbn in
            self?.search(isbn: isbn)
        }
        let scannerNavigationController = UINavigationController(rootViewController: scanner)
        scannerNavigationController.modalPresentationStyle = .fullScreen
        present(scannerNavigationController, animated: true)
    }

    private func showPaper(_ volume: PaperVolume? = nil) {
        present(UIHostingController(rootView: PaperLibraryView(volume: volume)), animated: true)
    }

    private func search(isbn: String) {
        if let existing = PaperLibraryView.find(isbn), existing.digital.map(HiddenLibrary.onScreen().contains) != true {
            let alert = UIAlertController(title: NSLocalizedString("PAPER_DUPLICATE"), message: existing.series, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("PAPER_LIBRARY"), style: .default) { [weak self] _ in
                self?.showPaper(existing)
            })
            alert.addAction(UIAlertAction(title: NSLocalizedString("SEARCH"), style: .default) { [weak self] _ in
                self?.search(for: existing.series)
            })
            alert.addAction(UIAlertAction(title: NSLocalizedString("CANCEL"), style: .cancel))
            present(alert, animated: true)
            return
        }
        let appDelegate = UIApplication.shared.appDelegate
        appDelegate?.showLoadingIndicator {
            Task { @MainActor in
                let book = await BookLookup.edition(isbn: isbn)
                await appDelegate?.hideLoadingIndicator()
                self.showTitles(book, isbn: isbn)
            }
        }
    }

    private func showTitles(_ book: BookLookup.Edition, isbn: String) {
        let titles = book.titles
        let alert = UIAlertController(
            title: NSLocalizedString(titles.isEmpty ? "BOOK_NOT_FOUND" : "CHOOSE_TITLE"),
            message: titles.isEmpty
                ? String(format: NSLocalizedString("BOOK_NOT_FOUND_TEXT_%@"), isbn)
                : NSLocalizedString("CHOOSE_TITLE_TEXT"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: NSLocalizedString("PAPER_OWN"), style: .default) { [weak self] _ in
            self?.showPaper(PaperVolume(isbn: isbn, series: titles.first ?? "", number: book.number ?? 1))
        })
        for title in titles {
            alert.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.search(for: title)
            })
        }
        alert.addAction(UIAlertAction(title: NSLocalizedString("CANCEL"), style: .cancel))
        present(alert, animated: true)
    }
}

// MARK: UISearchBarDelegate
extension SearchViewController: UISearchBarDelegate {
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        // update search text for the search results
        self.searchText = searchText
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        // trigger search commit (immediate search without delay)
        self.searchCommitToggle.toggle()
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        searchText = ""
    }

    func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) {
        isSearchBarActive = true
    }

    func searchBarTextDidEndEditing(_ searchBar: UISearchBar) {
        isSearchBarActive = false
    }
}
