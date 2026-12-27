// The helper as the app sees it: a process of its own, spoken to with one
// JSON object per line, like the extension host on computers.
import ExtensionFoundation
import Foundation

extension AppExtensionPoint {
    @Definition
    static var javaHelper: AppExtensionPoint {
        Name("java-helper")
        UserInterface(false)
    }
}

@objc(TrialLines)
protocol TrialLines {
    func line(_ text: String)
}

struct Answer: @unchecked Sendable {
    let values: [String: Any]
    let ms: Double

    var result: Any? { values["result"] }
    var fields: [String: Any] { result as? [String: Any] ?? [:] }
    var error: String? {
        guard let error = values["error"] as? [String: Any] else { return nil }
        return error["message"] as? String ?? "error"
    }
}

func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000 }

func jsonText(_ value: [String: Any]) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]) else {
        return "{\"unprintable\":true}"
    }
    return String(decoding: data, as: UTF8.self)
}

final class HelperProcess: NSObject, TrialLines, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [Int: CheckedContinuation<[String: Any], Never>] = [:]
    private var nextId = 1
    private var events: [[String: Any]] = []
    private var process: AppExtensionProcess?
    private var connection: NSXPCConnection?
    private var startedAt = now()

    // How long the two steps of the start took.
    private(set) var processMs = 0.0
    private(set) var connectionMs = 0.0

    func start(_ identity: AppExtensionIdentity) async throws {
        startedAt = now()
        let configuration = AppExtensionProcess.Configuration(appExtensionIdentity: identity) { [weak self] in
            self?.lost("process interrupted")
        }
        let process = try await AppExtensionProcess(configuration: configuration)
        processMs = now() - startedAt
        let connection = try process.makeXPCConnection()
        connection.remoteObjectInterface = NSXPCInterface(with: TrialLines.self)
        connection.exportedInterface = NSXPCInterface(with: TrialLines.self)
        connection.exportedObject = self
        connection.interruptionHandler = { [weak self] in self?.lost("connection interrupted") }
        connection.invalidationHandler = { [weak self] in self?.lost("connection invalidated") }
        connection.resume()
        connectionMs = now() - startedAt
        self.process = process
        self.connection = connection
    }

    func stop() {
        connection?.invalidate()
        process?.invalidate()
        connection = nil
        process = nil
    }

    // What happened to the helper so far, with the time since its start.
    var seen: [[String: Any]] { lock.withLock { events } }

    private func lost(_ what: String) {
        let left = lock.withLock { () -> [CheckedContinuation<[String: Any], Never>] in
            events.append(["event": what, "ms": (now() - startedAt).rounded()])
            let left = Array(waiting.values)
            waiting = [:]
            return left
        }
        left.forEach { $0.resume(returning: ["error": ["message": "helper lost: \(what)"]]) }
    }

    func call(_ method: String, _ params: [String: Any] = [:], seconds: Double = 60) async -> Answer {
        let started = now()
        let id = lock.withLock { () -> Int in
            defer { nextId += 1 }
            return nextId
        }
        let text = jsonText(["id": id, "method": method, "params": params])
        let values = await withCheckedContinuation { (continuation: CheckedContinuation<[String: Any], Never>) in
            lock.withLock { waiting[id] = continuation }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [weak self] in
                self?.answer(id, ["error": ["message": "no answer in \(Int(seconds)) s"]])
            }
            let remote = connection?.remoteObjectProxyWithErrorHandler { [weak self] error in
                self?.answer(id, ["error": ["message": "XPC: \(error.localizedDescription)"]])
            }
            if let remote = remote as? TrialLines {
                remote.line(text)
            } else {
                answer(id, ["error": ["message": "no connection"]])
            }
        }
        return Answer(values: values, ms: now() - started)
    }

    private func answer(_ id: Int, _ values: [String: Any]) {
        lock.withLock { waiting.removeValue(forKey: id) }?.resume(returning: values)
    }

    // A line from the helper.
    func line(_ text: String) {
        guard let values = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            lock.withLock { events.append(["event": "unreadable line", "text": String(text.prefix(200))]) }
            return
        }
        if let id = values["id"] as? Int, values["ask"] == nil {
            answer(id, values)
        } else {
            lock.withLock { events.append(["event": "unasked", "line": String(text.prefix(300))]) }
        }
    }
}
