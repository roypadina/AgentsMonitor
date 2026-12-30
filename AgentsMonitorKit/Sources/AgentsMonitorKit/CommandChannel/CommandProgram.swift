import Darwin
import Foundation

public protocol CommandProgramEngine {
    func local(_ args: [String]) -> CommandAnswer?
    func needsApp(_ args: [String]) -> Bool
    func inputFile(_ args: [String]) -> String?
    func outputFile(_ args: [String]) -> String?
    /// Nil means the saved state is unreadable or from another version.
    func runSaved(_ call: CommandCall, state: Data, place: CommandPlace) async -> CommandAnswer?
}

public struct CommandProgram {
    private let engine: any CommandProgramEngine
    private let send: (CommandPlace, CommandCall, TimeInterval) throws -> CommandAnswer
    private let appBundle: URL?
    private static let maxInput = 2 * 1024 * 1024

    public init(engine: any CommandProgramEngine, appBundle: URL? = nil) {
        self.init(engine: engine, appBundle: appBundle, send: {
            try CommandClient(place: $0).send($1, timeout: $2)
        })
    }

    init(engine: any CommandProgramEngine, appBundle: URL? = nil,
         send: @escaping (CommandPlace, CommandCall, TimeInterval) throws -> CommandAnswer) {
        self.engine = engine
        self.appBundle = appBundle
        self.send = send
    }

    public func answer(args: [String], environment: [String: String] = ProcessInfo.processInfo.environment,
                       folder: String = FileManager.default.currentDirectoryPath,
                       stdin: Int32 = STDIN_FILENO, requireMadeUp: Bool) async -> CommandAnswer {
        func fail(_ message: String, code: String, exit: Int32 = CommandExit.refused) -> CommandAnswer {
            CommandChannelAnswer.failure(message, code: code, exit: exit, args: args)
        }
        let place: CommandPlace
        do { place = try CommandPlace.resolve(environment: environment, requireMadeUp: requireMadeUp) }
        catch CommandPlace.InvalidHome.missing {
            return fail("Set AGENTSMONITOR_HOME to a folder in the temporary directory for a debug build.",
                        code: "usage", exit: CommandExit.usage)
        } catch {
            return fail("AGENTSMONITOR_HOME must name a folder inside the temporary directory.",
                        code: "usage", exit: CommandExit.usage)
        }
        if let local = engine.local(args) { return local }
        let presence = CommandLock.probe(place)
        if presence == .unknown { return CommandChannelAnswer.busy(args: args) }
        if presence == .free, engine.needsApp(args) {
            return fail("Agents Monitor is not running. Open it and try again.", code: "not-running", exit: CommandExit.notRunning)
        }

        let waiting = args.first?.lowercased() == "refresh" && args.prefix { $0 != "--" }.contains("--wait")
        // Leave time to return the engine's own 90-second refresh timeout answer.
        let deadline = ContinuousClock.now + .seconds(waiting ? 95 : 10)
        let input: String?
        do {
            input = try engine.inputFile(args).map { try Self.readInput($0, from: folder, stdin: stdin, until: deadline) }
        } catch {
            return fail("Couldn't read the input as UTF-8 (2 MB at most).", code: "usage", exit: CommandExit.usage)
        }

        let call = CommandCall(args: args, input: input, folder: folder)
        var answer: CommandAnswer
        if presence == .held {
            let remaining = ContinuousClock.now.duration(to: deadline).components
            let timeout = Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18
            do { answer = try send(place, call, timeout) }
            catch CommandIOError.wrongVersion { return fail(CommandChannelAnswer.restart, code: "failed") }
            catch CommandClient.Failure.requestTooLarge {
                return fail("The command request is too large.", code: "usage", exit: CommandExit.usage)
            } catch { return CommandChannelAnswer.busy(args: args) }
            // The overflow response has no request to take its format from.
            if answer == CommandChannelAnswer.busy() { return CommandChannelAnswer.busy(args: args) }
            if answer == CommandChannelAnswer.failure(CommandChannelAnswer.restart, code: "failed") {
                return fail(CommandChannelAnswer.restart, code: "failed")
            }
        } else {
            guard let data = try? CommandPrivateFile.read(place.state),
                  let saved = await engine.runSaved(call, state: data, place: place) else {
                return fail("Open Agents Monitor once and try again.", code: "not-running", exit: CommandExit.notRunning)
            }
            answer = saved
        }

        if answer.exit == CommandExit.done, let output = engine.outputFile(args), output != "-" {
            do {
                try Self.createOutput(output, from: folder, bytes: Data(answer.out.utf8),
                                      excluded: [place.supportFolder, appBundle].compactMap { $0 })
                answer.out = ""
            } catch {
                return fail("Couldn't create the output file. Choose a new file outside the app's folders.", code: "failed")
            }
        }
        return answer
    }

