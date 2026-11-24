import Foundation

/// The six outcome-driven diagnostic pillars of `swift-doctor`.
public enum Pillar: String, CaseIterable, Hashable, Comparable, Sendable {
    case build = "Build"
    case performance = "Performance"
    case correctness = "Correctness"
    case architecture = "Architecture"
    case security = "Security"
    case accessibility = "Accessibility"

    /// Namespace prefix used in qualified rule IDs (`<prefix>/<rule>`).
    public var namespace: String {
        rawValue.lowercased()
    }

    /// Default share of the unified 0–100 headline score across all six pillars.
    public var defaultWeight: Double {
        switch self {
        case .build: return 0.20
        case .performance: return 0.20
        case .correctness: return 0.20
        case .architecture: return 0.15
        case .security: return 0.15
        case .accessibility: return 0.10
        }
    }

    /// Whether this pillar uses the Build wall-clock recovery sub-score model
    /// rather than the size-normalized code-quality penalty model.
    public var usesBuildScoreModel: Bool {
        self == .build
    }

    private var sortOrder: Int {
        switch self {
        case .build: return 0
        case .performance: return 1
        case .correctness: return 2
        case .architecture: return 3
        case .security: return 4
        case .accessibility: return 5
        }
    }

    public static func < (lhs: Pillar, rhs: Pillar) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }

    /// Case-insensitive parser accepting either display names (`Build`) or namespaces (`build`).
    public static func parse(_ value: String) -> Pillar? {
        let lower = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allCases.first { $0.namespace == lower }
    }
}
