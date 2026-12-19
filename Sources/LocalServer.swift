import Foundation
import Combine

struct GlimmerError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct ModelPaths: Codable, Equatable {
    var server = (Bundle.main.object(forInfoDictionaryKey: "LocalLlamaServer") as? String)
        ?? "~/llama.cpp/build/bin/llama-server"
    var model = "~/.lmstudio/models/meta-models/Muse-Glimmer-1.5-30B-GGUF/Muse-Glimmer-1.5-30B-INT4-Q4_K.gguf"
    var projector = "~/.lmstudio/models/meta-models/Muse-Glimmer-1.5-30B-GGUF/mmproj-Muse-Glimmer-1.5-30B-INT4.gguf"

    static var saved: ModelPaths {
        guard let data = UserDefaults.standard.data(forKey: "LocalPaths"),
              let paths = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return paths
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "LocalPaths")
    }

    func validated() throws -> ModelPaths {
        func check(_ path: String, _ name: String, executable: Bool = false) throws -> String {
            let full = (path as NSString).expandingTildeInPath
            let fm = FileManager.default
            var dir: ObjCBool = false
            guard full.hasPrefix("/"), fm.fileExists(atPath: full, isDirectory: &dir),
                  !dir.boolValue, fm.isReadableFile(atPath: full) else {
                throw GlimmerError("Cannot read the \(name) at \(path). Choose its file in Settings.")
            }
            if executable && (!fm.isExecutableFile(atPath: full) || (full as NSString).lastPathComponent != "llama-server") {
                throw GlimmerError("Choose the executable named llama-server from your local llama.cpp build.")
            }
            return full
        }
        return try ModelPaths(server: check(server, "server", executable: true),
                              model: check(model, "model"), projector: check(projector, "image projector"))
    }
}

enum ModelState: Equatable {
    case stopped, loading(String, Double?), ready, stopping, failed(String)
    var label: String {
        switch self {
        case .stopped: return "Model stopped"
        case .loading(let name, let progress):
            return name + (progress.map { " · \(Int($0 * 100))%" } ?? "")
        case .ready: return "Ready"
        case .stopping: return "Stopping…"
        case .failed: return "Model unavailable"
        }
    }
    var error: String? { if case .failed(let message) = self { return message }; return nil }
    var isLoading: Bool { if case .loading = self { return true }; return false }
}

@MainActor
final class LocalServer: ObservableObject {
    nonisolated static let context = 4096
    @Published private(set) var state = ModelState.stopped
    private(set) var paths: ModelPaths
    private(set) var endpoint: LocalEndpoint?
    private var process: Process?
    private var control: FileHandle?
    private var deadline: Task<Void, Never>?
    private var discovery: Task<Void, Never>?
    private var check: Task<Void, Never>?
    private var diagnostic = ""
    private var afterStop: (() -> Void)?
    private var stopping = false
    private var key = ""
    private var loaded = false
    var processID: Int32? { process?.processIdentifier }

    init(paths: ModelPaths = .saved) { self.paths = paths }

