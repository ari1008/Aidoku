import AidokuRunner
import LocalAuthentication
import UIKit
import UserNotifications

/// While it is on, hidden series and sources show like any other. While it is off, nothing says that they exist.
enum HiddenMode {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var state = false

    /// Read from database queues as well. Never saved, so that the app always opens with the mode off.
    private(set) static var isOn: Bool {
        get { lock.withLock { state } }
        set { lock.withLock { state = newValue } }
    }

    static func shows(_ source: SourceInfo) -> Bool {
        isOn || !(HiddenLibrary.load().sources.contains(source.sourceId) || AdultContent.matches(source: source))
    }

    @MainActor
    static func turnOn() async {
        guard !isOn, await authenticate() else { return }
        isOn = true
        watchActivity()
        refresh()
    }

    /// Also leaves every screen that could still show a hidden series.
    @MainActor
    static func turnOff() {
        guard isOn else { return }
        isOn = false
        watch?.cancel()
        activity.view?.removeGestureRecognizer(activity)
        if let root = UIApplication.shared.firstKeyWindow?.rootViewController {
            root.dismiss(animated: false)
            popToRoot(in: root)
        }
        refresh()
    }

    // MARK: Inactivity

    @MainActor private static var lastActivity: UInt64 = 0
    @MainActor private static var watch: Task<Void, Never>?
    @MainActor private static let activity = ActivityRecognizer()

    /// Touches and page changes keep the mode on.
    @MainActor
    static func noteActivity() {
        lastActivity = clock_gettime_nsec_np(CLOCK_MONOTONIC)
    }

    static func remaining(since last: UInt64, now: UInt64, minutes: Int) -> UInt64 {
        let limit = UInt64(max(minutes, 1)) * 60 * NSEC_PER_SEC
        let idle = now > last ? now - last : 0
        return idle < limit ? limit - idle : 0
    }

    @MainActor
    private static var remaining: UInt64 {
        // this clock also runs while the device sleeps, and ignores changes of the date
        remaining(
            since: lastActivity, now: clock_gettime_nsec_np(CLOCK_MONOTONIC), minutes: AppSettings.library.hiddenModeMinutes.get()
        )
    }

    @MainActor
    private static func watchActivity() {
        noteActivity()
        UIApplication.shared.firstKeyWindow?.addGestureRecognizer(activity)
        watch?.cancel()
        watch = Task {
            while !Task.isCancelled, isOn {
                // the reader keeps the screen awake while it scrolls by itself
                if UIApplication.shared.isIdleTimerDisabled, UIApplication.shared.applicationState == .active { noteActivity() }
                if turnOffIfIdle() { return }
                try? await Task.sleep(nanoseconds: min(remaining, 10 * NSEC_PER_SEC))
            }
        }
    }

    /// - Returns: True if the mode was on for too long without activity, and is now off.
    @MainActor
    @discardableResult
    static func turnOffIfIdle() -> Bool {
        guard isOn, remaining == 0 else { return false }
        turnOff()
        return true
    }

    @MainActor
    private static func popToRoot(in controller: UIViewController) {
        (controller as? UINavigationController)?.popToRootViewController(animated: false)
        controller.children.forEach(popToRoot)
    }

    @MainActor
    private static func refresh() {
        HiddenLibrary.load().postChange()
        NotificationCenter.default.post(name: .updateSourceList, object: nil)
    }

    /// Face ID or Touch ID, or the passcode of the device.
    @MainActor
    private static func authenticate() async -> Bool {
        let reason = NSLocalizedString("AUTH_FOR_LIBRARY")
        do {
            return try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            // such as a device without a passcode
            let quiet: [LAError.Code] = [.userCancel, .appCancel, .systemCancel]
            if !quiet.contains(where: { $0 == (error as? LAError)?.code }) {
                UIApplication.shared.appDelegate?.presentAlert(title: reason, message: error.localizedDescription)
            }
            return false
        }
    }
}

