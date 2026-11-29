// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// Most large replies contain window rows. Decode their known fields directly while keeping
/// every JSON value available to callers, including extensions from a newer child.
struct MCPResult: Decodable {
    let value: JSONValue

    init(from decoder: any Decoder) throws {
        value = try Self.object(from: decoder) { fields, key in
            guard key.stringValue == "structuredContent" else {
                return try fields.decode(JSONValue.self, forKey: key)
            }
            return try Self.object(from: fields.superDecoder(forKey: key)) { content, column in
                switch column.stringValue {
                case "elements", "observations":
                    do {
                        return .array(try content.decode([ElementRow].self, forKey: column).map(\.value))
                    } catch {
                        return try content.decode(JSONValue.self, forKey: column)
                    }
                default:
                    return try content.decode(JSONValue.self, forKey: column)
                }
            }
        }
    }

    fileprivate static func object(
        from decoder: any Decoder,
        field: (KeyedDecodingContainer<JSONKey>, JSONKey) throws -> JSONValue
    ) throws -> JSONValue {
        let fields: KeyedDecodingContainer<JSONKey>
        do {
            fields = try decoder.container(keyedBy: JSONKey.self)
        } catch {
            return try JSONValue(from: decoder)
        }
        var object: [String: JSONValue] = [:]
        let keys = fields.allKeys
        object.reserveCapacity(keys.count)
        for key in keys { object[key.stringValue] = try field(fields, key) }
        return .object(object)
    }
}

private struct ElementRow: Decodable {
    let value: JSONValue
    init(from decoder: any Decoder) throws {
        value = try MCPResult.object(from: decoder) { fields, key in
            do {
                switch key.stringValue {
                case "depth", "tree_order", "element_index", "parent_index", "min_value", "max_value":
                    return .number(try fields.decode(Double.self, forKey: key))
                case "role", "subrole", "title", "description", "identifier", "element_key", "parent_key",
                    "element_token", "label", "role_description", "value_description", "placeholder", "help", "url":
                    return .string(try fields.decode(String.self, forKey: key))
                case "enabled", "selected", "expanded", "settable", "focused":
                    return .bool(try fields.decode(Bool.self, forKey: key))
                case "actions":
                    return .array(try fields.decode([String].self, forKey: key).map(JSONValue.string))
                case "frame":
                    return .object(try fields.decode([String: Double].self, forKey: key).mapValues(JSONValue.number))
                default:
                    return try fields.decode(JSONValue.self, forKey: key)
                }
            } catch {
                // Allow a provider to use a different type for a known attribute.
                return try fields.decode(JSONValue.self, forKey: key)
            }
        }
    }
}

private struct JSONKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(intValue: Int) { return nil }
    init(stringValue: String) { self.stringValue = stringValue }
}
