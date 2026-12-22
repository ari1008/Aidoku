//
//  CoreDataManager.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 8/2/22.
//

import CloudKit
import Combine
import CoreData

final class CoreDataManager: @unchecked Sendable {
    static let shared = CoreDataManager()

    static let containerID = Bundle.main
        .infoDictionary?["ICLOUD_CONTAINER_ID"] as? String ?? "iCloud.\(Bundle.main.bundleIdentifier!)"

    let container: NSPersistentCloudKitContainer

    @MainActor
    var context: NSManagedObjectContext {
        container.viewContext
    }

    // only accessed from init
    private var cancellables: Set<AnyCancellable> = []

    private let remoteHistoryQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.aidoku.remote-history"
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    // only accessed from remoteHistoryQueue
    private var lastHistoryToken: NSPersistentHistoryToken?
    private var didLoadHistoryToken = false
    private var lastHistoryPurge: Date?
    private var usesCloudKitMirroring: Bool
    // only accessed from remoteHistoryQueue. The first exchange looks for all copies left by an earlier run
    private var waitingCopies = LibraryMerge.entities

    private static let historyTokenUrl = FileManager.default.applicationSupportDirectory
        .appendingPathComponent("historyToken.data")
    /// How far back a cold start looks when no token has been stored yet.
    private static let historyColdStartWindow: TimeInterval = 24 * 60 * 60
    /// How much history to keep around while mirroring is running, which needs it to export.
    private static let historyRetention: TimeInterval = 7 * 24 * 60 * 60
    /// Purging on every remote change notification would run once per save, so throttle it.
    private static let historyPurgeInterval: TimeInterval = 60 * 60

    /// Whether what is removed here can also disappear from the other devices.
    static var isSyncOn: Bool { AppSettings.general.icloudSync.get() }

    private static var shouldUseiCloud: Bool {
        isSyncOn && FileManager.default.ubiquityIdentityToken != nil
    }

    private init() {
        let usesCloudKitMirroring = Self.shouldUseiCloud
        self.usesCloudKitMirroring = usesCloudKitMirroring
        self.container = Self.createContainer(usesCloudKitMirroring: usesCloudKitMirroring)

        NotificationCenter.default.publisher(
            for: .NSPersistentStoreRemoteChange,
            object: container.persistentStoreCoordinator
        )
        .sink { [weak self] _ in
            self?.storeRemoteChange()
        }
        .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSPersistentCloudKitContainer.eventChangedNotification, object: container)
            .sink { [weak self] in self?.cloudEventEnded($0) }
            .store(in: &cancellables)

        Publishers.Merge(
            NotificationCenter.default.publisher(for: .init(AppSettings.general.icloudSync.key)),
            NotificationCenter.default.publisher(for: NSNotification.Name.NSUbiquityIdentityDidChange)
        )
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.updateCloudConfiguration()
                }
            }
            .store(in: &cancellables)
    }

    static func createContainer(usesCloudKitMirroring: Bool) -> NSPersistentCloudKitContainer {
        let container = NSPersistentCloudKitContainer(name: "Aidoku")

        let storeDirectory = FileManager.default.applicationSupportDirectory

        let cloudDescription = NSPersistentStoreDescription(url: storeDirectory.appendingPathComponent("Aidoku.sqlite"))
        cloudDescription.configuration = "Cloud"
        cloudDescription.shouldMigrateStoreAutomatically = true
        cloudDescription.shouldInferMappingModelAutomatically = true

        cloudDescription.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        cloudDescription.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)

        let localDescription = NSPersistentStoreDescription(url: storeDirectory.appendingPathComponent("Local.sqlite"))
        localDescription.configuration = "Local"
        localDescription.shouldMigrateStoreAutomatically = true
        localDescription.shouldInferMappingModelAutomatically = true

        if usesCloudKitMirroring {
            cloudDescription.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(
                containerIdentifier: CoreDataManager.containerID)
        } else {
            cloudDescription.cloudKitContainerOptions = nil
        }

        container.persistentStoreDescriptions = [
            cloudDescription,
            localDescription
        ]

        container.viewContext.automaticallyMergesChangesFromParent = true
        container.viewContext.mergePolicy = NSMergePolicy(merge: .mergeByPropertyObjectTrumpMergePolicyType)

        container.loadPersistentStores { _, error in
            if let error = error as NSError? {
                LogManager.logger.error("Error loading persistent stores \(error), \(error.userInfo)")
            }
        }