/// Sees every touch of a window without ever taking one.
private final class ActivityRecognizer: UIGestureRecognizer {
    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        HiddenMode.noteActivity()
        state = .failed
    }
}

/// A long press on the title of a screen. The bar does not always receive touches on its large title, so this
/// belongs on the view of the navigation controller.
final class TitlePress: UILongPressGestureRecognizer, UIGestureRecognizerDelegate {
    weak var controller: UIViewController?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        delegate = self
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard
            let controller, let navigation = controller.navigationController,
            navigation.topViewController === controller, navigation.presentedViewController == nil
        else { return false }
        let bar = navigation.navigationBar
        guard bar.bounds.contains(touch.location(in: bar)) else { return false }
        if let search = controller.navigationItem.searchController?.searchBar, search.window != nil,
           search.bounds.contains(touch.location(in: search)) {
            return false
        }
        // the buttons keep their own long press
        return !sequence(first: touch.view, next: { $0?.superview }).contains { $0 is UIControl }
    }

    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }
}

extension LibraryViewController {
    @objc func turnOnHiddenMode(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, !isEditing else { return }
        Task { await HiddenMode.turnOn() }
    }

    /// Only there while the mode is on: a tap turns it off, a long press gives its setting.
    func makeHiddenModeButton() -> UIBarButtonItem {
        let title = NSLocalizedString("HIDDEN_MODE_OFF")
        let item = UIBarButtonItem(
            title: title,
            image: UIImage(systemName: "eye"),
            primaryAction: UIAction(title: title, image: UIImage(systemName: "eye")) { _ in HiddenMode.turnOff() },
            menu: UIMenu(children: [
                UIDeferredMenuElement.uncached { completion in
                    let setting = AppSettings.library.hideAdult
                    let limit = AppSettings.library.hiddenModeMinutes
                    let durations = [1, 5, 15, 30, 60].map { minutes in
                        UIAction(
                            title: String(format: NSLocalizedString("HIDDEN_MODE_%lld_MIN"), minutes),
                            state: limit.get() == minutes ? .on : .off
                        ) { _ in limit.set(minutes) }
                    }
                    completion([
                        UIAction(title: NSLocalizedString("HIDE_ADULT"), state: setting.get() ? .on : .off) { _ in
                            setting.set(!setting.get())
                            Task { await AdultContent.hide() }
                        },
                        UIMenu(title: NSLocalizedString("HIDDEN_MODE_AFTER"), options: .displayInline, children: durations)
                    ])
                }
            ])
        )
        item.accessibilityLabel = title
        return item
    }

    func hideActions(for id: MangaIdentifier) -> [UIAction] {
        let rules = HiddenLibrary.load()
        if rules.sources.contains(id.sourceKey) {
            return [UIAction(title: NSLocalizedString("SHOW_SOURCE"), image: UIImage(systemName: "eye")) { _ in
                var rules = HiddenLibrary.load()
                rules.sources.remove(id.sourceKey)
                rules.commitVisibility()
            }]
        }
        if rules.contains(id) {
            return [UIAction(title: NSLocalizedString("SHOW_SERIES"), image: UIImage(systemName: "eye")) { _ in
                var rules = HiddenLibrary.load()
                rules.series.remove(id)
                rules.adult.remove(id)
                AdultContent.keepShown(id)
                rules.commitVisibility()
            }]
        }
        return [false, true].map { wholeSource in
            let title = NSLocalizedString(wholeSource ? "HIDE_SOURCE" : "HIDE_SERIES")
            return UIAction(title: title, image: UIImage(systemName: "eye.slash")) { [weak self] _ in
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

extension HiddenLibrary {
    @MainActor func commitVisibility() {
        do {
            try save()
        } catch {
            LogManager.logger.error("Could not save library visibility")
            return
        }
        postChange()
        Task { await YearInReviewManager.shared.clear() }
    }

    /// Refreshes the screens, and takes back the notifications of hidden series.
    @MainActor func postChange() {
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
            ClipReminder.reschedule()
        }
    }
}
