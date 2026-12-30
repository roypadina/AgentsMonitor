import Darwin
import Foundation

enum CommandSocket {
    static let maxLine = 4 * 1024 * 1024

    private struct Request: Encodable {
        let call: CommandCall
        enum CodingKeys: String, CodingKey { case v, args, input, folder }

        func encode(to encoder: Encoder) throws {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try fields.encode(call.v, forKey: .v)
            try fields.encode(call.args, forKey: .args)
            try fields.encode(call.input, forKey: .input)
            try fields.encode(call.folder, forKey: .folder)
        }
    }

    private struct Version: Decodable { let v: Int }

    static func request(_ call: CommandCall) throws -> Data { try line(Request(call: call)) }

    static func line(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        var data = try encoder.encode(value)
        guard data.count < maxLine else { throw CommandIOError.tooLarge }
        data.append(10)
        return data
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        guard try decoder.decode(Version.self, from: data).v == CommandCall.version else {
            throw CommandIOError.wrongVersion
        }
        return try decoder.decode(type, from: data)
    }

    static func address(_ path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        let bytes = path.utf8CString
        let count = bytes.count
        guard count <= MemoryLayout.size(ofValue: address.sun_path),
              !path.utf8.contains(0) else { throw CommandIOError.pathTooLong }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.offset(of: \.sun_path)! + count)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { dest in
            bytes.withUnsafeBytes { dest.copyBytes(from: $0) }
        }
        return address
    }

    static func bind(_ fd: Int32, to address: sockaddr_un) throws {
        var address = address
        let length = socklen_t(address.sun_len)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, length) }
        }
        guard result == 0 else { throw CommandIOError.system(errno) }
    }

    static func connect(path: String, until deadline: ContinuousClock.Instant) throws -> Int32 {
        var address = try address(path)
        let fd = try make()
        do {
            let length = socklen_t(address.sun_len)
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, length) }
            }
            if result < 0 {
                guard errno == EINPROGRESS else { throw CommandIOError.system(errno) }
                try wait(fd, events: POLLOUT, until: deadline)
                var status: Int32 = 0
                var size = socklen_t(MemoryLayout.size(ofValue: status))
                guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &status, &size) == 0 else { throw CommandIOError.system(errno) }
                guard status == 0 else { throw CommandIOError.system(status) }
            }
            try checkPeer(fd)
            return fd
        } catch {
            close(fd)
            throw error
        }
    }

    static func make() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw CommandIOError.system(errno) }
        do { try configure(fd); return fd }
        catch { close(fd); throw error }
    }

    static func configure(_ fd: Int32) throws {
        var on: Int32 = 1
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
              fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout.size(ofValue: on))) == 0 else {
            throw CommandIOError.system(errno)
        }
    }

    static func checkPeer(_ fd: Int32) throws {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid() else { throw CommandIOError.peer }
    }

    static func read(from fd: Int32, until deadline: ContinuousClock.Instant) throws -> Data {
        var line = Data()
        var buffer = [UInt8](repeating: 0, count: 32 * 1024)
        while true {
            try wait(fd, events: POLLIN, until: deadline)
            let count = recv(fd, &buffer, buffer.count, 0)
            if count < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                throw CommandIOError.system(errno)
            }
            guard count > 0 else { throw CommandIOError.incomplete }
            let bytes = buffer.prefix(count)
            if let end = bytes.firstIndex(of: 10) {
                guard line.count + end < maxLine else { throw CommandIOError.tooLarge }
                guard end == count - 1 else { throw CommandIOError.badMessage }
                line.append(contentsOf: bytes.prefix(upTo: end))
                return line
            }
            guard line.count + count < maxLine else { throw CommandIOError.tooLarge }
            line.append(contentsOf: bytes)
        }
    }

    static func write(_ data: Data, to fd: Int32, until deadline: ContinuousClock.Instant) throws {
        try data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                try wait(fd, events: POLLOUT, until: deadline)
                let count = send(fd, bytes.baseAddress!.advanced(by: sent), bytes.count - sent, 0)
                if count < 0, errno == EINTR || errno == EAGAIN { continue }
                guard count > 0 else { throw CommandIOError.system(errno) }
                sent += count
            }
        }
    }

    static func wait(_ fd: Int32, events: Int32, until deadline: ContinuousClock.Instant) throws {
        var descriptor = pollfd(fd: fd, events: Int16(events), revents: 0)
        while true {
            let remaining = ContinuousClock.now.duration(to: deadline)
            guard remaining > .zero else { throw CommandIOError.timeout }
            let (s, attoseconds) = remaining.components
            let milliseconds = min(Int64(Int32.max), s * 1000 + attoseconds / 1_000_000_000_000_000 + 1)
            let result = poll(&descriptor, 1, Int32(milliseconds))
            if result > 0 { return }  // also let recv/send report EOF and socket errors
            if result == 0 { throw CommandIOError.timeout }
            if errno != EINTR { throw CommandIOError.system(errno) }
        }
    }
}
