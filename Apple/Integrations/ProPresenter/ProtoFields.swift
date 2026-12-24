import Foundation

/// A protobuf message read by field number, one level at a time, so a large file is only taken apart where it is needed.
/// The field numbers ProPresenter uses are written where they are read, in ProPresenterFiles.swift.
struct ProtoFields {
    private enum Value { case number(UInt64), bits64(UInt64), bits32(UInt32), bytes(Data) }
    private var fields: [Int: [Value]] = [:]

    /// Nil when the bytes are not a whole message.
    init?(_ data: Data) {
        var index = data.startIndex
        func varint() -> UInt64? {
            var result: UInt64 = 0, shift: UInt64 = 0
            while index < data.endIndex, shift < 64 {
                let byte = data[index]
                index += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return result }
                shift += 7
            }
            return nil
        }
        while index < data.endIndex {
            guard let key = varint(), (1..<536_870_912).contains(key >> 3) else { return nil }
            let value: Value
            switch key & 7 {
            case 0:
                guard let number = varint() else { return nil }
                value = .number(number)
            case 1:
                guard data.endIndex - index >= 8 else { return nil }
                value = .bits64((0..<8).reduce(0) { $0 | UInt64(data[index + $1]) << (8 * UInt64($1)) })
                index += 8
            case 2:
                guard let length = varint(), length <= UInt64(data.endIndex - index) else { return nil }
                value = .bytes(data[index..<index + Int(length)])
                index += Int(length)
            case 5:
                guard data.endIndex - index >= 4 else { return nil }
                value = .bits32((0..<4).reduce(0) { $0 | UInt32(data[index + $1]) << (8 * UInt32($1)) })
                index += 4
            default: return nil
            }
            fields[Int(key >> 3), default: []].append(value)
        }
    }

    func has(_ field: Int) -> Bool { fields[field] != nil }

    func datas(_ field: Int) -> [Data] {
        (fields[field] ?? []).compactMap { if case .bytes(let data) = $0 { return data }; return nil }
    }
    func data(_ field: Int) -> Data? { datas(field).last }
    func messages(_ field: Int) -> [ProtoFields] { datas(field).compactMap(ProtoFields.init) }

    /// The message at the end of a path of field numbers.
    func message(_ path: Int...) -> ProtoFields? {
        path.reduce(Optional(self)) { message, field in message?.data(field).flatMap(ProtoFields.init) }
    }

    func text(_ field: Int) -> String? {
        data(field).flatMap { String(data: $0, encoding: .utf8) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// A whole number. Protobuf leaves out zeros, so a missing field reads as 0.
    func int(_ field: Int) -> Int {
        if case .number(let number)? = fields[field]?.last { return Int(truncatingIfNeeded: number) }
        return 0
    }
    func flag(_ field: Int) -> Bool { int(field) != 0 }

    /// A decimal number, kept as a float or a double.
    func number(_ field: Int) -> Double {
        let value: Double = switch fields[field]?.last {
        case .bits64(let bits)?: Double(bitPattern: bits)
        case .bits32(let bits)?: Double(Float(bitPattern: bits))
        case .number(let number)?: Double(number)
        default: 0
        }
        return value.isFinite ? value : 0
    }

    /// ProPresenter's IDs are a message holding the ID as text.
    func uuid(_ field: Int) -> String? { message(field)?.text(1) }
    func uuids(_ field: Int) -> [String] { messages(field).compactMap { $0.text(1) } }
}
