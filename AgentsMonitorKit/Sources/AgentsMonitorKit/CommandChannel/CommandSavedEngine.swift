import Foundation

/// The engine as the program uses it: the words without the app, and answers from the app's saved state while the app is closed.
public struct CommandSavedEngine: CommandProgramEngine {
    private let version: String?

    /// `version`: the app's, from the bundle the program lies in.
    public init(version: String?) { self.version = version }

    public func local(_ args: [String]) -> CommandAnswer? { CommandEngine.local(args, version: version) }
    public func needsApp(_ args: [String]) -> Bool { CommandEngine.needsApp(args) }
    public func inputFile(_ args: [String]) -> String? { CommandEngine.inputFile(args) }
    public func outputFile(_ args: [String]) -> String? { CommandEngine.outputFile(args) }

    public func runSaved(_ call: CommandCall, state: Data, place: CommandPlace) async -> CommandAnswer? {
        guard let state = try? CommandState.decode(state) else { return nil }
        let samples = await CommandEngine.samples(call, history: place.history)
        return await CommandEngine.run(call, state: state, history: samples, now: Date(), home: place.userHome.path)
    }
}
