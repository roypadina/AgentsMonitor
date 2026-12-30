import Darwin

/// Keep this object alive as long as the app owns the channel. The lock file is never unlinked.
public final class CommandLock: Sendable {
    public enum Presence: Equatable { case free, held, unknown }

    public let place: CommandPlace
    private let fd: Int32

    public init(place: CommandPlace) throws {
        try place.prepareSupportFolder()
        let fd = open(place.lock.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw CommandIOError.system(errno) }
        do {
            try Self.check(fd)
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw CommandIOError.system(errno) }
        } catch {
            close(fd)
            throw error
        }
        self.place = place
        self.fd = fd
    }

    deinit { close(fd) }

    /// A read-only open and a shared, non-blocking probe on its own descriptor. No lock file
    /// is created, and closing this descriptor cannot release another descriptor's lock.
    public static func probe(_ place: CommandPlace) -> Presence {
        let fd = open(place.lock.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return errno == ENOENT ? .free : .unknown }
        defer { close(fd) }
        guard (try? check(fd)) != nil else { return .unknown }
        if flock(fd, LOCK_SH | LOCK_NB) == 0 { return .free }
        return errno == EWOULDBLOCK ? .held : .unknown
    }

    private static func check(_ fd: Int32) throws {
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(), info.st_nlink == 1 else { throw CommandIOError.unsafeFile }
    }
}
