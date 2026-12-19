import AppKit

@main
struct LocalSmoke {
    @MainActor static func wait(_ seconds: Double = 45, until predicate: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !predicate() {
            if Date() > deadline { throw GlimmerError("Timeout") }
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    @MainActor static func main() async {
        signal(SIGPIPE, SIG_IGN)
        setbuf(stdout, nil)
        var defaults = ModelPaths()
        defaults.server = URL(fileURLWithPath: "../llama.cpp/build/bin/llama-server").standardizedFileURL.path
        let server = LocalServer(paths: defaults)
        let chat = Chat(server: server)
        let status = server.$state.removeDuplicates().sink { print("State", $0) }
        var failed = false
        do {
            var paths = defaults
            paths.projector = "/missing-projector-for-smoke-test.gguf"
            let invalid = LocalServer(paths: paths)
            invalid.start()
            guard invalid.state.error != nil, invalid.processID == nil else { throw GlimmerError("Failed to reject missing file") }
            server.start()
            try await wait(100) { !server.state.isLoading }
            guard let endpoint = server.endpoint, let pid = server.processID else { throw GlimmerError("Failed loading") }
            print("Child",pid,"port",endpoint.port)
            if CommandLine.arguments.contains("--parent-exit") { exit(0) }
            let sockets = Process(), results = Pipe()
            sockets.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            sockets.arguments = ["-nP", "-a", "-p", String(pid), "-iTCP", "-sTCP:LISTEN"]
            sockets.standardOutput = results
            try sockets.run()
            let listing = String(decoding: results.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            print(listing)
            guard listing.contains("127.0.0.1:\(endpoint.port)"), listing.components(separatedBy: "(LISTEN)").count == 2 else {
                throw GlimmerError("Unexpected listener")
            }

            @MainActor func ask(_ q: String, expected: [String]) async throws {
                let start = Date()
                chat.draft = q
                chat.send()
                var streamed = false
                try await wait {
                    if chat.current.exchanges.last?.phase == .streaming { streamed = true }
                    return !chat.busy
                }
                guard let turn = chat.current.exchanges.last else { throw GlimmerError("Send failed") }
                print(String(format: "%.2fs", -start.timeIntervalSinceNow), turn.phase, "stream observed",streamed, turn.answer.prefix(420))
                guard turn.phase == .answered, expected.contains(where: { turn.answer.localizedCaseInsensitiveContains($0) }) else {
                    throw GlimmerError("Unexpected answer")
                }
            }
            try await ask("What is 27 plus 15? Answer with only the number.", expected: ["42"])
            try await ask("Now double that result. Reply with the number only.", expected: ["84"])
            chat.newChat()
            chat.attach(file: URL(fileURLWithPath: "../llama.cpp/ui/apps/chat/tests/stories/fixtures/assets/1.jpg"))
            try await wait { !chat.preparing }
            guard chat.current.attachment != nil else { throw GlimmerError(chat.notice ?? "Missing image") }
            try await ask("Describe this photo in one sentence.", expected: ["fjord","water","mountain","valley","river","lake"])
            try await ask("What color is the sky in that photo?", expected: ["blue"])
            chat.newChat()
            chat.draft = "Write a long story of at least 500 words about a sailor."
            chat.send()
            try await wait { (chat.current.exchanges.last?.answer.count ?? 0) >= 24 || !chat.busy }
            guard chat.busy else { throw GlimmerError("Stream not observed") }
            chat.stop()
            let partial = chat.current.exchanges.last?.answer
            try await Task.sleep(for: .milliseconds(350))
            guard !chat.busy, chat.current.exchanges.last?.phase == .cancelled, chat.current.exchanges.last?.answer == partial else {
                throw GlimmerError("Cancel failed")
            }
            print("Cancelled during stream after", partial?.count ?? 0, "characters")
            try await ask("Reply with just the word SUNSHINE.", expected:["sunshine"])
            chat.newChat()
            chat.draft = String(repeating: "hello ", count: 5000)
            chat.send()
            try await wait { !chat.busy }
            guard case .failed(let problem) = chat.current.exchanges.last?.phase, problem.contains("too large") else { throw GlimmerError("Missing input limit") }
            print(problem)
            try await checkWeb(chat, endpoint: endpoint)
        } catch {
            failed = true
            print("FAIL:",error.localizedDescription)
        }
        server.stop()
        do { try await wait(9) { server.processID == nil } } catch { print("Exit timeout"); failed = true }
        status.cancel()
        print(failed ? "FAILED" : "PASS")
        exit(failed ? 1 : 0)
    }
}
