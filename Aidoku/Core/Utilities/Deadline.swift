import Foundation

/// Gives up on an answer after a while, also when the work ignores its cancellation, as sources can.
func withDeadline<T: Sendable>(seconds: UInt64, _ work: @escaping @Sendable () async -> T?) async -> T? {
    let (answers, continuation) = AsyncStream.makeStream(of: T?.self)
    let task = Task { continuation.yield(await work()) }
    let timer = Task {
        try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
        continuation.yield(nil)
    }
    defer {
        task.cancel()
        timer.cancel()
        continuation.finish()
    }
    for await answer in answers { return answer }
    return nil
}
