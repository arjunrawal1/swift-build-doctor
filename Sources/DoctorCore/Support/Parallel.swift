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
    let state = WorkState<Output>(count: items.count)
    let workers = min(items.count, maxConcurrency)
    DispatchQueue.concurrentPerform(iterations: workers) { _ in
        while let index = state.nextIndex() {
            state.set(transform(items[index]), at: index)
        }
    }
    return state.values()
}

private final class WorkState<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var next = 0
    private var storage: [Value?]

    init(count: Int) {
        storage = Array(repeating: nil, count: count)
    }

    func nextIndex() -> Int? {
        lock.lock()
        defer { lock.unlock() }
        guard next < storage.count else { return nil }
        let index = next
        next += 1
        return index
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
