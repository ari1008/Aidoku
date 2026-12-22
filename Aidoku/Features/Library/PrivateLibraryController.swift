import LocalAuthentication
import UIKit
import UserNotifications

final class PrivateNavigationController: UINavigationController {
    /// Opens the hidden space once the owner of the device is recognised.
    static func open(from presenter: UIViewController) async {
        guard await authenticate() else { return }
        guard presenter.view.window?.windowScene?.activationState == .foregroundActive,
              presenter.presentedViewController == nil else { return }
        let controller = PrivateNavigationController(rootViewController: PrivateLibraryController(style: .insetGrouped))
        controller.modalPresentationStyle = .fullScreen
        presenter.present(controller, animated: true)
    }

    /// Says why when the owner of the device cannot be recognised, such as when it has no passcode.
    static func authenticate() async -> Bool {
        do {
            return try await LAContext().evaluatePolicy(
                .deviceOwnerAuthentication, localizedReason: NSLocalizedString("AUTH_FOR_LIBRARY")
            )
        } catch {
            let quiet: [LAError.Code] = [.userCancel, .appCancel, .systemCancel]
            if !quiet.contains(where: { $0 == (error as? LAError)?.code }) {
                UIApplication.shared.appDelegate?.presentAlert(
                    title: NSLocalizedString("HIDDEN_SPACE"), message: error.localizedDescription
                )
            }
            return false
        }
    }
}

extension LibraryViewController {
    @objc func openPrivateLibrary(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, navigationController?.topViewController === self,
              let bar = navigationController?.navigationBar, presentedViewController == nil else { return }
        let point = gesture.location(in: bar)
        guard bar.containsTitle(title, at: point) else { return }
        Task { await PrivateNavigationController.open(from: self) }
    }

    /// Shows the adult series among the others, or hides them again.
    @objc func toggleAdult() {
        Task {
            if !AdultContent.revealed {
                guard await PrivateNavigationController.authenticate() else { return }
            }
            AdultContent.revealed.toggle()
            HiddenLibrary.load().commitVisibility()
        }
    }

    func hideActions(for id: MangaIdentifier) -> [UIAction] {
        [false, true].map { wholeSource in
            let title = NSLocalizedString(wholeSource ? "HIDE_SOURCE" : "HIDE_SERIES")
            return UIAction(title: title) { [weak self] _ in
                let alert = UIAlertController(title: title, message: NSLocalizedString("HIDE_NOTICE"), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: NSLocalizedString("CANCEL"), style: .cancel))
                alert.addAction(UIAlertAction(title: title, style: .default) { _ in
                    var rules = HiddenLibrary.load()
                    if wholeSource {
                        rules.sources.insert(id.sourceKey)
                    } else {
                        rules.series.insert(id)
                    }
                    rules.commitVisibility()
                })
                self?.present(alert, animated: true)
            }
        }
    }
}

private extension UIView {
    func containsTitle(_ title: String?, at point: CGPoint) -> Bool {
        guard !isHidden, alpha > 0, bounds.contains(point) else { return false }
        if let label = self as? UILabel, label.text == title { return true }
        return subviews.contains { $0.containsTitle(title, at: $0.convert(point, from: self)) }
    }
}

extension HiddenLibrary {
    @MainActor func commitVisibility() {
        do {
            try save()
        } catch {
            LogManager.logger.error("Could not save library visibility")
            return
        }
        NotificationCenter.default.post(name: HiddenLibrary.changed, object: nil)
        NotificationCenter.default.post(name: .updateLibrary, object: nil)
        NotificationCenter.default.post(name: .updateHistory, object: nil)
        Task {
            let center = UNUserNotificationCenter.current()
            let ids = await center.deliveredNotifications().compactMap { notification -> String? in
                let request = notification.request
                let info = request.content.userInfo
                guard let source = info[NotificationManager.sourceIdInfoKey] as? String,
                      let manga = info[NotificationManager.mangaIdInfoKey] as? String,
                      contains(.init(sourceKey: source, mangaKey: manga)) else { return nil }
                return request.identifier
            }
            center.removeDeliveredNotifications(withIdentifiers: ids)
            await YearInReviewManager.shared.clear()
        }
    }
}

private final class PrivateLibraryController: UITableViewController {
    private var items: [MangaInfo] = []
    private var sources: [String] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
    }

    private func reload() {
        let rules = HiddenLibrary.load()
        sources = rules.sources.sorted()
        let database = CoreDataManager.shared
        items = database.getLibraryManga(context: database.context).compactMap { object -> MangaInfo? in
            guard let manga = object.manga, rules.contains(manga.identifier) else { return nil }
            return MangaInfo(id: manga.identifier, coverUrl: manga.cover.flatMap(URL.init(string:)), title: manga.title)
        }.sorted { ($0.title ?? "") < ($1.title ?? "") }
        title = NSLocalizedString("HIDDEN_SPACE") + " (\(items.count))"
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 2 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? items.count : sources.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        if indexPath.section == 0 {
            let item = items[indexPath.row]
            cell.textLabel?.text = item.title
            cell.detailTextLabel?.text = item.id.sourceKey
            cell.accessoryType = .disclosureIndicator
        } else {
            cell.textLabel?.text = sources[indexPath.row]
            cell.detailTextLabel?.text = NSLocalizedString("SHOW_SOURCE")
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if indexPath.section == 0 {
            let detail = MangaViewController(manga: items[indexPath.row], parent: self)
            navigationController?.pushViewController(detail, animated: true)
        } else {
            var rules = HiddenLibrary.load()
            rules.sources.remove(sources[indexPath.row])
            rules.commitVisibility()
            reload()
        }
    }

    override func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard indexPath.section == 0 else { return nil }
        let id = items[indexPath.row].id
        guard !sources.contains(id.sourceKey) else { return nil }
        let action = UIContextualAction(style: .normal, title: NSLocalizedString("SHOW_SERIES")) { [weak self] _, _, done in
            var rules = HiddenLibrary.load()
            rules.series.remove(id)
            rules.adult.remove(id)
            AdultContent.keepShown(id)
            rules.commitVisibility()
            done(true)
            self?.reload()
        }
        return UISwipeActionsConfiguration(actions: [action])
    }
}
