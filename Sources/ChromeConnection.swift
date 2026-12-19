import Foundation
import CoreFoundation

// A local message port only. No HTTP listener, log file, browser credentials or model key.
private enum Channel {
    static let folder = URL.applicationSupportDirectory.appending(path: "com.jayowen.MuseGlimmerMac")
    static var name: CFString? {
        guard let text = try? String(contentsOf: folder.appending(path: "BridgeID"), encoding: .utf8),
              let uuid = UUID(uuidString: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return ("com.jayowen.muse." + uuid.uuidString) as CFString
    }
    static let maxBytes = 320_000
    static func reply(_ values: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: values)) ?? Data("{}".utf8)
    }
}

#if CHROME_HOST
@main
struct ChromeHost {
    static func read(_ count: Int) throws -> Data {
        var data = Data()
        while data.count < count {
            guard let next = try FileHandle.standardInput.read(upToCount: count - data.count), !next.isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            data.append(next)
        }
        return data
    }

    static func exchange(_ port: CFMessagePort, _ data: Data) throws -> Data {
        var result: Unmanaged<CFData>?
        guard CFMessagePortSendRequest(port, 0, data as CFData, 2, 5, CFRunLoopMode.defaultMode.rawValue, &result) == 0,
              let response = result?.takeRetainedValue() else { throw CocoaError(.fileReadUnknown) }
        return response as Data
    }

    static func handle() throws -> Data {
        guard CommandLine.arguments.dropFirst().first == "chrome-extension://agjangiacjcajalllmanpdefnlkfocjp/" else {
            throw CocoaError(.fileReadNoPermission)
        }
        let size = try read(4).withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
        guard size > 0, size <= Channel.maxBytes else { throw CocoaError(.fileReadTooLarge) }
        let data = try read(Int(size))
        guard let name = Channel.name, let port = CFMessagePortCreateRemote(nil, name) else {
            return Channel.reply(["error": "Open the updated Muse Glimmer app and try again."])
        }
        var response = try exchange(port, data)
        for _ in 0..<480 {
            guard let object = try JSONSerialization.jsonObject(with: response) as? [String: Any],
                  let id = object["waiting"] as? String else { return response }
            Thread.sleep(forTimeInterval: 0.25)
            response = try exchange(port, Channel.reply(["op":"poll", "id":id]))
        }
        return Channel.reply(["error":"Check the reply in the Mac app."])
    }

    static func main() {
        let data = (try? handle()) ?? Channel.reply(["error":"Couldn’t connect. Check the Mac app."])
        var count = UInt32(data.count).littleEndian
        var frame = withUnsafeBytes(of: &count) { Data($0) }
        frame.append(data)
        try? FileHandle.standardOutput.write(contentsOf: frame)
    }
}
#else
@MainActor
final class ChromeConnection {
    private var port: CFMessagePort?
    private weak var chat: Chat?
    private var pending: (key: UUID, turn: UUID, started: Date)?

    func start(_ chat: Chat) {
        guard port == nil, let name = Channel.name else { return }
        self.chat = chat
        var context = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        guard let local = CFMessagePortCreateLocal(nil, name, { _, _, data, info in
            guard let data, let info else { return nil }
            let bridge = Unmanaged<ChromeConnection>.fromOpaque(info).takeUnretainedValue()
            return MainActor.assumeIsolated {
                Unmanaged.passRetained(bridge.handle(data as Data) as CFData)
            }
        }, &context, nil), let source = CFMessagePortCreateRunLoopSource(nil, local, 0) else { return }
        port = local
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    func stop() {
        if let port { CFMessagePortInvalidate(port) }
        port = nil
        pending = nil
    }

    private func handle(_ data: Data) -> Data {
        func error(_ text: String) -> Data { Channel.reply(["error": text]) }
        guard let chat, data.count <= Channel.maxBytes,
              let request = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let op = request["op"] else { return error("Invalid Chrome request.") }
        switch op {
        case "status":
            return Channel.reply(["offline": chat.browser.offline, "ready": chat.server.state == .ready && !chat.busy])
        case "ask":
            guard chat.server.state == .ready, !chat.busy, !chat.preparing, !chat.settings,
                  !chat.webOpen, chat.preview == nil else { return error("Close any panels and wait for Ready in Muse Glimmer.") }
            guard let text = request["text"], !text.isEmpty, text.utf8.count <= 250000,
                  let title = request["title"], title.count <= 400, let question = request["question"],
                  !question.isEmpty, question.utf8.count <= 4000 else { return error("Choose a shorter question or selection.") }
            // Never combine a tab request with another chat's private history.
            chat.newChat()
            chat.askWeb(question, page: WebPage(title: "Chrome · " + title, text: text))
            guard let turn = chat.current.exchanges.last else { return error("Couldn’t start a reply.") }
            let key = UUID()
            pending = (key, turn.id, Date())
            return Channel.reply(["waiting": key.uuidString])
        case "poll":
            guard let job = pending, request["id"] == job.key.uuidString, -job.started.timeIntervalSinceNow < 130,
                  let turn = chat.chats.lazy.compactMap({ $0.exchanges.first { $0.id == job.turn } }).first
            else { return error("Check the reply in the Mac app.") }
            switch turn.phase {
            case .waiting, .streaming: return Channel.reply(["waiting": job.key.uuidString])
            case .answered, .limited:
                pending = nil
                return Channel.reply(["answer": turn.answer, "limited": turn.phase == .limited])
            case .failed(let reason): return error(reason)
            case .cancelled: return error("Stopped in Muse Glimmer.")
            }
        default: return error("Unsupported Chrome request.")
        }
    }
}
#endif
