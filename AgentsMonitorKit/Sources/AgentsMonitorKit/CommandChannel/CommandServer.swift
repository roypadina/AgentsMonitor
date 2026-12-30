import Darwin
import Dispatch
import Foundation
import os

/// Runs socket I/O away from the executor that applies commands. Once an engine call
/// starts, its lifetime is independent of the peer and of the listening socket.
public final class CommandServer: @unchecked Sendable {
    private static let log = Logger(subsystem: "com.roy.agentsmonitor", category: "command")
    private static let verbs: Set<String> = ["status", "room", "accounts", "history", "alerts", "keys",
                                             "totals", "rules", "settings", "refresh"]
    private let lock: CommandLock
    private let listener: DispatchSourceRead
    private let queue = DispatchQueue(label: "agents-monitor.command.accept")
    private let work = DispatchGroup()
    private let mutex = NSLock()
    private var stopping = false
    private var receiving: Set<Int32> = []
    private var active = 0
    private let requestTimeout: TimeInterval
    private let run: @Sendable (CommandCall) async -> CommandAnswer

    public convenience init(lock: CommandLock, run: @escaping @Sendable (CommandCall) async -> CommandAnswer) throws {
        try self.init(lock: lock, path: lock.place.socket.path, run: run)
    }

    init(lock: CommandLock, path: String, requestTimeout: TimeInterval = 5,
         run: @escaping @Sendable (CommandCall) async -> CommandAnswer) throws {
        let address: sockaddr_un
        do { address = try CommandSocket.address(path) }
        catch {
            Self.log.error("Command socket path exceeds the system limit")
            throw error
        }
        let fd = try CommandSocket.make()
        let socket = lock.place.socket.path
        var bound = false
        do {
            var previous = stat()
            if lstat(socket, &previous) == 0 {
                guard previous.st_mode & S_IFMT == S_IFSOCK, previous.st_uid == geteuid() else {
                    throw CommandIOError.unsafeFile
                }
                guard unlink(socket) == 0 else { throw CommandIOError.system(errno) }
            } else if errno != ENOENT { throw CommandIOError.system(errno) }
            try CommandSocket.bind(fd, to: address)
            bound = true
            guard chmod(socket, 0o600) == 0, listen(fd, 16) == 0 else { throw CommandIOError.system(errno) }
        } catch {
            close(fd)
            if bound { unlink(socket) }
            throw error
        }
        self.lock = lock
        self.run = run
        self.requestTimeout = requestTimeout
        listener = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        work.enter()
        listener.setCancelHandler { [work, lock] in
            close(fd)
            withExtendedLifetime(lock) { work.leave() }
        }
        listener.setEventHandler { [weak self] in self?.receiveConnections(fd) }
        listener.activate()
    }

    deinit { stopAccepting() }

    @discardableResult
    public func stopAccepting() -> Bool {
        mutex.withLock {
            let executing = active > receiving.count
            guard !stopping else { return executing }
            stopping = true
            unlink(lock.place.socket.path)
            listener.cancel()
            for fd in receiving { shutdown(fd, SHUT_RD) }
            return executing
        }
    }

    public func drain() async {
        stopAccepting()
        await withCheckedContinuation { continuation in
            work.notify(queue: queue) { continuation.resume() }
        }
    }

    private func receiveConnections(_ listenerFD: Int32) {
        // Bound the accept loop so sustained overload cannot hold off quit.
        for _ in 0..<16 {
            let received: (Int32, ContinuousClock.Instant, Bool)? = mutex.withLock {
                guard !stopping else { return nil }
                let fd = accept(listenerFD, nil, nil)
                guard fd >= 0 else { return nil }
                let available = active < 8
                if available {
                    active += 1
                    receiving.insert(fd)
                    work.enter()
                }
                return (fd, .now + .seconds(requestTimeout), available)
            }
            guard let (fd, deadline, available) = received else { return }
            if available {
                DispatchQueue.global().async { self.receive(fd, until: deadline) }
            } else {
                defer { close(fd) }
                guard (try? CommandSocket.configure(fd)) != nil, (try? CommandSocket.checkPeer(fd)) != nil,
                      let response = try? CommandSocket.line(CommandChannelAnswer.busy()) else { continue }
                // The overflow client gets one non-blocking reply while all slots are in use.
                _ = response.withUnsafeBytes { send(fd, $0.baseAddress, $0.count, 0) }
            }
        }
    }

    private func receive(_ fd: Int32, until deadline: ContinuousClock.Instant) {
        do {
            try CommandSocket.configure(fd)
            try CommandSocket.checkPeer(fd)
        } catch {
            finish(fd)
            return
        }
        let call: CommandCall
        do {
            call = try CommandSocket.decode(CommandCall.self, from: CommandSocket.read(from: fd, until: deadline))
        } catch {
            let message: String
            switch error {
            case CommandIOError.wrongVersion: message = CommandChannelAnswer.restart
            case CommandIOError.tooLarge: message = "The command request is too large."
            default: message = "The command request is incomplete or invalid."
            }
            reply(CommandChannelAnswer.failure(message, code: "failed"), to: fd)
            return
        }

        let accepted = mutex.withLock {
            receiving.remove(fd)
            return !stopping
        }
        guard accepted else { reply(CommandChannelAnswer.busy(args: call.args), to: fd); return }

        Task.detached {
            let answer = await self.run(call)
            DispatchQueue.global().async { self.reply(answer, to: fd, args: call.args) }
        }
    }

    private func reply(_ answer: CommandAnswer, to fd: Int32, args: [String] = []) {
        defer { finish(fd) }
        let encoded = try? CommandSocket.line(answer)
        let fallback = CommandChannelAnswer.failure("The command answer is too large.", code: "failed", args: args)
        let requestedVerb = args.first ?? ""
        let verb = Self.verbs.contains(requestedVerb) ? requestedVerb : "other"
        Self.log.info("\(verb, privacy: .public) exit \(encoded == nil ? fallback.exit : answer.exit)")
        if let data = encoded ?? (try? CommandSocket.line(fallback)) {
            try? CommandSocket.write(data, to: fd, until: .now + .seconds(1))
        }
    }

    private func finish(_ fd: Int32) {
        mutex.withLock {
            receiving.remove(fd)
            close(fd)
            active -= 1
        }
        work.leave()
    }
}
