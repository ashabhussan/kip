import Foundation

public struct ShellError: LocalizedError {
    public let message: String
    public let timedOut: Bool
    public init(_ message: String, timedOut: Bool = false) { self.message = message; self.timedOut = timedOut }
    public var errorDescription: String? { message }
}

public enum Shell {
    public struct Output {
        public let out: String, err: String, status: Int32
        func failure(_ tool: String) -> ShellError {
            let text = err.trimmingCharacters(in: .whitespacesAndNewlines)
            return ShellError(text.isEmpty ? "\(tool) failed" : text)
        }
    }

    /// Apps opened from Finder get a bare PATH, so look where Homebrew installs things.
    static let searchPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    public static func find(_ tool: String) -> String? {
        searchPath.split(separator: ":").map { "\($0)/\(tool)" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Runs a tool and returns its stdout.
    /// `okCodes` lists exit codes that are not failures: lsof exits 1 when it finds nothing.
    public static func run(_ tool: String, _ args: [String], okCodes: Set<Int32> = [0],
                           timeout: TimeInterval = 20) async throws -> String {
        let r = try await output(tool, args, timeout: timeout)
        guard okCodes.contains(r.status) else { throw r.failure(tool) }
        return r.out
    }

    /// Runs a tool to the end, whatever its exit code. Arguments are never passed through a shell.
    public static func output(_ tool: String, _ args: [String], timeout: TimeInterval = 20) async throws -> Output {
        guard let path = find(tool) else { throw ShellError("\(tool) is not installed") }
        return try await withCheckedThrowingContinuation { Run(tool, path, args, timeout, $0).start() }
    }

    /// One running tool. All state is touched only on `queue`, and no thread waits, so many can run at once.
    private final class Run: @unchecked Sendable {
        let tool: String, timeout: TimeInterval
        let process = Process(), pipes = [Pipe(), Pipe()]
        let queue = DispatchQueue(label: "perch.shell")
        var done: CheckedContinuation<Output, Error>?
        var data = [Data(), Data()], open = 2, exited = false, late = false
        var timer: DispatchSourceTimer?

        init(_ tool: String, _ path: String, _ args: [String], _ timeout: TimeInterval, _ done: CheckedContinuation<Output, Error>) {
            self.tool = tool; self.timeout = timeout; self.done = done
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = Shell.searchPath
            env["LC_ALL"] = "en_US.UTF-8"  // Without it, lsof garbles names such as "café".
            process.environment = env
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = pipes[0]
            process.standardError = pipes[1]
        }

        func start() {
            for i in 0...1 {
                pipes[i].fileHandleForReading.readabilityHandler = { h in
                    let new = h.availableData
                    if new.isEmpty { h.readabilityHandler = nil }
                    self.queue.async {
                        if new.isEmpty { self.open -= 1; self.finishIfReady() } else { self.data[i].append(new) }
                    }
                }
            }
            process.terminationHandler = { _ in
                self.queue.async {
                    self.exited = true
                    self.finishIfReady()
                    // A background child can hold the pipes open for ever. Its parent is gone, so stop listening soon.
                    self.after(1) { self.finish() }
                }
            }
            queue.async {
                do { try self.process.run() } catch { return self.end(.failure(error)) }
                self.after(self.timeout) {
                    self.late = true
                    self.process.terminate()
                    self.after(1) {
                        if !self.exited { kill(self.process.processIdentifier, SIGKILL) }
                        self.finish()
                    }
                }
            }
        }

        /// Replaces the timer before it, so a finished run keeps nothing alive.
        func after(_ seconds: TimeInterval, _ body: @escaping () -> Void) {
            timer?.cancel()
            guard done != nil else { return }
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + seconds)
            t.setEventHandler(handler: body)
            timer = t
            t.resume()
        }

        func finishIfReady() { if exited && open == 0 { finish() } }

        func finish() {
            if late { return end(.failure(ShellError("\(tool) took too long to answer", timedOut: true))) }
            if process.terminationReason == .uncaughtSignal { return end(.failure(ShellError("\(tool) stopped unexpectedly"))) }
            end(.success(Output(out: String(decoding: data[0], as: UTF8.self), err: String(decoding: data[1], as: UTF8.self),
                                status: process.terminationStatus)))
        }

        func end(_ result: Result<Output, Error>) {
            timer?.cancel(); timer = nil
            process.terminationHandler = nil
            for p in pipes { p.fileHandleForReading.readabilityHandler = nil }
            done?.resume(with: result)
            done = nil
        }
    }
}
