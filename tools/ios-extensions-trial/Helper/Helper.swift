// The helper: an app extension the system runs as a process of its own.
// Java lives here and never in the app; the two share nothing but lines of
// JSON. Lines named "helper.…" are answered here, all others go to Java's
// standard input, and what Java writes to its standard output goes back.
import ExtensionFoundation
import Foundation

@objc(TrialLines)
protocol TrialLines {
    func line(_ text: String)
}

@main
final class TrialHelper: AppExtension {
    required init() {}

    @AppExtensionPoint.Bind
    var extensionPoint: AppExtensionPoint {
        AppExtensionPoint.Identifier(host: "com.mediumdev.scancore.trial", name: "java-helper")
    }

    var configuration: some AppExtensionConfiguration {
        ConnectionHandler { connection in Lines.shared.accept(connection) }
    }
}

private func jsonText(_ value: [String: Any]) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
    return String(decoding: data, as: UTF8.self)
}

private let javaMadeCallback: @convention(c) (Double, Double) -> Void = { loadMs, createMs in Lines.shared.javaMade(loadMs, createMs) }

final class Lines: NSObject, TrialLines, @unchecked Sendable {
    static let shared = Lines()

    private let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("trial")
    private var log: URL { folder.appendingPathComponent("java.log") }
    private var app: TrialLines?
    private var toJava: FileHandle?
    private var startId: Any?

