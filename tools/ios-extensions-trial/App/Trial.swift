// The trial's steps, chosen with --steps helper,java,host.
import ExtensionFoundation
import Foundation

final class Trial: @unchecked Sendable {
    private let options: [String: String]
    private let results = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("results.txt")
    private var identity: AppExtensionIdentity?

    init() {
        let arguments = CommandLine.arguments
        var options: [String: String] = [:]
        for (name, value) in zip(arguments, arguments.dropFirst()) where name.hasPrefix("--") {
            options[String(name.dropFirst(2))] = value
        }
        self.options = options
        try? FileManager.default.removeItem(at: results)
    }

    private func report(_ step: String, _ values: [String: Any]) {
        var values = values
        values["step"] = step
        let text = "RESULT " + jsonText(values) + "\n"
        print(text, terminator: "")
        fflush(stdout)
        if let handle = try? FileHandle(forWritingTo: results) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? Data(text.utf8).write(to: results)
        }
    }

    private func report(_ step: String, _ answer: Answer) {
        var values: [String: Any] = ["ms": answer.ms.rounded()]
        if let error = answer.error { values["error"] = error }
        if let result = answer.result {
            let text = JSONSerialization.isValidJSONObject(result) ? jsonTextOf(result) : "\(result)"
            values["result"] = text.count > 400 ? String(text.prefix(400)) + "…" : text
        }
        report(step, values)
    }

    private func jsonTextOf(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    func run() async {
        let steps = (options["steps"] ?? "helper").split(separator: ",").map(String.init)
        report("app", ["pid": getpid(), "bundle": Bundle.main.bundleIdentifier ?? "", "home": NSHomeDirectory()])
        do {
            guard try await findHelper() else {
                report("end", ["ok": false, "reason": "the system offers no helper"])
                exit(3)
            }
            if steps.contains("helper") { try await helperAlone() }
            if steps.contains("java") { try await java() }
            if steps.contains("host") { try await host() }
            report("end", ["ok": true])
            exit(0)
        } catch {
            report("end", ["ok": false, "reason": "\(error)"])
            exit(4)
        }
    }

    // The system tells which helpers it knows for our extension point; right
    // after an install that can take a moment.
    private func findHelper() async throws -> Bool {
        let started = now()
        let monitor = try await AppExtensionPoint.Monitor(appExtensionPoint: .javaHelper)
        for _ in 0..<40 {
            let state = await monitor.state
            if let found = state.identities.first {
                identity = found
                report("found", ["ms": (now() - started).rounded(), "count": state.identities.count, "helper": found.bundleIdentifier])
                return true
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        let state = await monitor.state
        report("found", ["count": 0, "disabled": state.disabledCount, "unapproved": state.unapprovedCount])
        return false
    }

    private func started(_ step: String) async throws -> HelperProcess {
        let helper = HelperProcess()
        try await helper.start(identity!)
        let info = await helper.call("helper.info", seconds: 20)
        var values = info.fields
        values["processMs"] = helper.processMs.rounded()
        values["connectionMs"] = helper.connectionMs.rounded()
        values["firstAnswerMs"] = (helper.connectionMs + info.ms).rounded()
        values["appPid"] = getpid()
        if let error = info.error { values["error"] = error }
        report(step, values)
        return helper
    }

    private func memory(_ helper: HelperProcess, _ step: String) async {
        report(step, await helper.call("helper.info", seconds: 20).fields)
    }

    // Step 1: a process of its own, lines both ways, and a crash.
    private func helperAlone() async throws {
        let helper = try await started("helper.started")
        report("helper.echo", await helper.call("helper.echo", ["text": "Größe ✓ 漫画"]))
        var times: [Double] = []
        for i in 0..<200 { times.append(await helper.call("helper.echo", ["text": "\(i)"]).ms) }
        times.sort()
        report("helper.echo200", ["medianMs": (times[100] * 100).rounded() / 100, "worstMs": (times[199] * 100).rounded() / 100])
        let big = await helper.call("helper.echo", ["text": String(repeating: "x", count: 4_000_000)])
        report("helper.echo4mb", ["ms": big.ms.rounded(), "back": (big.fields["text"] as? String)?.count ?? 0, "error": big.error ?? ""])

        for way in ["abort", "kill", "exit"] {
            let victim = way == "abort" ? helper : try await started("helper.\(way).started")
            let answer = await victim.call("helper.crash", ["way": way], seconds: 10)
            try await Task.sleep(for: .seconds(1))
            let later = await victim.call("helper.echo", ["text": "still there?"], seconds: 5)
            report("helper.\(way)", [
                "appAlive": true, "appPid": getpid(), "callEndedWith": answer.error ?? "an answer", "callEndedAfterMs": answer.ms.rounded(),
                "seen": victim.seen, "laterCall": later.error ?? "answered",
            ])
            victim.stop()
            try await Task.sleep(for: .milliseconds(500))
        }
        let again = try await started("helper.again")
        again.stop()
        try await Task.sleep(for: .seconds(1))
    }

    private let javaOptions = [
        "-Xss2m", "-Xmx192m", "-XX:+UseSerialGC", "-XX:CompressedClassSpaceSize=64m", "-XX:+DisplayVMOutputToStderr",
        "-Dfile.encoding=UTF-8", "--sun-misc-unsafe-memory-access=allow",
    ]

    // Step 2: a small class in Java in the helper.
    private func java() async throws {
        let helper = try await started("java.helper")
        report("java.start", await helper.call("helper.start", ["main": "trial.Hello", "jars": ["trial.jar"], "options": javaOptions]))
        report("java.hello", await helper.call("hello", seconds: 60))
        report("java.again", await helper.call("hello", seconds: 60))
        await memory(helper, "java.memory")
        report("java.crash", await helper.call("helper.crash", ["way": "abort"], seconds: 10))
        try await Task.sleep(for: .seconds(1))
        report("java.crash.app", ["appAlive": true, "seen": helper.seen])
        helper.stop()
        try await Task.sleep(for: .seconds(1))
    }

    private func startHost(_ helper: HelperProcess) async -> Answer {
        let begun = now()
        let port = options["port"] ?? "8123"
        let start = await helper.call("helper.start", [
            "main": "com.mediumdev.scancore.host.desktop.MainKt", "jars": ["trial.jar", "*"],
            "options": javaOptions + ["-Dscancore.testext.base=http://fixture.test:\(port)"],
            "environment": ["SCANCORE_HOST_TEST_LOOPBACK": "1"],
            "rootArgument": "--root", "arguments": ["--app-version", "trial"],
        ])
        report("host.start", start)
        let hello = await helper.call("hello", seconds: 120)
        report("host.hello", hello)
        report("host.ready", ["ms": (now() - begun).rounded()])
        return hello
    }

    // Step 3: SCANCORE's extension host with the test extension.
    private func host() async throws {
        let helper = try await started("host.helper")
        // The helper cannot read the app's files, so they are handed over.
        let files = Bundle.main.bundleURL.appendingPathComponent("extension")
        var paths: [String: String] = [:]
        for name in ["testext.jar", "testext.apk"] {
            let data = try Data(contentsOf: files.appendingPathComponent(name))
            let put = await helper.call("helper.file", ["name": name, "base64": data.base64EncodedString()])
            report("host.file.\(name)", ["ms": put.ms.rounded(), "bytes": data.count, "error": put.error ?? ""])
            paths[name] = put.fields["path"] as? String ?? ""
        }
        let signer = try String(contentsOf: files.appendingPathComponent("signer.txt"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard await startHost(helper).error == nil else {
            report("host.log", await helper.call("helper.log"))
            throw NSError(domain: "trial", code: 1, userInfo: [NSLocalizedDescriptionKey: "the host did not start"])
        }
        await memory(helper, "host.memory.started")

        var last: [String: Any] = [:]
        for (kind, pkg) in [("jar", "com.mediumdev.scancore.testext.jar"), ("apk", "com.mediumdev.scancore.testext")] {
            var params: [String: Any] = ["pkg": pkg, "apk": paths["testext.\(kind)"] ?? "", "signer": signer]
            let load = await helper.call("load", params, seconds: 120)
            report("host.\(kind).load", load)
            guard let source = (load.result as? [[String: Any]])?.first?["id"] else { continue }
            params["source"] = source
            let calls: [(String, [String: Any])] = [
                ("popular", ["page": 1]), ("popular", ["page": 1]), ("latest", ["page": 1]), ("search", ["page": 1, "query": "Two"]),
                ("chapters", ["url": "/series/1"]), ("pages", ["url": "/chapter/2"]), ("preferences", [:]),
                // Needs the JavaScript engine, which is left out: must fail alone.
                ("details", ["url": "/series/1"]), ("popular", ["page": 1]),
            ]
            for (method, more) in calls {
                report("host.\(kind).\(method)", await helper.call(method, params.merging(more) { $1 }))
            }
            await memory(helper, "host.memory.\(kind)")
            last = params
        }
        report("host.log", await helper.call("helper.log"))

        // Killed in the middle of a call, as the system does when it needs
        // the memory, then started again.
        let request = last.merging(["page": 1, "query": "slow"]) { $1 }
        async let call = helper.call("search", request)
        try await Task.sleep(for: .milliseconds(300))
        _ = await helper.call("helper.crash", ["way": "kill"], seconds: 10)
        report("host.killed", await call)
        helper.stop()
        try await Task.sleep(for: .seconds(1))
        let second = try await started("host.again.helper")
        _ = await startHost(second)
        report("host.again.shutdown", await second.call("shutdown", seconds: 20))
        try await Task.sleep(for: .seconds(1))
        report("host.again.end", ["seen": second.seen])
        second.stop()
    }
}
