import Foundation

public struct ShellError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum Shell {
    /// Apps opened from Finder get a bare PATH, so look where Homebrew installs things.
    static let searchPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    public static func find(_ tool: String) -> String? {
        searchPath.split(separator: ":").map { "\($0)/\(tool)" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Runs a tool and returns its stdout. Arguments are never passed through a shell.
    /// `okCodes` lists exit codes that are not failures: lsof exits 1 when it finds nothing.
    public static func run(_ tool: String, _ args: [String], okCodes: Set<Int32> = [0],
                           timeout: TimeInterval = 20) async throws -> String {
        guard let path = find(tool) else { throw ShellError("\(tool) is not installed") }
        return try await withCheckedThrowingContinuation { done in
            DispatchQueue.global().async {
                let p = Process(), out = Pipe(), err = Pipe()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = args
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = searchPath
                p.environment = env
                p.standardInput = FileHandle.nullDevice
                p.standardOutput = out
                p.standardError = err
                do { try p.run() } catch { return done.resume(throwing: error) }

                let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

                // Drain both pipes at once: a full stderr pipe would block the tool forever.
                var errData = Data()
                let group = DispatchGroup()
                DispatchQueue.global().async(group: group) { errData = err.fileHandleForReading.readDataToEndOfFile() }
                let outData = out.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                p.waitUntilExit()
                killer.cancel()

                if p.terminationReason == .uncaughtSignal {
                    done.resume(throwing: ShellError("\(tool) took too long to answer"))
                } else if okCodes.contains(p.terminationStatus) {
                    done.resume(returning: String(decoding: outData, as: UTF8.self))
                } else {
                    let text = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    done.resume(throwing: ShellError(text.isEmpty ? "\(tool) failed" : text))
                }
            }
        }
    }
}