//        do {
//            try container.initializeCloudKitSchema(options: [.printSchema])
//        } catch {
//            print("error initializing cloudkit schema:", error)
//        }

        return container
    }

    @MainActor
    func save() {
        do {
            try context.save()
        } catch {
            LogManager.logger.error("CoreDataManager.save: \(error.localizedDescription)")
        }
    }

//    func saveIfNeeded() {
//        if context.hasChanges {
//            save()
//        }
//    }

    func remove(_ objectID: NSManagedObjectID) {
        container.performBackgroundTask { context in
            let object = context.object(with: objectID)
            context.delete(object)
            try? context.save()
        }
    }

    /// Clear all objects from fetch request.
    func clear<T: NSManagedObject>(request: NSFetchRequest<T>, context: NSManagedObjectContext) {
        let deleteRequest = NSBatchDeleteRequest(fetchRequest: (request as? NSFetchRequest<NSFetchRequestResult>)!)
        do {
            _ = try context.execute(deleteRequest)
        } catch {
            LogManager.logger.error("CoreDataManager.clear: \(error.localizedDescription)")
        }
    }

    func queueClear<T: NSManagedObject>(request: NSFetchRequest<T>, context: NSManagedObjectContext) {
        let objects = (try? context.fetch(request)) ?? []
        for object in objects {
            context.delete(object)
        }
    }

    @MainActor
    func updateCloudConfiguration() {
        let usesCloudKitMirroring = Self.shouldUseiCloud
        remoteHistoryQueue.addOperation { [weak self] in
            self?.usesCloudKitMirroring = usesCloudKitMirroring
        }

        guard let cloudDescription = self.container.persistentStoreDescriptions.first else { return }
        if usesCloudKitMirroring {
            cloudDescription.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: CoreDataManager.containerID)
        } else {
            cloudDescription.cloudKitContainerOptions = nil
        }
    }

    // TODO: clean this up
    func migrateChapterHistory(progress: (@Sendable (Float) -> Void)? = nil) async {
        LogManager.logger.info("Beginning chapter history migration for 0.6")

        await container.performBackgroundTask { context in
            let request = HistoryObject.fetchRequest()
            let historyObjects = (try? context.fetch(request)) ?? []
            let total = Float(historyObjects.count)
            var i: Float = 0
            var count = 0
            for historyObject in historyObjects {
                progress?(i / total)
                i += 1
                guard
                    historyObject.chapter == nil,
                    let chapterObject = self.getChapter(
                        chapterId: historyObject.identifier,
                        context: context
                    )
                else { continue }
                historyObject.chapter = chapterObject
                count += 1
            }
            try? context.save()

            LogManager.logger.info("Migrated \(count)/\(historyObjects.count) history objects")
        }
    }
}

