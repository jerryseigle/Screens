import Foundation

/// Runs a block once, from whichever callback gets there first.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ body: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return }
        done = true
        body()
    }
}

/// OSC 1.0 messages: the address, a type tag string and big-endian arguments, each padded to four bytes.
enum OSC {
    static func padded(_ text: String) -> Data {
        var data = Data(text.utf8)
        data.append(0)
        while data.count % 4 != 0 { data.append(0) }
        return data
    }

    static func message(_ address: String, arguments: [Any]) -> Data {
        var tags = ","
        var body = Data()
        for argument in arguments {
            if let number = argument as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                if number.doubleValue.rounded() == number.doubleValue, abs(number.doubleValue) < 2_147_483_647 {
                    tags += "i"; withUnsafeBytes(of: Int32(number.intValue).bigEndian) { body.append(contentsOf: $0) }
                } else {
                    tags += "f"; withUnsafeBytes(of: Float(number.doubleValue).bitPattern.bigEndian) { body.append(contentsOf: $0) }
                }
            } else if let flag = argument as? Bool {
                tags += flag ? "T" : "F"
            } else if let text = argument as? String {
                if let integer = Int32(text) { tags += "i"; withUnsafeBytes(of: integer.bigEndian) { body.append(contentsOf: $0) } }
                else if let number = Float(text), text.contains(".") { tags += "f"; withUnsafeBytes(of: number.bitPattern.bigEndian) { body.append(contentsOf: $0) } }
                else { tags += "s"; body.append(padded(text)) }
            }
        }
        return padded(address) + padded(tags) + body
    }

    /// Reads one OSC message, or the messages of a bundle.
    static func parse(_ data: Data) -> [(address: String, arguments: [Any])] {
        var index = 0
        func string() -> String? {
            guard let end = data[index...].firstIndex(of: 0) else { return nil }
            let text = String(decoding: data[index..<end], as: UTF8.self)
            index = end + 1
            while index % 4 != 0 { index += 1 }
            return text
        }
        func int32() -> Int32? {
            guard index + 4 <= data.count else { return nil }
            let value = data[index..<index + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            index += 4
            return Int32(bitPattern: value)
        }
        let base = data.startIndex
        index = base
        guard let first = string() else { return [] }
        if first == "#bundle" {
            index += 8
            var messages: [(String, [Any])] = []
            while index + 4 <= data.count, let size = int32(), size > 0, index + Int(size) <= data.count {
                messages += parse(Data(data[index..<index + Int(size)]))
                index += Int(size)
            }
            return messages
        }
        var arguments: [Any] = []
        if index < data.count, let tags = string(), tags.hasPrefix(",") {
            for tag in tags.dropFirst() {
                switch tag {
                case "i": if let value = int32() { arguments.append(Int(value)) }
                case "f": if let value = int32() { arguments.append(Double(Float(bitPattern: UInt32(bitPattern: value)))) }
                case "s": if let value = string() { arguments.append(value) }
                case "T": arguments.append(true)
                case "F": arguments.append(false)
                default: break
                }
            }
        }
        return [(first, arguments)]
    }
}