    /// The entry point ignores SIGPIPE before calling this method so EPIPE can end the program quietly.
    public static func print(_ answer: CommandAnswer, stdout: Int32 = STDOUT_FILENO,
                             stderr: Int32 = STDERR_FILENO) -> Int32 {
        do {
            try write(Data(answer.out.utf8), to: stdout)
            try write(Data(answer.err.utf8), to: stderr)
            return answer.exit
        } catch CommandIOError.system(EPIPE) {
            return CommandExit.done
        } catch {
            return CommandExit.refused
        }
    }

    private static func absolute(_ path: String, from folder: String) throws -> String {
        guard !path.isEmpty, !path.utf8.contains(0) else { throw CommandIOError.unsafeFile }
        return path.hasPrefix("/") ? path : folder + "/" + path
    }

    private static func readInput(_ name: String, from folder: String, stdin: Int32,
                                  until deadline: ContinuousClock.Instant) throws -> String {
        let fd: Int32
        if name == "-" { fd = stdin }
        else {
            fd = open(try absolute(name, from: folder), O_RDONLY | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { throw CommandIOError.system(errno) }
        }
        defer { if name != "-" { close(fd) } }
        if name != "-" {
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw CommandIOError.unsafeFile }
            guard info.st_size <= maxInput else { throw CommandIOError.tooLarge }
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 32 * 1024)
        while true {
            try CommandSocket.wait(fd, events: POLLIN, until: deadline)
            let count = Darwin.read(fd, &buffer, min(buffer.count, maxInput + 1 - data.count))
            if count < 0, errno == EINTR || errno == EAGAIN { continue }
            guard count >= 0 else { throw CommandIOError.system(errno) }
            if count == 0 { break }
            guard data.count + count <= maxInput else { throw CommandIOError.tooLarge }
            data.append(contentsOf: buffer.prefix(count))
        }
        guard let input = String(data: data, encoding: .utf8) else { throw CommandIOError.badMessage }
        return input
    }

    private static func createOutput(_ name: String, from folder: String, bytes: Data, excluded: [URL]) throws {
        let path = try absolute(name, from: folder)
        let split = path.lastIndex(of: "/")!
        let filename = String(path[path.index(after: split)...])
        guard !filename.isEmpty, filename != ".", filename != ".." else { throw CommandIOError.unsafeFile }
        let parent = split == path.startIndex ? "/" : String(path[..<split])
        let directory = open(parent, O_DIRECTORY | O_RDONLY | O_CLOEXEC)
        guard directory >= 0 else { throw CommandIOError.system(errno) }
        defer { close(directory) }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(directory, F_GETPATH, &buffer) == 0 else { throw CommandIOError.system(errno) }
        let destination = String(cString: buffer)
        for folder in excluded {
            let forbidden = try CommandPlace.resolvedPath(folder.path)
            // APFS and HFS+ are commonly case-insensitive.
            guard !CommandPlace.isInside(destination.lowercased(), folder: forbidden.lowercased()) else {
                throw CommandIOError.unsafeFile
            }
        }
        let fd = openat(directory, filename, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o666)
        guard fd >= 0 else { throw CommandIOError.system(errno) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw CommandIOError.unsafeFile }
        do { try write(bytes, to: fd) }
        catch {
            var current = stat()
            if fstatat(directory, filename, &current, AT_SYMLINK_NOFOLLOW) == 0,
               current.st_ino == info.st_ino, current.st_dev == info.st_dev {
                unlinkat(directory, filename, 0)
            }
            throw error
        }
    }

    private static func write(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { bytes in
            var written = 0
            while written < bytes.count {
                let count = Darwin.write(fd, bytes.baseAddress!.advanced(by: written), bytes.count - written)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw CommandIOError.system(errno) }
                written += count
            }
        }
    }
}
