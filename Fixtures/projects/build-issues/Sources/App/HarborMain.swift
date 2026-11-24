import Foundation
import Lottie

public struct HarborMain {
    public let title: String
    public init(title: String) {
        self.title = title
    }

    public func describe() -> String {
        let model = SharedModel(id: title)
        let anim = LottieAnimation(name: model.id)
        return "\(model.id):\(anim.name)"
    }
}