extension CoreDataManager {
    func storeRemoteChange() {
        remoteHistoryQueue.addOperation { [weak self] in
            guard let self else { return }
            guard self.usesCloudKitMirroring else {
                self.purgeHistory(before: Date())
                return
            }
            let context = self.container.newBackgroundContext()
            context.mergePolicy = NSMergePolicy(merge: .mergeByPropertyObjectTrumpMergePolicyType)
            context.performAndWait {
                let historyFetchRequest = NSPersistentHistoryTransaction.fetchRequest!
                let request: NSPersistentHistoryChangeRequest
                if let token = self.historyToken() {
                    request = .fetchHistory(after: token)
                } else {
                    request = .fetchHistory(after: Date().addingTimeInterval(-Self.historyColdStartWindow))
                }
                request.fetchRequest = historyFetchRequest

                var result = (try? context.execute(request)) as? NSPersistentHistoryResult
                if result == nil && self.historyToken() != nil {
                    self.clearHistoryToken()
                    let fallback = NSPersistentHistoryChangeRequest.fetchHistory(
                        after: Date().addingTimeInterval(-Self.historyColdStartWindow)
                    )
                    fallback.fetchRequest = historyFetchRequest
                    result = (try? context.execute(fallback)) as? NSPersistentHistoryResult
                }
                guard
                    let transactions = result?.result as? [NSPersistentHistoryTransaction],
                    !transactions.isEmpty
                else { return }

                var newEntities: Set<String> = []
                var shouldUpdateLibrary = false
                var shouldUpdateHistory = false

                for
                    transaction in transactions
                    where transaction.changes != nil && transaction.author == "NSCloudKitMirroringDelegate.import"
                {
                    for
                        change in transaction.changes!
                        where LibraryMerge.entities.contains(change.changedObjectID.entity.name ?? "")
                            || change.changedObjectID.entity.name == LibraryMangaObject.entity().name
                    {
                        shouldUpdateLibrary = true
                        if change.changedObjectID.entity.name == HistoryObject.entity().name {
                            shouldUpdateHistory = true
                        }
                        if change.changeType == .insert, let name = change.changedObjectID.entity.name {
                            newEntities.insert(name)
                        }
                    }
                }

                if !newEntities.isEmpty {
                    self.mergeCopies(newEntities.union(self.waitingCopies))
                }

                self.setHistoryToken(transactions.last!.token)

                if shouldUpdateLibrary {
                    Task { @MainActor [shouldUpdateHistory] in
                        // before anything shows the new series
                        await AdultContent.hide()
                        NotificationCenter.default.post(name: .updateLibrary, object: nil)
                        if shouldUpdateHistory {
                            NotificationCenter.default.post(name: .updateHistory, object: nil)
                        }
                    }
                }
            }
            self.purgeHistory(before: Date().addingTimeInterval(-Self.historyRetention))
        }
    }

    private func purgeHistory(before date: Date) {
        let now = Date()
        if let lastHistoryPurge, now.timeIntervalSince(lastHistoryPurge) < Self.historyPurgeInterval {
            return
        }
        lastHistoryPurge = now

        let context = container.newBackgroundContext()
        context.performAndWait {
            do {
                try context.execute(NSPersistentHistoryChangeRequest.deleteHistory(before: date))
            } catch {
                LogManager.logger.error("purgeHistory: \(error.localizedDescription)")
            }
        }
    }

    private func historyToken() -> NSPersistentHistoryToken? {
        if !didLoadHistoryToken {
            didLoadHistoryToken = true
            if let data = try? Data(contentsOf: Self.historyTokenUrl) {
                lastHistoryToken = try? NSKeyedUnarchiver.unarchivedObject(
                    ofClass: NSPersistentHistoryToken.self,
                    from: data
                )
            }
        }
        return lastHistoryToken
    }

    private func clearHistoryToken() {
        didLoadHistoryToken = true
        lastHistoryToken = nil
        Self.historyTokenUrl.removeItem()
    }

    private func setHistoryToken(_ token: NSPersistentHistoryToken) {
        didLoadHistoryToken = true
        lastHistoryToken = token
        guard
            let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
        else { return }
        try? data.write(to: Self.historyTokenUrl, options: .atomic)
    }

    /// Joins the copies that iCloud brought. Those it does not know yet wait for the end of the next exchange.
    private func mergeCopies(_ entities: Set<String>) {
        guard !entities.isEmpty else { return }
        let context = container.newBackgroundContext()
        context.mergePolicy = NSMergePolicy(merge: .mergeByPropertyObjectTrumpMergePolicyType)
        context.performAndWait {
            waitingCopies = LibraryMerge(context: context) { [container] id in
                container.recordID(for: id)?.recordName
            }.run(entities)
            guard context.hasChanges else { return }
            do {
                try context.save()
            } catch {
                LogManager.logger.error("mergeCopies: \(error.localizedDescription)")
                waitingCopies = entities
            }
        }
    }

    private func cloudEventEnded(_ notification: Notification) {
        let key = NSPersistentCloudKitContainer.eventNotificationUserInfoKey
        guard
            let event = notification.userInfo?[key] as? NSPersistentCloudKitContainer.Event,
            event.endDate != nil
        else { return }
        if let error = event.error {
            LogManager.logger.error("iCloud sync: \(error.localizedDescription)")
        }
        guard event.succeeded, event.type != .setup else { return }
        remoteHistoryQueue.addOperation { [weak self] in
            guard let self else { return }
            self.mergeCopies(self.waitingCopies)
        }
    }
}
