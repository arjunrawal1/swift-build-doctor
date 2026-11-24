import Foundation

public struct SharedModel: Sendable, Equatable {
    public let id: String
    public let timestamp: Int

    public init(id: String, timestamp: Int = 0) {
        self.id = id
        self.timestamp = timestamp
    }

    public func formatted() -> String {
        "\(id)-\(timestamp)"
    }
}
