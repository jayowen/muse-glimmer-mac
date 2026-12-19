import Foundation

private final class LocalOnly: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 90
        config.timeoutIntervalForResource = 240
        return URLSession(configuration: config, delegate: LocalOnly(), delegateQueue: nil)
    }
}

struct Prompt: Sendable {
    let question: String
    var jpeg: Data?
    var answer: String?
}

enum ResponseEvent: Sendable {
    case context(omitted: Int, limit: Int)
    case text(String)
    case complete(limited: Bool)
}

struct LocalEndpoint: Sendable {
    let port: Int
    let key: String

    private func request(_ path: String, body: Data? = nil, authenticated: Bool = true) -> URLRequest {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/\(path)")!)
        if authenticated { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    // A port assigned during model loading can already be listening and returning 503.
    @MainActor func verify(while active: () -> Bool) async throws -> Bool {
        let session = LocalOnly.session()
        defer { session.invalidateAndCancel() }
        func probe(_ path: String, authenticated: Bool = false) async throws -> (Data, Int) {
            try Task.checkCancellation()
            guard active() else { throw CancellationError() }
            var query = request(path, authenticated: authenticated)
            query.timeoutInterval = 6
            let (data, response) = try await session.data(for: query)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let (_, health) = try await probe("health")
        if health == 503 { return false }
        guard health == 200 else { throw GlimmerError("The local server failed its health check (\(health)).") }
        let (_, denied) = try await probe("props")
        if denied == 503 { return false }
        guard denied == 401 else {
            throw GlimmerError("The server did not enforce private access. Check the llama-server build.")
        }
        let (data, status) = try await probe("props", authenticated: true)
        if status == 503 { return false }
        guard status == 200,
              let props = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let modalities = props["modalities"] as? [String: Any], modalities["vision"] as? Bool == true else {
            throw GlimmerError("Vision did not load. Check the image projector and server in Settings.")
        }
        return true
    }

    // The model template treats "none" as missing and defaults to xhigh.
    // A typed, empty part opens the user-facing channel. A bare "" is ignored.
    private func payload(_ turns: ArraySlice<Prompt>, limit: Int) throws -> Data {
        var messages = [[String: Any]]()
        for turn in turns {
            var parts = [[String: Any]]()
            if let jpeg = turn.jpeg {
                parts.append(["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + jpeg.base64EncodedString()]])
            }
            parts.append(["type": "text", "text": turn.question])
            messages.append(["role": "user", "content": parts])
            if let answer = turn.answer { messages.append(["role": "assistant", "content": answer]) }
        }
        messages.append(["role": "assistant", "content": [["type": "text", "text": ""]]])
        let body: [String: Any] = [
            "messages": messages, "stream": true, "max_tokens": limit, "temperature": 0.2,
            "reasoning_effort": "low", "reasoning_format": "deepseek",
            "continue_final_message": "content", "add_generation_prompt": false,
            "stop": ["<|eot|>", "<|eom|>", "<|start|>"]
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }

    func generate(_ turns: [Prompt], receive: @escaping @MainActor (ResponseEvent) -> Void) async throws {
        let session = LocalOnly.session()
        defer { session.invalidateAndCancel() }
        try await withTaskCancellationHandler {
            // Keep complete recent exchanges only. Count the real template and image input.
            var history = turns.suffix(16)
            let target = 768
            let route = "v1/chat/completions"
            while !history.isEmpty {
                try Task.checkCancellation()
                let body = try payload(history, limit: target)
                let (data, response) = try await session.data(for: request(route + "/input_tokens", body: body))
                guard (response as? HTTPURLResponse)?.statusCode == 200,
                      let count = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let used = count["input_tokens"] as? Int else {
                    throw Self.failure(data, fallback: "Could not measure the message. Check the server build.")
                }
                let room = LocalServer.context - used - 16
                if room < target && history.count > 1 {
                    history = history.dropFirst()
                    continue
                }
                guard room >= 64 else {
                    throw GlimmerError("That message is too large for this model. Shorten the text or crop the image.")
                }
                let limit = min(room, target)
                await receive(.context(omitted: turns.count - history.count, limit: limit))
                let final = try limit == target ? body : payload(history, limit: limit)
                try Task.checkCancellation()
                try await stream(request(route, body: final), session: session, receive: receive)
                return
            }
            throw GlimmerError("Enter a message or attach a photo.")
        } onCancel: {
            // Dropping the connection cancels the slot, including before the first token.
            session.invalidateAndCancel()
        }
    }

    private static func failure(_ data: Data, fallback: String) -> GlimmerError {
        if let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let detail = result["error"] as? [String: Any], let message = detail["message"] as? String {
            return GlimmerError(String(message.prefix(280)))
        }
        return GlimmerError(fallback)
    }

    private func stream(_ request: URLRequest, session: URLSession,
                        receive: @escaping @MainActor (ResponseEvent) -> Void) async throws {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            var data = Data()
            for try await byte in bytes { data.append(byte); if data.count >= 4096 { break } }
            throw Self.failure(data, fallback: "The local server rejected this message.")
        }
        var hasText = false
        var finish: String?
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let raw = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if raw == "[DONE]" { break }
            let data = Data(raw.utf8)
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  object["error"] == nil, let choices = object["choices"] as? [[String: Any]] else {
                throw Self.failure(data, fallback: "Unexpected reply from the local server.")
            }
            guard let choice = choices.first else { continue }
            if let delta = choice["delta"] as? [String: Any], let piece = delta["content"] as? String, !piece.isEmpty {
                hasText = hasText || !piece.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                await receive(.text(piece))
            }
            if let reason = choice["finish_reason"] as? String { finish = reason }
        }
        try Task.checkCancellation()
        guard hasText else { throw GlimmerError("The model returned no final answer. Try a shorter or more specific question.") }
        guard finish == "stop" || finish == "length" else {
            throw GlimmerError("The answer was interrupted. Try sending it again.")
        }
        await receive(.complete(limited: finish == "length"))
    }
}
