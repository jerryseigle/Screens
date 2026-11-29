import CoreFoundation
import Foundation

typealias JSONRecord = [String: Any]

struct CommandField {
    let name: String
    let schema: JSONRecord
    let required: Bool

    init(_ name: String, schema: JSONRecord, required: Bool = true) {
        self.name = name
        self.schema = schema
        self.required = required
    }

    init(_ name: String, _ type: String, _ description: String, required: Bool = true,
         choices: [String]? = nil, min: Double? = nil, max: Double? = nil, items: JSONRecord? = nil) {
        self.name = name
        self.required = required
        var schema: JSONRecord = ["type": type, "description": description]
        if let choices { schema["enum"] = choices }
        if let min { schema["minimum"] = min }
        if let max { schema["maximum"] = max }
        if let items { schema["items"] = items }
        self.schema = schema
    }

    static func structure(_ fields: [CommandField]) -> JSONRecord {
        ["type": "object", "properties": Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.schema) }),
         "required": fields.filter(\.required).map(\.name), "additionalProperties": false]
    }
}

struct CommandValues {
    let raw: JSONRecord
    // The command schema validates type and required inputs before running its registered handler.
    func string(_ key: String) -> String { raw[key] as? String ?? "" }
    func string(_ key: String, default value: String) -> String { raw[key] as? String ?? value }
    func number(_ key: String, default value: Double) -> Double { (raw[key] as? NSNumber)?.doubleValue ?? value }
    func integer(_ key: String, default value: Int) -> Int { (raw[key] as? NSNumber)?.intValue ?? value }
    func flag(_ key: String) -> Bool { raw[key] as? Bool ?? false }
}

struct CommandDefinition {
    let name: String
    let description: String
    let inputs: [CommandField]
    let result: JSONRecord
    let draftEdit: Bool
    let readOnly: Bool
    let handle: (inout CommandState, CommandValues) throws -> JSONRecord

    init(_ name: String, _ description: String, _ inputs: [CommandField], result: JSONRecord,
         draftEdit: Bool = false, readOnly: Bool = false,
         _ handle: @escaping (inout CommandState, CommandValues) throws -> JSONRecord) {
        self.name = name
        self.description = description
        self.inputs = inputs
        self.result = result
        self.draftEdit = draftEdit
        self.readOnly = readOnly
        self.handle = handle
    }

    var tool: JSONRecord {
        ["name": name, "description": description, "inputSchema": CommandField.structure(inputs),
         "outputSchema": result, "annotations": ["readOnlyHint": readOnly]]
    }

    func validate(_ args: JSONRecord) throws -> CommandValues {
        try CommandValidation.validate(args, schema: CommandField.structure(inputs), key: name)
        return CommandValues(raw: args)
    }
}

enum CommandValidation {
    static func validate(_ value: Any, schema: JSONRecord, key: String) throws {
        let problem = StudioError("Invalid value for \(key).")
        switch schema["type"] as? String {
        case "object":
            guard let object = value as? JSONRecord else { throw problem }
            let properties = schema["properties"] as? [String: JSONRecord] ?? [:]
            for field in schema["required"] as? [String] ?? [] where object[field] == nil {
                throw StudioError("Missing required input \(key).\(field).")
            }
            for (field, entry) in object {
                if let child = properties[field] { try validate(entry, schema: child, key: "\(key).\(field)") }
                else if let allowed = schema["additionalProperties"] as? Bool, !allowed {
                    throw StudioError("Unknown input \(key).\(field).")
                }
            }
        case "array":
            guard let array = value as? [Any] else { throw problem }
            if let itemSchema = schema["items"] as? JSONRecord {
                for (index, item) in array.enumerated() { try validate(item, schema: itemSchema, key: "\(key)[\(index)]") }
            }
        case "boolean":
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { throw problem }
        case "number", "integer":
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { throw problem }
            let result = number.doubleValue
            guard result.isFinite,
                  !(schema["type"] as? String == "integer" && result != result.rounded()),
                  result >= (schema["minimum"] as? Double ?? -.infinity),
                  result <= (schema["maximum"] as? Double ?? .infinity) else { throw problem }
            if let choices = schema["enum"] as? [NSNumber], !choices.contains(number) {
                throw StudioError("\(key) must be one of: \(choices.map(\.stringValue).joined(separator: ", ")).")
            }
        case "string":
            guard let string = value as? String else { throw problem }
            if let choices = schema["enum"] as? [String], !choices.contains(string) {
                throw StudioError("\(key) must be one of: \(choices.joined(separator: ", ")).")
            }
        default: break
        }
    }
}
