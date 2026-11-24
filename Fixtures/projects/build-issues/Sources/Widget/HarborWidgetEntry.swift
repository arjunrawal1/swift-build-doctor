import Foundation

public struct HarborWidgetEntry {
    public let model: SharedModel
    public init(id: String) {
        self.model = SharedModel(id: id)
    }
}
