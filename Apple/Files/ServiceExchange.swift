import Darwin
import Foundation

/// A chatbot can exchange complete service files here without choosing a location on the operator's behalf.
struct ServiceExchange {
    let directory: URL

    func checkName(_ name: String) throws {
        guard !name.hasPrefix("."), !name.contains("/"), !name.contains(":"),
              !name.contains("\\"), name.rangeOfCharacter(from: .controlCharacters) == nil,
              name.utf8.count <= Int(NAME_MAX), name.lowercased().hasSuffix(".screens") else {
            throw StudioError("Use a single filename ending in .screens in the service exchange folder.")
        }
    }

    private func openDirectory() throws -> Int32 {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return fd
    }

    private func isServiceFile(_ info: stat) -> Bool {
        info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1 && info.st_uid == geteuid()
    }

    func list() throws -> [String] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let fd = try openDirectory()
        guard let stream = fdopendir(fd) else {
            let code = errno
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        defer { closedir(stream) }
        var names: [String] = []
        while let entry = readdir(stream) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            var info = stat()
            if (try? checkName(name)) != nil, fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0, isServiceFile(info) {
                names.append(name)
            }
        }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func save(_ data: Data, as name: String, replace: Bool) throws {
        try checkName(name)
        let fd = try openDirectory()
        defer { close(fd) }
        var info = stat()
        if fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0, !replace || !isServiceFile(info) {
            throw StudioError("That filename is taken. To replace an existing service file, set replace_existing to true.")
        }
        let staging = "." + UUID().uuidString
        let out = openat(fd, staging, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
        guard out >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { unlinkat(fd, staging, 0) }
        let file = FileHandle(fileDescriptor: out, closeOnDealloc: true)
        try file.write(contentsOf: data)
        try file.close()
        // Both operations act on entries in our open directory. An interrupted save leaves the old file in place.
        let result = renameatx_np(fd, staging, fd, name, replace ? 0 : UInt32(RENAME_EXCL))
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    func read(_ name: String) throws -> ServicePlan {
        try checkName(name)
        let fd = try openDirectory()
        defer { close(fd) }
        let source = openat(fd, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard source >= 0 else { throw StudioError("Choose an existing .screens file in the service exchange folder.") }
        let file = FileHandle(fileDescriptor: source, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(source, &info) == 0, isServiceFile(info) else { throw StudioError("Choose a regular service file in the exchange folder.") }
        let plan = try JSONDecoder().decode(ServicePlan.self, from: file.readToEnd() ?? Data())
        try plan.validate()
        return plan
    }
}
