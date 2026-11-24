import Foundation

/// Minimal, strict JSON-with-Comments (JSONC) sanitizer and portable JSON value decoder.
/// Strips `//` line comments, `/* ... */` block comments, and trailing commas
/// outside of double-quoted strings, while preserving string contents and line numbers.
public enum JSONC {
    /// Platform-independent decoded JSON node that preserves exact Bool vs Int vs Double types.
    public enum Node: Sendable, Equatable, Decodable {
        case object([String: Node])
        case array([Node])
        case string(String)
        case integer(Int)
        case number(Double)
        case bool(Bool)
        case null

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self = .null
            } else if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Int.self) {
                self = .integer(value)
            } else if let value = try? container.decode(Double.self) {
                self = .number(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else if let value = try? container.decode([Node].self) {
                self = .array(value)
            } else if let value = try? container.decode([String: Node].self) {
                self = .object(value)
            } else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
            }
        }
    }

    public static func stripCommentsAndTrailingCommas(_ input: String) -> String {
        let chars = Array(input)
        var withoutComments = [Character]()
        withoutComments.reserveCapacity(chars.count)

        var i = 0
        var inString = false
        var escaped = false

        while i < chars.count {
            let c = chars[i]
            if inString {
                withoutComments.append(c)
                if escaped {
                    escaped = false
                } else if c == "\\" {
                    escaped = true
                } else if c == "\"" {
                    inString = false
                }
                i += 1
                continue
            }

            if c == "\"" {
                inString = true
                withoutComments.append(c)
                i += 1
                continue
            }

            if c == "/", i + 1 < chars.count {
                let next = chars[i + 1]
                if next == "/" {
                    i += 2
                    while i < chars.count && chars[i] != "\n" && chars[i] != "\r" {
                        i += 1
                    }
                    continue
                }
                if next == "*" {
                    i += 2
                    while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") {
                        if chars[i] == "\n" {
                            withoutComments.append("\n")
                        }
                        i += 1
                    }
                    i = min(i + 2, chars.count)
                    continue
                }
            }

            withoutComments.append(c)
            i += 1
        }

        // Second pass: drop trailing commas before `}` or `]` outside strings.
        var output = [Character]()
        output.reserveCapacity(withoutComments.count)
        inString = false
        escaped = false
        i = 0

        while i < withoutComments.count {
            let c = withoutComments[i]
            if inString {
                output.append(c)
                if escaped {
                    escaped = false
                } else if c == "\\" {
                    escaped = true
                } else if c == "\"" {
                    inString = false
                }
                i += 1
                continue
            }

            if c == "\"" {
                inString = true
                output.append(c)
                i += 1
                continue
            }

            if c == "," {
                var lookahead = i + 1
                while lookahead < withoutComments.count && withoutComments[lookahead].isWhitespace {
                    lookahead += 1
                }
                if lookahead < withoutComments.count,
                   withoutComments[lookahead] == "}" || withoutComments[lookahead] == "]"
                {
                    i += 1
                    continue
                }
            }

            output.append(c)
            i += 1
        }

        return String(output)
    }

    public static func parseNodeObject(_ text: String, sourcePath: String? = nil) throws -> [String: Node] {
        let cleaned = stripCommentsAndTrailingCommas(text)
        guard let data = cleaned.data(using: .utf8) else {
            throw ConfigError.invalidSyntax(path: sourcePath, detail: "file is not valid UTF-8")
        }
        let parsed: Node
        do {
            parsed = try JSONDecoder().decode(Node.self, from: data)
        } catch {
            throw ConfigError.invalidSyntax(path: sourcePath, detail: error.localizedDescription)
        }
        guard case let .object(dictionary) = parsed else {
            throw ConfigError.invalidSyntax(path: sourcePath, detail: "top-level value must be a JSON object")
        }
        return dictionary
    }

    public static func parseObject(_ text: String, sourcePath: String? = nil) throws -> [String: Any] {
        let cleaned = stripCommentsAndTrailingCommas(text)
        guard let data = cleaned.data(using: .utf8) else {
            throw ConfigError.invalidSyntax(path: sourcePath, detail: "file is not valid UTF-8")
        }
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw ConfigError.invalidSyntax(path: sourcePath, detail: error.localizedDescription)
        }
        guard let dictionary = parsed as? [String: Any] else {
            throw ConfigError.invalidSyntax(path: sourcePath, detail: "top-level value must be a JSON object")
        }
        return dictionary
    }
}
