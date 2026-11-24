import Foundation

/// A JSON document whose serialisation is the same on every platform: object keys keep their
/// order, and numbers have one spelling.
public indirect enum JSONValue: Sendable, Equatable {
    case object([(key: String, value: JSONValue)])
    case array([JSONValue])
    case string(String)
    case integer(Int)
    /// Written with four decimal places.
    case fraction(Double)
    /// Written with a specific number of decimal places.
    case decimal(Double, places: Int)
    case bool(Bool)
    case null

    public static func == (lhs: JSONValue, rhs: JSONValue) -> Bool {
        lhs.serialized() == rhs.serialized()
    }

    /// Pretty-printed with two-space indentation (or single-line when `compact` is true), with a trailing line feed.
    public func serialized(compact: Bool = false) -> String {
        var output = ""
        write(to: &output, indent: 0, compact: compact)
        output.append("\n")
        return output
    }

    private func write(to output: inout String, indent: Int, compact: Bool) {
        let padding = compact ? "" : String(repeating: "  ", count: indent + 1)
        let closing = compact ? "" : String(repeating: "  ", count: indent)
        switch self {
        case let .object(members):
            if members.isEmpty {
                output.append("{}")
                return
            }
            output.append(compact ? "{" : "{\n")
            for (index, member) in members.enumerated() {
                output.append(padding)
                output.append(Self.quote(member.key))
                output.append(compact ? ":" : ": ")
                member.value.write(to: &output, indent: indent + 1, compact: compact)
                if compact {
                    if index < members.count - 1 { output.append(",") }
                } else {
                    output.append(index == members.count - 1 ? "\n" : ",\n")
                }
            }
            output.append(closing + "}")
        case let .array(elements):
            if elements.isEmpty {
                output.append("[]")
                return
            }
            output.append(compact ? "[" : "[\n")
            for (index, element) in elements.enumerated() {
                output.append(padding)
                element.write(to: &output, indent: indent + 1, compact: compact)
                if compact {
                    if index < elements.count - 1 { output.append(",") }
                } else {
                    output.append(index == elements.count - 1 ? "\n" : ",\n")
                }
            }
            output.append(closing + "]")
        case let .string(value):
            output.append(Self.quote(value))
        case let .integer(value):
            output.append(String(value))
        case let .fraction(value):
            output.append(Self.fixed(value, places: 4))
        case let .decimal(value, places):
            output.append(Self.fixed(value, places: places))
        case let .bool(value):
            output.append(value ? "true" : "false")
        case .null:
            output.append("null")
        }
    }

    private static func quote(_ string: String) -> String {
        var result = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": result.append("\\\"")
            case "\\": result.append("\\\\")
            case "\n": result.append("\\n")
            case "\r": result.append("\\r")
            case "\t": result.append("\\t")
            case _ where scalar.value < 0x20:
                let hex = String(scalar.value, radix: 16)
                result.append("\\u" + String(repeating: "0", count: 4 - hex.count) + hex)
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        result.append("\"")
        return result
    }

    /// Decimal notation with a fixed number of places, computed with integers so that every
    /// platform prints the same digits.
    static func fixed(_ value: Double, places: Int) -> String {
        guard value.isFinite else { return "null" }
        var scale = 1.0
        for _ in 0..<places { scale *= 10 }
        let scaled = Int((abs(value) * scale).rounded())
        let whole = scaled / Int(scale)
        let digits = String(scaled % Int(scale))
        let sign = value < 0 && scaled != 0 ? "-" : ""
        return "\(sign)\(whole)." + String(repeating: "0", count: places - digits.count) + digits
    }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .integer(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
}

extension JSONValue {
    public static func strings(_ values: [String]) -> JSONValue {
        .array(values.map(JSONValue.string))
    }

    public static func optional(_ value: String?) -> JSONValue {
        value.map(JSONValue.string) ?? .null
    }
}
