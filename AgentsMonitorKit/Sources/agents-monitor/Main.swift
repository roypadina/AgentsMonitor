import AgentsMonitorKit
import Darwin
import Foundation

@main
struct AgentsMonitorCommand {
    static func main() async {
        signal(SIGPIPE, SIG_IGN)
        #if DEBUG
        let requireMadeUp = true
        #else
        let requireMadeUp = false
        #endif
        let helpers = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
        let bundle = helpers?.deletingLastPathComponent().deletingLastPathComponent()
        let app = bundle?.pathExtension == "app" ? bundle : nil
        let version = app.flatMap(Bundle.init(url:))?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let program = CommandProgram(engine: CommandSavedEngine(version: version), appBundle: app)
        let answer = await program.answer(args: Array(CommandLine.arguments.dropFirst()), requireMadeUp: requireMadeUp)
        exit(CommandProgram.print(answer))
    }
}
