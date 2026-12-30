import Foundation

/// One call of `agents-monitor`, as the command hands it to the running app.
public struct CommandCall: Codable, Equatable, Sendable {
    public static let version = 1
    public var v = CommandCall.version
    public var args: [String]
    /// The bytes of a file or standard input, as text; nil when the verb needs none.
    public var input: String?
    /// The caller's folder: relative paths count from it.
    public var folder: String

    public init(args: [String], input: String? = nil, folder: String) {
        self.args = args; self.input = input; self.folder = folder
    }
}

/// What the command prints, and its exit code.
public struct CommandAnswer: Codable, Equatable, Sendable {
    public var v = CommandCall.version
    public var out = ""
    public var err = ""
    public var exit: Int32 = 0

    public init(out: String = "", err: String = "", exit: Int32 = 0) {
        self.out = out; self.err = err; self.exit = exit
    }
}

/// Exit codes, the same in every app with a command line.
public enum CommandExit {
    public static let done: Int32 = 0, refused: Int32 = 1, usage: Int32 = 2, notRunning: Int32 = 3
}
