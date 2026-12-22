import Foundation
import UserNotifications

/// Brings back an excerpt from time to time, with notifications planned on the device.
struct ClipReminder: Codable, Equatable {
    enum Frequency: String, Codable, CaseIterable { case never, daily, weekly }

    var frequency = Frequency.never
    /// Only for the weekly reminder, from 1 for Sunday like `Calendar`.
    var weekday = 1
    var hour = 20
    var minute = 0

    static let key = "Library.clipReminder.v1"
    static let clipInfoKey = "clipId"
    private static let prefix = "clip."

    static func load(from defaults: UserDefaults = .standard) -> Self {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    func save(to defaults: UserDefaults = .standard) throws {
        defaults.set(try JSONEncoder().encode(self), forKey: Self.key)
    }

    /// The next reminders. Each date always gets the same excerpt, so that planning again does not repeat one.
    func plan(_ clips: [Clip], after now: Date, calendar: Calendar = .current) -> [(date: Date, clip: Clip)] {
        guard frequency != .never, !clips.isEmpty else { return [] }
        var parts = DateComponents(hour: hour, minute: minute)
        if frequency == .weekly { parts.weekday = weekday }
        var dates: [Date] = []
        // the app plans again each time it opens
        while dates.count < (frequency == .daily ? 14 : 8),
              let next = calendar.nextDate(after: dates.last ?? now, matching: parts, matchingPolicy: .nextTime) {
            dates.append(next)
        }
        let oldestFirst = Array(clips.reversed())
        return dates.map { date in
            let day = calendar.dateComponents([.day], from: Date(timeIntervalSince1970: 0), to: date).day ?? 0
            return (date, oldestFirst[(frequency == .daily ? day : day / 7) % oldestFirst.count])
        }
    }

    @MainActor private static var planning: Task<Void, Never>?

    /// Plans the reminders again after any change of the excerpts, the setting or the hidden series.
    @MainActor
    static func reschedule() {
        let previous = planning
        planning = Task {
            await previous?.value
            let center = UNUserNotificationCenter.current()
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            for (date, clip) in load().plan(ClipStore.withoutHidden(ClipStore.load()), after: Date()) {
                let day = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                let trigger = UNCalendarNotificationTrigger(dateMatching: day, repeats: false)
                let identifier = prefix + String(Int(date.timeIntervalSince1970))
                try? await center.add(.init(identifier: identifier, content: content(for: clip), trigger: trigger))
            }
        }
    }

    private static func content(for clip: Clip) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = clip.title
        content.body = [clip.excerpt, clip.comment, clip.place ?? ""].first { !$0.isEmpty } ?? NSLocalizedString("CLIP_REMINDER_BODY")
        content.sound = .default
        content.userInfo = [clipInfoKey: clip.id.uuidString]
        if let series = clip.series {
            // takes the notification back if the series is hidden later
            content.userInfo[NotificationManager.sourceIdInfoKey] = series.sourceKey
            content.userInfo[NotificationManager.mangaIdInfoKey] = series.mangaKey
        }
        if let file = ClipStore.imageFile(clip) {
            // the system takes the file it is given
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
            if (try? FileManager.default.copyItem(at: file, to: copy)) != nil,
               let attachment = try? UNNotificationAttachment(identifier: "", url: copy) {
                content.attachments = [attachment]
            }
        }
        return content
    }
}