    func start() {
        guard process == nil else { return }
        state = .loading("Starting server", nil)
        do {
            let files = try paths.validated()
            let child = Process()
            let input = Pipe(), status = Pipe(), logs = Pipe()
            child.executableURL = URL(fileURLWithPath: files.server)
            child.currentDirectoryURL = child.executableURL?.deletingLastPathComponent()
            child.arguments = ["-m", files.model, "--mmproj", files.projector,
                               "--host", "127.0.0.1", "--port", "0", "--offline",
                               "--no-ui", "--no-slots", "--log-colors", "off",
                               "--no-context-shift", "--cache-ram", "0",
                               "-c", String(Self.context), "-np", "1", "-ngl", "99"]
            key = UUID().uuidString + UUID().uuidString
            // Opt into this build's child mode. The child monitors stdin for parent loss.
            // Do not inherit llama options, proxy variables or caller credentials.
            child.environment = ["HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(),
                                 "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8",
                                 "LLAMA_SERVER_ROUTER_PORT": "0", "LLAMA_API_KEY": key]
            child.standardInput = input
            child.standardOutput = status
            child.standardError = logs
            child.terminationHandler = { [weak self] ended in
                DispatchQueue.main.async { self?.exited(ended) }
            }
            diagnostic = ""
            loaded = false
            try child.run()
            process = child
            control = input.fileHandleForWriting
            observe(status.fileHandleForReading, from: child, status: true)
            observe(logs.fileHandleForReading, from: child, status: false)
            discovery = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(3), clock: .suspending)
                    guard !Task.isCancelled, self?.process === child, child.isRunning else { return }
                    let pid = child.processIdentifier
                    let port = await Task.detached { Self.listenerPort(of: pid) }.value
                    guard !Task.isCancelled, self?.process === child, child.isRunning else { return }
                    if let port { self?.checkServer(on: port); return }
                }
            }
            deadline = Task { [weak self] in
                try? await Task.sleep(for: .seconds(180), clock: .suspending)
                guard !Task.isCancelled, let self, self.process === child, self.state.isLoading else { return }
                self.fail("Loading took longer than three minutes at “\(self.state.label)”. Check the files and try again.")
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    // A build may not print its assigned port. Inspect only this child, off the main thread.
    private nonisolated static func listenerPort(of pid: Int32) -> Int? {
        guard pid > 0 else { return nil }
        let query = Process(), result = Pipe()
        query.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        query.arguments = ["-nP", "-a", "-p", String(pid), "-iTCP", "-sTCP:LISTEN", "-Fn"]
        query.standardOutput = result
        query.standardError = FileHandle.nullDevice
        do { try query.run() } catch { return nil }
        let listing = String(decoding: result.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        query.waitUntilExit()
        let lines = listing.split(separator: "\n")
        let names = lines.filter { $0.first == "n" }
        let prefix = "n127.0.0.1:"
        guard query.terminationStatus == 0, lines.first == "p\(pid)", names.count == 1,
              let name = names.first, name.hasPrefix(prefix),
              let port = Int(name.dropFirst(prefix.count)), (1...65535).contains(port) else { return nil }
        return port
    }

    private func observe(_ handle: FileHandle, from child: Process, status: Bool) {
        // Drain both pipes even during shutdown. Keep only line fragments in memory.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var pending = Data()
            while true {
                let bytes = handle.availableData
                if bytes.isEmpty { break }
                pending.append(bytes)
                while let split = pending.firstIndex(of: 10) {
                    let line = String(decoding: pending[..<split], as: UTF8.self)
                    pending.removeSubrange(...split)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.process === child, self.state.isLoading else { return }
                        self.receive(line, status: status)
                    }
                }
                if pending.count > 512 * 1024 { pending.removeAll() }
            }
        }
    }

    private func receive(_ line: String, status: Bool) {
        if status {
            let marker = "cmd_child_to_router:state:"
            guard line.hasPrefix(marker),
                  let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(marker.count).utf8)) as? [String: Any] else { return }
            if event["state"] as? String == "ready" {
                loaded = true
                state = .loading("Checking vision", nil)
            } else if let data = event["payload"] as? [String: Any], let stage = data["current"] as? String {
                let name = stage == "mmproj_model" ? "Loading vision" : "Loading model"
                state = .loading(name, data["value"] as? Double)
            }
        } else {
            if line.localizedCaseInsensitiveContains("error") || line.localizedCaseInsensitiveContains("failed") {
                diagnostic = String(line.suffix(240))
            }
            for prefix in ["listening on http://127.0.0.1:", "listening on http://localhost:"] {
                if let range = line.range(of: prefix),
                   let n = Int(line[range.upperBound...].prefix(while: { $0.isNumber })), (1...65535).contains(n) {
                    checkServer(on: n)
                }
            }
        }
    }

    private func checkServer(on port: Int) {
        guard check == nil, let child = process, child.isRunning, state.isLoading else { return }
        discovery?.cancel()
        let target = LocalEndpoint(port: port, key: key)
        check = Task { [weak self] in
            while !Task.isCancelled, let self, self.process === child, child.isRunning {
                do {
                    if try await target.verify(while: { self.process === child && child.isRunning }) {
                        guard !Task.isCancelled, self.process === child, child.isRunning else { return }
                        self.loaded = true
                        self.deadline?.cancel()
                        self.endpoint = target
                        self.state = .ready
                        return
                    }
                } catch let error as URLError where [.timedOut, .cannotConnectToHost, .networkConnectionLost].contains(error.code) {
                    // The listener can appear before the server can answer a request.
                } catch {
                    if !Task.isCancelled, self.process === child { self.fail(error.localizedDescription) }
                    return
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func fail(_ message: String) {
        stop { [weak self] in self?.state = .failed(message) }
    }

    private func exited(_ ended: Process) {
        guard process === ended else { return }
        deadline?.cancel()
        discovery?.cancel()
        check?.cancel()
        check = nil
        endpoint = nil
        control = nil
        process = nil
        key = ""
        if stopping {
            stopping = false
            state = .stopped
            let done = afterStop
            afterStop = nil
            done?()
        } else {
            state = .failed("The local server quit (\(ended.terminationStatus)). " +
                            (diagnostic.isEmpty ? "Check the selected files and reload." : diagnostic))
        }
    }

    func reload(with newPaths: ModelPaths? = nil) {
        if let newPaths { paths = newPaths; newPaths.save() }
        stop { [weak self] in self?.start() }
    }

    func stop(then done: (() -> Void)? = nil) {
        endpoint = nil
        deadline?.cancel()
        discovery?.cancel()
        check?.cancel()
        guard let child = process else { state = .stopped; done?(); return }
        afterStop = done
        guard !stopping else { return }
        stopping = true
        state = .stopping
        // Only ever signal the Process object created here. No PID or port lookup.
        if loaded {
            try? control?.write(contentsOf: Data("cmd_router_to_child:exit\n".utf8))
        } else if child.isRunning {
            child.terminate()
        }
        try? control?.close()
        control = nil
        Task {
            for _ in 0..<2 {
                try? await Task.sleep(for: .seconds(2))
                guard process === child, child.isRunning else { return }
                child.terminate()
            }
        }
    }
}
