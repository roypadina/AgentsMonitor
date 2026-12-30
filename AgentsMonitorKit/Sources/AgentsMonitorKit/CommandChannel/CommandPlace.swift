import Darwin
import Foundation

public struct CommandPlace: Sendable {
    public let supportFolder: URL
    public let userHome: URL
    public let preferenceDomain: String
    public let isMadeUp: Bool

    public var lock: URL { supportFolder.appendingPathComponent("command.lock") }
    public var socket: URL { supportFolder.appendingPathComponent("command.sock") }
    public var state: URL { supportFolder.appendingPathComponent("command-state.json") }
    public var history: URL { supportFolder.appendingPathComponent("history.jsonl") }
    var spendHistory: URL { supportFolder.appendingPathComponent("openrouter-history.jsonl") }
    var backups: URL { supportFolder.appendingPathComponent("backups", isDirectory: true) }
    var preferences: URL { URL(fileURLWithPath: preferenceDomain + ".plist") }
    var cache: URL {
        isMadeUp ? supportFolder.appendingPathComponent("cache", isDirectory: true)
            : SharedUsageCache.directory(home: userHome.path)
    }

    public static var real: CommandPlace {
        CommandPlace(supportFolder: UsageHistory.defaultURL.deletingLastPathComponent(),
                     userHome: FileManager.default.homeDirectoryForCurrentUser,
                     preferenceDomain: "com.roy.agentsmonitor", isMadeUp: false)
    }

    public enum InvalidHome: Error { case missing, invalid }

    public static func resolve(environment: [String: String] = ProcessInfo.processInfo.environment,
                               temporaryDirectory: URL = FileManager.default.temporaryDirectory,
                               requireMadeUp: Bool = false) throws -> CommandPlace {
        guard let name = environment["AGENTSMONITOR_HOME"] else {
            if requireMadeUp { throw InvalidHome.missing }
            return .real
        }
        let temp = try resolvedPath(temporaryDirectory.path)
        let path = try resolvedPath(name)
        guard isInside(path, folder: temp), path != temp else { throw InvalidHome.invalid }
        let home = try resolvedPath(path + "/home")
        guard isInside(home, folder: path), home != path else { throw InvalidHome.invalid }
        return CommandPlace(supportFolder: URL(fileURLWithPath: path, isDirectory: true),
                            userHome: URL(fileURLWithPath: home, isDirectory: true),
                            preferenceDomain: path + "/agents-monitor-test", isMadeUp: true)
    }

    static func isInside(_ path: String, folder: String) -> Bool {
        path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
    }

    /// Resolve each link before processing the next component, including "..". The last
    /// components may be absent when the caller picks a new home.
    static func resolvedPath(_ path: String) throws -> String {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw InvalidHome.invalid }
        var pending = Array(path.split(separator: "/").reversed())
        var resolved: [Substring] = []
        var links = 0
        while let part = pending.popLast() {
            switch part {
            case ".": continue
            case "..": _ = resolved.popLast()
            default:
                let next = "/" + (resolved + [part]).joined(separator: "/")
                var info = stat()
                if lstat(next, &info) == 0 {
                    if info.st_mode & S_IFMT == S_IFLNK {
                        links += 1
                        guard links <= 40 else { throw InvalidHome.invalid }
                        let target = try FileManager.default.destinationOfSymbolicLink(atPath: next)
                        if target.hasPrefix("/") { resolved.removeAll() }
                        pending.append(contentsOf: target.split(separator: "/").reversed())
                        continue
                    }
                    guard info.st_mode & S_IFMT == S_IFDIR || pending.isEmpty else { throw InvalidHome.invalid }
                } else if errno != ENOENT {
                    throw InvalidHome.invalid
                }
                resolved.append(part)
            }
        }
        return "/" + resolved.joined(separator: "/")
    }

    /// The real app reads its own preferences as `.standard`: macOS gives no suite for an app's own identifier.
    func openPreferences() -> UserDefaults { isMadeUp ? UserDefaults(suiteName: preferenceDomain)! : .standard }

    func prepareSupportFolder() throws {
        try FileManager.default.createDirectory(at: supportFolder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let fd = open(supportFolder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw CommandIOError.system(errno) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), fchmod(fd, 0o700) == 0 else {
            throw CommandIOError.unsafeFile
        }
    }
}

enum CommandIOError: Error {
    case system(Int32), unsafeFile, pathTooLong, peer, timeout, incomplete, tooLarge, badMessage, wrongVersion
}
