import Foundation
#if os(macOS)
import AppKit
#endif

/// Readers for the file formats churches bring songs and slides in: raw protobuf (ProPresenter 7), Snappy and
/// iWork archives (Keynote and Pages), zip files and RTF. Only files the church owns are read, and only to import them.
enum FileFormats {
    // MARK: Zip

    /// Unpacks a zip file or an iWork document into a fresh temporary folder.
    static func unpack(_ url: URL) throws -> URL {
        var directory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &directory), directory.boolValue { return url }
        #if os(macOS)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("screens-import-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        task.arguments = ["-x", "-k", url.path, folder.path]
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw StudioError("\(url.lastPathComponent) could not be opened as a zip file.") }
        return folder
        #else
        throw StudioError("Zip files can be imported on a Mac.")
        #endif
    }

    // MARK: RTF

    static func plainText(fromRTF data: Data) -> String {
        guard let text = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string else {
            return ""
        }
        return text.replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\r", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Protobuf

    /// A protobuf message read without its schema: each field by number, in file order.
    struct Message {
        enum Value {
            case number(UInt64)
            case bytes(Data, Message?)
        }
        var fields: [(number: Int, value: Value)] = []

        func children(_ number: Int? = nil) -> [Message] {
            fields.compactMap { field in
                guard number == nil || field.number == number, case .bytes(_, let message?) = field.value else { return nil }
                return message
            }
        }

        var strings: [String] {
            fields.compactMap { field in
                guard case .bytes(let data, _) = field.value, let text = String(data: data, encoding: .utf8), !text.isEmpty,
                      text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) || $0 == "\n" || $0 == "\t" }) else { return nil }
                return text
            }
        }

        /// Every RTF blob in this message and the messages inside it, in file order.
        var rtf: [Data] {
            fields.flatMap { field -> [Data] in
                guard case .bytes(let data, let message) = field.value else { return [] }
                if data.starts(with: Data("{\\rtf".utf8)) { return [data] }
                return message?.rtf ?? []
            }
        }

        /// UUID strings stored the usual way, as a message holding one string, anywhere inside.
        var uuids: [String] {
            fields.flatMap { field -> [String] in
                guard case .bytes(let data, let message) = field.value else { return [] }
                if let message, message.fields.count == 1, let text = message.strings.first, FileFormats.isUUID(text) { return [text] }
                if let text = String(data: data, encoding: .utf8), FileFormats.isUUID(text) { return [text] }
                return message?.uuids ?? []
            }
        }

        /// This message's own UUID: a direct child holding one UUID string.
        var ownUUID: String? {
            for field in fields {
                guard case .bytes(_, let message?) = field.value, message.fields.count == 1, let text = message.strings.first, FileFormats.isUUID(text) else { continue }
                return text
            }
            return nil
        }

        /// Readable names in this message and below, skipping UUIDs and RTF.
        var names: [String] {
            fields.flatMap { field -> [String] in
                guard case .bytes(let data, let message) = field.value else { return [] }
                if data.starts(with: Data("{\\rtf".utf8)) { return [] }
                if let text = String(data: data, encoding: .utf8), !FileFormats.isUUID(text), (1...60).contains(text.count),
                   text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }), text.contains(where: \.isLetter),
                   !text.hasPrefix("http"), !text.contains("/") {
                    return [text]
                }
                return message?.names ?? []
            }
        }
    }

    static func isUUID(_ text: String) -> Bool { text.count == 36 && UUID(uuidString: text) != nil }

    /// Reads a message, nesting into any field that itself reads cleanly as a message.
    static func message(_ data: Data, depth: Int = 0) -> Message? {
        var message = Message()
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
            guard let key = varint(), key >> 3 > 0, key >> 3 < 100_000 else { return nil }
            let number = Int(key >> 3)
            switch key & 7 {
            case 0:
                guard let value = varint() else { return nil }
                message.fields.append((number, .number(value)))
            case 1:
                guard data.endIndex - index >= 8 else { return nil }
                index += 8
            case 5:
                guard data.endIndex - index >= 4 else { return nil }
                index += 4
            case 2:
                guard let length = varint(), length <= UInt64(data.endIndex - index) else { return nil }
                let body = data[index..<index + Int(length)]
                index += Int(length)
                let nested = depth < 40 && !body.isEmpty && !body.starts(with: Data("{\\rtf".utf8)) ? self.message(Data(body), depth: depth + 1) : nil
                message.fields.append((number, .bytes(Data(body), nested)))
            default:
                return nil
            }
        }
        return message
    }

    // MARK: Snappy and iWork archives

    /// Decompresses one raw Snappy block, as iWork stores its archives.
    static func snappy(_ input: Data) throws -> Data {
        let bytes = [UInt8](input)
        var index = 0
        var length = 0, shift = 0
        while index < bytes.count {
            let byte = bytes[index]; index += 1
            length |= Int(byte & 0x7F) << shift
            if byte & 0x80 == 0 { break }
            shift += 7
        }
        var output = [UInt8]()
        output.reserveCapacity(length)
        while index < bytes.count {
            let tag = bytes[index]; index += 1
            switch tag & 3 {
            case 0:
                var count = Int(tag >> 2)
                if count >= 60 {
                    let extra = count - 59
                    guard index + extra <= bytes.count else { throw StudioError("Damaged archive.") }
                    count = 0
                    for offset in 0..<extra { count |= Int(bytes[index + offset]) << (8 * offset) }
                    index += extra
                }
                count += 1
                guard index + count <= bytes.count else { throw StudioError("Damaged archive.") }
                output.append(contentsOf: bytes[index..<index + count])
                index += count
            default:
                var count: Int, offset: Int
                switch tag & 3 {
                case 1:
                    guard index < bytes.count else { throw StudioError("Damaged archive.") }
                    count = Int((tag >> 2) & 7) + 4
                    offset = (Int(tag >> 5) << 8) | Int(bytes[index]); index += 1
                case 2:
                    guard index + 2 <= bytes.count else { throw StudioError("Damaged archive.") }
                    count = Int(tag >> 2) + 1
                    offset = Int(bytes[index]) | Int(bytes[index + 1]) << 8; index += 2
                default:
                    guard index + 4 <= bytes.count else { throw StudioError("Damaged archive.") }
                    count = Int(tag >> 2) + 1
                    offset = Int(bytes[index]) | Int(bytes[index + 1]) << 8 | Int(bytes[index + 2]) << 16 | Int(bytes[index + 3]) << 24; index += 4
                }
                guard offset > 0, offset <= output.count else { throw StudioError("Damaged archive.") }
                let start = output.count - offset
                for step in 0..<count { output.append(output[start + step]) }
            }
        }
        return Data(output)
    }

    /// An iWork .iwa file: chunks of Snappy-compressed archives, each a header (ArchiveInfo) and its messages.
    static func iwa(_ url: URL) throws -> Data {
        let data = try Data(contentsOf: url)
        var result = Data()
        var index = data.startIndex
        while index + 4 <= data.endIndex {
            let length = Int(data[index + 1]) | Int(data[index + 2]) << 8 | Int(data[index + 3]) << 16
            index += 4
            guard index + length <= data.endIndex else { break }
            result.append(try snappy(Data(data[index..<index + length])))
            index += length
        }
        return result
    }

    /// The archives in a decompressed iWork file, each with its message types and their bodies.
    static func archives(_ data: Data) -> [(identifier: UInt64, messages: [(type: Int, body: Data)])] {
        var result: [(UInt64, [(Int, Data)])] = []
        var index = data.startIndex
        func varint() -> UInt64? {
            var value: UInt64 = 0, shift: UInt64 = 0
            while index < data.endIndex, shift < 64 {
                let byte = data[index]; index += 1
                value |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return value }
                shift += 7
            }
            return nil
        }
        while index < data.endIndex {
            guard let headerLength = varint(), index + Int(headerLength) <= data.endIndex,
                  let header = message(Data(data[index..<index + Int(headerLength)])) else { break }
            index += Int(headerLength)
            var identifier: UInt64 = 0
            var messages: [(Int, Data)] = []
            for field in header.fields {
                if field.number == 1, case .number(let id) = field.value { identifier = id }
                if field.number == 2, case .bytes(_, let info?) = field.value {
                    var type = 0, length = 0
                    for part in info.fields {
                        if part.number == 1, case .number(let value) = part.value { type = Int(value) }
                        if part.number == 3, case .number(let value) = part.value { length = Int(value) }
                    }
                    guard index + length <= data.endIndex else { return result }
                    messages.append((type, Data(data[index..<index + length])))
                    index += length
                }
            }
            result.append((identifier, messages))
        }
        return result
    }

    /// Text stored in an iWork file's text storages (type 2001), with each storage's kind: 0 body, 3 text box, 4 notes.
    static func iworkText(_ data: Data) -> [(kind: Int, text: String)] {
        archives(data).flatMap { archive in
            archive.messages.compactMap { entry -> (Int, String)? in
                guard entry.type == 2001, let storage = message(entry.body) else { return nil }
                var kind = 0
                for field in storage.fields where field.number == 1 { if case .number(let value) = field.value { kind = Int(value) } }
                let text = storage.fields.compactMap { field -> String? in
                    guard field.number == 3, case .bytes(let bytes, _) = field.value else { return nil }
                    return String(data: bytes, encoding: .utf8)
                }.joined()
                let clean = text.replacingOccurrences(of: "\u{2029}", with: "\n").replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                return clean.isEmpty ? nil : (kind, clean)
            }
        }
    }
}
