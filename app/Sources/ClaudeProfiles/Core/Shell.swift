import Foundation

struct ShellResult {
    let status: Int32
    let out: String
    let err: String
}

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Runs a tool and collects its output. Both pipes are drained before waiting,
/// so a chatty child can't fill a pipe and deadlock.
@discardableResult
func shell(_ tool: String, _ args: [String], env: [String: String] = [:]) throws -> ShellResult {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    if !env.isEmpty {
        p.environment = ProcessInfo.processInfo.environment.merging(env) { _, new in new }
    }
    let out = Pipe(), err = Pipe()
    p.standardOutput = out
    p.standardError = err
    // waitUntilExit polls, adding some 65 ms to even the quickest tool.
    let exited = DispatchSemaphore(value: 0)
    p.terminationHandler = { _ in exited.signal() }
    try p.run()
    var errData = Data()
    let group = DispatchGroup()
    group.enter()
    DispatchQueue.global().async {
        errData = err.fileHandleForReading.readDataToEndOfFile()
        group.leave()
    }
    let outData = out.fileHandleForReading.readDataToEndOfFile()
    group.wait()
    exited.wait()
    return ShellResult(status: p.terminationStatus,
                       out: String(decoding: outData, as: UTF8.self),
                       err: String(decoding: errData, as: UTF8.self))
}

/// Like `shell`, but throws with the tool's stderr when it fails.
@discardableResult
func shellChecked(_ tool: String, _ args: [String]) throws -> String {
    let r = try shell(tool, args)
    guard r.status == 0 else {
        let msg = r.err.trimmingCharacters(in: .whitespacesAndNewlines)
        throw AppError(msg.isEmpty ? "\((tool as NSString).lastPathComponent) failed (\(r.status))" : msg)
    }
    return r.out
}
