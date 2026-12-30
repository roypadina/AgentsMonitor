import Darwin
import Foundation

public struct CommandClient: Sendable {
    enum Failure: Error { case requestTooLarge }

    private let path: String

    public init(place: CommandPlace) { self.init(path: place.socket.path) }
    init(path: String) { self.path = path }

    public func send(_ call: CommandCall, timeout: TimeInterval = 10) throws -> CommandAnswer {
        let deadline = ContinuousClock.now + .seconds(timeout)
        let request: Data
        do { request = try CommandSocket.request(call) }
        catch CommandIOError.tooLarge { throw Failure.requestTooLarge }
        let fd = try CommandSocket.connect(path: path, until: deadline)
        defer { close(fd) }
        try CommandSocket.write(request, to: fd, until: deadline)
        let data = try CommandSocket.read(from: fd, until: deadline)
        return try CommandSocket.decode(CommandAnswer.self, from: data)
    }
}

public enum CommandChannelAnswer {
    static let busy = "Agents Monitor is busy. Try again."
    static let restart = "Please restart Agents Monitor."

    public static func failure(_ message: String, code: String, exit: Int32 = CommandExit.refused,
                        args: [String] = []) -> CommandAnswer {
        let options = args.prefix { $0 != "--" }
        if options.contains("--json") {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let json = try! encoder.encode(["error": ["code": code, "message": message]])
            return CommandAnswer(err: String(decoding: json, as: UTF8.self) + "\n", exit: exit)
        }
        return CommandAnswer(err: "agents-monitor: \(message)\n", exit: exit)
    }

    static func busy(args: [String] = []) -> CommandAnswer { failure(busy, code: "busy", args: args) }
}
