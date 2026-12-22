import UIKit

extension LibraryViewController {
    func typeMenu(for id: MangaIdentifier? = nil, source: Bool = false) -> UIMenu {
        let types = SeriesTypes.load()
        let current: SeriesType?
        let title: String
        if let id {
            current = source ? types.sources[id.sourceKey] : types.series[id]
            title = NSLocalizedString(source ? "DEFAULT_SOURCE_TYPE" : "SERIES_TYPE")
        } else {
            current = types.filter
            title = NSLocalizedString("FILTER_SERIES_TYPE")
        }
        let options: [SeriesType?] = [nil] + SeriesType.allCases
        let actions = options.map { option in
            UIAction(
                title: option?.title ?? NSLocalizedString(id == nil ? "ALL_TYPES" : "TYPE_AUTO"),
                state: option == current ? .on : .off
            ) { _ in
                var updated = SeriesTypes.load()
                if let id {
                    if source {
                        updated.sources[id.sourceKey] = option
                    } else {
                        updated.series[id] = option
                    }
                } else {
                    updated.filter = option
                }
                do {
                    try updated.save()
                    NotificationCenter.default.post(name: .updateLibrary, object: nil)
                    if let id, option != nil {
                        Task { await TrackerManager.shared.bindEnhancedTrackers(afterTypeChange: id, source: source) }
                    }
                } catch {
                    LogManager.logger.error("Could not save reading type")
                }
            }
        }
        let menu = UIMenu(title: title, children: actions)
        if id == nil { menu.subtitle = current?.title }
        return menu
    }
}
