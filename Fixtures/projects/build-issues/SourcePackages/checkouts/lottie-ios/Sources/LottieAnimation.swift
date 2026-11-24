import Foundation

public struct LottieAnimation: Sendable {
    public let name: String
    public let frames: [Double]

    public init(name: String, frames: [Double] = []) {
        self.name = name
        self.frames = frames
    }

    public func frameCount() -> Int {
        frames.count
    }

    public func duration(fps: Double) -> Double {
        guard fps > 0 else { return 0 }
        return Double(frames.count) / fps
    }
}
