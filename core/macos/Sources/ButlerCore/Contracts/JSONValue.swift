import Foundation

/// Recursive, Sendable, Codable JSON representation for typed tool arguments,
/// schemas, and LLM structured proposals inside pure Swift `ButlerCore`.
public enum JSONValue: Sendable, Equatable, Hashable, Codable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([JSONValue].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: JSONValue].self) {
            self = .object(obj)
        } else {
            throw DecodingError.typeMismatch(
                JSONValue.self,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Unsupported JSON value")
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let b): try container.encode(b)
        case .int(let i): try container.encode(i)
        case .double(let d): try container.encode(d)
        case .string(let s): try container.encode(s)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        }
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var intValue: Int? {
        if case .int(let i) = self { return i }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }
}

/// Validates a `[String: JSONValue]` payload against a subset of JSON Schema
/// (`type`, `required`, `properties`, `enum`, `minLength`, `additionalProperties`).
public enum JSONSchemaValidator {
    public struct ValidationError: Error, Sendable, Equatable {
        public let message: String
        public init(_ message: String) { self.message = message }
    }

    public static func validate(payload: JSONValue, against schema: [String: JSONValue]) throws {
        if let expectedType = schema["type"]?.stringValue {
            try validateType(payload, expected: expectedType, path: "$")
        }

        guard case .object(let dict) = payload else {
            return
        }

        if let required = schema["required"]?.arrayValue {
            for item in required {
                if let key = item.stringValue, dict[key] == nil || dict[key] == .null {
                    throw ValidationError("Missing required field '\(key)'")
                }
            }
        }

        let props = schema["properties"]?.objectValue ?? [:]
        if schema["additionalProperties"]?.boolValue == false {
            for key in dict.keys where props[key] == nil {
                throw ValidationError("Unexpected field '\(key)' when additionalProperties is false")
            }
        }

        for (key, value) in dict {
            guard let propSchema = props[key]?.objectValue else { continue }
            if let propType = propSchema["type"]?.stringValue {
                try validateType(value, expected: propType, path: "$.\(key)")
            } else if let unionTypes = propSchema["type"]?.arrayValue {
                let allowed = unionTypes.compactMap(\.stringValue)
                let matched = allowed.contains { typeName in
                    (try? validateType(value, expected: typeName, path: "$.\(key)")) != nil
                }
                if !matched {
                    throw ValidationError("Field '$.\(key)' did not match allowed types \(allowed)")
                }
            }

            if let allowedEnums = propSchema["enum"]?.arrayValue, !allowedEnums.contains(value) {
                throw ValidationError("Field '$.\(key)' value not in allowed enum")
            }

            if let minLength = propSchema["minLength"]?.intValue,
               case .string(let str) = value,
               str.count < minLength {
                throw ValidationError("Field '$.\(key)' length < \(minLength)")
            }
        }
    }

    private static func validateType(_ value: JSONValue, expected: String, path: String) throws {
        switch (expected, value) {
        case ("object", .object),
             ("array", .array),
             ("string", .string),
             ("boolean", .bool),
             ("integer", .int),
             ("null", .null):
            return
        case ("number", .int), ("number", .double):
            return
        default:
            throw ValidationError("Type mismatch at \(path): expected \(expected)")
        }
    }
}
