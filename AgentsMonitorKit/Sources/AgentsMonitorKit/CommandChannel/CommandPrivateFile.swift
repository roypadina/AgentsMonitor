import Darwin
import Foundation
import os

/// A private file replaced in its own directory, with no interval when a reader can see partial data.
enum CommandPrivateFile {
    static func write(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let dir = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dir >= 0 else { throw CommandIOError.system(errno) }
        defer { close(dir) }
        var info = stat()
        guard fstat(dir, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else {
            throw CommandIOError.unsafeFile
        }
        let temp = UUID().uuidString
        let fd = openat(dir, temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CommandIOError.system(errno) }
        defer { unlinkat(dir, temp, 0) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard fchmod(fd, 0o600) == 0 else { throw CommandIOError.system(errno) }
        try file.write(contentsOf: data)
        try file.synchronize()
        try file.close()
        guard renameat(dir, temp, dir, url.lastPathComponent) == 0 else { throw CommandIOError.system(errno) }
    }

    static func read(_ url: URL) throws -> Data {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw CommandIOError.system(errno) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw CommandIOError.unsafeFile }
        return try file.readToEnd() ?? Data()
    }
}

@MainActor
final class CommandStateWriter {
    private let lock: CommandLock
    private let synchronize: () -> Bool
    private let content: () -> Data?
    private var pending: Task<Void, Never>?
    private var dirty = false
    private static let log = Logger(subsystem: "com.roy.agentsmonitor", category: "command")

    init(lock: CommandLock, synchronize: @escaping () -> Bool, content: @escaping () -> Data?) {
        self.lock = lock
        self.synchronize = synchronize
        self.content = content
    }

    func schedule() {
        dirty = true
        guard pending == nil else { return }
        pending = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            do { try self?.flush() }
            catch { Self.log.error("Couldn't save command state") }
        }
    }

    func flush(force: Bool = false) throws {
        guard dirty || force else { return }
        pending?.cancel()
        pending = nil
        guard let data = content(), synchronize() else { throw CocoaError(.fileWriteUnknown) }
        try CommandPrivateFile.write(data, to: lock.place.state)
        dirty = false
    }
}