    func accept(_ connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: TrialLines.self)
        connection.exportedObject = self
        connection.remoteObjectInterface = NSXPCInterface(with: TrialLines.self)
        // Without the app there is nothing left to do here.
        connection.invalidationHandler = { _exit(0) }
        app = connection.remoteObjectProxyWithErrorHandler { _ in } as? TrialLines
        connection.resume()
        return true
    }

    private func answer(_ id: Any, _ result: [String: Any]) { app?.line(jsonText(["id": id, "result": result])) }
    private func fail(_ id: Any, _ message: String) { app?.line(jsonText(["id": id, "error": ["message": message]])) }

    func line(_ text: String) {
        guard let request = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let id = request["id"] else { return }
        let method = request["method"] as? String ?? ""
        let params = request["params"] as? [String: Any] ?? [:]
        switch method {
        case "helper.info": answer(id, info())
        case "helper.echo": answer(id, ["text": params["text"] ?? ""])
        case "helper.file": keep(id, params)
        case "helper.start": start(id, params)
        case "helper.log":
            let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
            answer(id, ["text": String(text.suffix(6000))])
        case "helper.crash":
            switch params["way"] as? String {
            case "kill": kill(getpid(), SIGKILL)
            case "exit": _exit(1)
            default: abort()
            }
        default:
            guard let toJava else { return fail(id, "Java is not running") }
            do { try toJava.write(contentsOf: Data((text + "\n").utf8)) } catch { fail(id, "Java is gone: \(error)") }
        }
    }

    private func info() -> [String: Any] {
        let mb = { (bytes: UInt64) in (Double(bytes) / 1_048_576 * 10).rounded() / 10 }
        return [
            "pid": getpid(), "parent": getppid(), "bundle": Bundle.main.bundleIdentifier ?? "", "path": Bundle.main.bundlePath,
            "home": NSHomeDirectory(), "footprintMb": mb(trial_footprint()), "peakMb": mb(trial_footprint_peak()),
            "leftMb": mb(trial_memory_left()), "writableCodeMb": mb(trial_executable_memory()),
        ]
    }

    // A file from the app, which the helper could not open by itself.
    private func keep(_ id: Any, _ params: [String: Any]) {
        guard let name = params["name"] as? String, !name.contains("/"), let data = Data(base64Encoded: params["base64"] as? String ?? "") else {
            return fail(id, "no file")
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(name)
            try data.write(to: url)
            answer(id, ["path": url.path, "bytes": data.count])
        } catch {
            fail(id, "\(error)")
        }
    }

    func javaMade(_ loadMs: Double, _ createMs: Double) {
        guard let id = startId else { return }
        startId = nil
        var result = info()
        result["loadMs"] = loadMs.rounded()
        result["createMs"] = createMs.rounded()
        answer(id, result)
    }

    private func start(_ id: Any, _ params: [String: Any]) {
        guard toJava == nil else { return fail(id, "Java runs already") }
        let library = Bundle.main.bundleURL.appendingPathComponent("Frameworks/Java.framework/Java").path
        let jarFolder = Bundle.main.bundleURL.appendingPathComponent("jars")
        guard FileManager.default.fileExists(atPath: library) else { return fail(id, "this helper was built without Java") }

        // "*" stands for all other jars; the ones named come first.
        var jars: [String] = []
        let all = ((try? FileManager.default.contentsOfDirectory(atPath: jarFolder.path)) ?? []).filter { $0.hasSuffix(".jar") }.sorted()
        for name in params["jars"] as? [String] ?? [] {
            jars += name == "*" ? all.filter { !jars.contains($0) } : [name]
        }
        let root = folder.appendingPathComponent("root")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for (name, value) in params["environment"] as? [String: String] ?? [:] { setenv(name, value, 1) }
        let options = (params["options"] as? [String] ?? []) + [
            "-Djava.class.path=" + jars.map { jarFolder.appendingPathComponent($0).path }.joined(separator: ":"),
            "-Djava.io.tmpdir=" + NSTemporaryDirectory(), "-Duser.home=" + NSHomeDirectory(),
            "-XX:ErrorFile=" + folder.appendingPathComponent("java-crash.log").path,
        ]
        var arguments = params["arguments"] as? [String] ?? []
        if let name = params["rootArgument"] as? String { arguments = [name, root.path] + arguments }
        let mainClass = (params["main"] as? String ?? "").replacingOccurrences(of: ".", with: "/")

        // Java's standard streams: two pipes and a log.
        let input = Pipe(), output = Pipe()
        dup2(input.fileHandleForReading.fileDescriptor, 0)
        dup2(output.fileHandleForWriting.fileDescriptor, 1)
        let logFile = open(log.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        if logFile >= 0 { dup2(logFile, 2) }
        toJava = input.fileHandleForWriting
        startId = id

        Thread { self.read(output.fileHandleForReading) }.start()
        let java = Thread {
            _ = input
            _ = output
            let status = withStrings(options) { options in
                withStrings(arguments) { arguments in
                    trial_run_java(library, mainClass, options.baseAddress, Int32(options.count), arguments.baseAddress, Int32(arguments.count), javaMadeCallback)
                }
            }
            if status != 0, let id = self.startId {
                self.startId = nil
                let text = (try? String(contentsOf: self.log, encoding: .utf8)) ?? ""
                self.fail(id, "Java failed (\(status)): \(text.suffix(1500))")
            }
        }
        java.stackSize = 8 << 20
        java.start()
    }

    // Java's answers, line by line. What is not JSON is the virtual machine
    // talking and goes to the log.
    private func read(_ handle: FileHandle) {
        var rest = Data()
        while true {
            let data = handle.availableData
            if data.isEmpty { return }
            rest.append(data)
            while let end = rest.firstIndex(of: 10) {
                let text = String(decoding: rest[rest.startIndex..<end], as: UTF8.self)
                rest = Data(rest[rest.index(after: end)...])
                if text.hasPrefix("{") { app?.line(text) } else { FileHandle.standardError.write(Data((text + "\n").utf8)) }
            }
        }
    }
}

private func withStrings<R>(_ strings: [String], _ body: (UnsafeBufferPointer<UnsafePointer<CChar>?>) -> R) -> R {
    let copies = strings.map { UnsafePointer(strdup($0)) }
    defer { copies.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
    return copies.withUnsafeBufferPointer(body)
}
