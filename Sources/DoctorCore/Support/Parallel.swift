import Foundation

/// Maps `transform` over `items` on several threads, preserving order.
func parallelMap<Input: Sendable, Output: Sendable>(
    _ items: [Input],
    maxConcurrency: Int = ProcessInfo.processInfo.activeProcessorCount,
    _ transform: @Sendable (Input) -> Output
) -> [Output] {
    guard items.count > 1, maxConcurrency > 1 else {
        return items.map(transform)
    }
    let results = LockedResults<Output>(count: items.count)
    let limit = DispatchSemaphore(value: maxConcurrency)
    DispatchQueue.concurrentPerform(iterations: items.count) { index in
        limit.wait()
        defer { limit.signal() }
        results.set(transform(items[index]), at: index)
    }
    return results.values()
}

private final class LockedResults<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Value?]

    init(count: Int) {
        storage = Array(repeating: nil, count: count)
    }

    func set(_ value: Value, at index: Int) {
        lock.lock()
        storage[index] = value
        lock.unlock()
    }

    func values() -> [Value] {
        lock.lock()
        defer { lock.unlock() }
        return storage.map { $0! }
    }
}
