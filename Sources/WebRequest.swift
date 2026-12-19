import Foundation
import Darwin

struct WebField: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let label: String
    var value: String
    var hidden = false
    var locked = false
}

struct WebForm: Identifiable, Sendable {
    let id = UUID()
    let action: URL
    let method: String
    var fields: [WebField]
    let button: String
}

// The preview and transport share one immutable request. A new preview always gets a new ID.
struct WebRequest: Identifiable, Sendable {
    enum Kind: Equatable { case search(String), visit, redirect, form }
    let id = UUID()
    let kind: Kind
    let url: URL
    let body: String?
    let fields: [WebField]
    var method: String { body == nil ? "GET" : "POST" }
    var host: String { url.host ?? "" }

    private init(_ kind: Kind, url: URL, body: String? = nil, fields: [WebField] = []) throws {
        self.kind = kind
        self.url = try Self.checked(url)
        self.body = body
        self.fields = fields
        guard (body?.utf8.count ?? 0) <= 32768 else { throw GlimmerError("This form is too large.") }
    }

    static func checked(_ url: URL) throws -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443, let host = url.host?.lowercased(),
              host.contains("."), host.last?.isLetter == true,
              host.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }),
              ![".local", ".localhost", ".internal", ".lan", ".home", ".arpa"].contains(where: host.hasSuffix)
        else { throw GlimmerError("Use a public https:// address without a login or custom port.") }
        parts.fragment = nil
        guard let clean = parts.url, clean.absoluteString.utf8.count <= 8192 else {
            throw GlimmerError("Invalid or oversized address.")
        }
        return clean
    }

    static func visit(_ address: String, redirect: Bool = false) throws -> Self {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text.contains(":") ? text : "https://" + text) else {
            throw GlimmerError("Check the page address.")
        }
        return try Self(redirect ? .redirect : .visit, url: url)
    }

    private static func encode(_ text: String) -> String {
        text.utf8.map { byte in
            switch byte {
            case 32: return "+"
            case 42, 45, 46, 48...57, 65...90, 95, 97...122: return String(UnicodeScalar(byte))
            default: return String(format: "%%%02X", byte)
            }
        }.joined()
    }

    static func search(_ query: String) throws -> Self {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 1024,
              let url = URL(string: "https://www.bing.com/search?format=rss&q=" + encode(text)) else {
            throw GlimmerError("Enter a short web search.")
        }
        return try Self(.search(text), url: url)
    }

    static func submit(_ form: WebForm) throws -> Self {
        let action = try checked(form.action)
        let data = form.fields.map { encode($0.name) + "=" + encode($0.value) }.joined(separator: "&")
        if form.method == "POST" {
            return try Self(.form, url: action, body: data, fields: form.fields)
        }
        guard form.method == "GET", var parts = URLComponents(url: action, resolvingAgainstBaseURL: false)
        else { throw GlimmerError("Unsupported form method.") }
        parts.percentEncodedQuery = data
        guard let url = parts.url else { throw GlimmerError("Invalid form address.") }
        return try Self(.form, url: url, fields: form.fields)
    }
}

enum WebResult: Sendable {
    case page(WebPage)
    case redirect(WebRequest)
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        completionHandler(challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
                          ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }
}

enum WebTransport {
    // Resolve only after approval. Reject local addresses even for a public-looking name.
    private static func checkDNS(_ host: String) throws {
        var head: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, nil, &head) == 0, let start = head else {
            throw GlimmerError("Couldn’t reach this site. You can still use Saved and local chat offline.")
        }
        defer { freeaddrinfo(start) }
        var node: UnsafeMutablePointer<addrinfo>? = start
        while let item = node?.pointee {
            node = item.ai_next
            let blocked = GlimmerError("Local network addresses are blocked.")
            if item.ai_family == AF_INET {
                let ip = item.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
                }
                if [0, 10, 127].contains(ip >> 24) || ip >> 24 >= 224 || ip >> 16 == 0xa9fe ||
                    ip >> 16 == 0xc0a8 || ip >> 20 == 0xac1 || ip >> 22 == 0x191 || ip >> 17 == 0x6309 {
                    throw blocked
                }
            } else if item.ai_family == AF_INET6 {
                let address = item.ai_addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                guard withUnsafeBytes(of: address, { $0[0] & 0xe0 == 0x20 }) else { throw blocked }
            } else { throw blocked }
        }
    }

    static func fetch(_ approved: WebRequest) async throws -> WebResult {
        try Task.checkCancellation()
        try checkDNS(approved.host)
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 24
        config.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: approved.url)
        request.httpMethod = approved.method
        if let body = approved.body {
            request.httpBody = Data(body.utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw GlimmerError("Invalid website response.") }
        if (300...399).contains(http.statusCode) {
            return try redirect(http, from: approved)
        }
        guard (200...299).contains(http.statusCode) else {
            throw GlimmerError("Site returned HTTP \(http.statusCode). Try a different page.")
        }
        let limit = 2_000_000
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw GlimmerError("The page exceeds the 2 MB reader limit.") }
            data.append(byte)
        }
        try Task.checkCancellation()
        if case .search(let query) = approved.kind {
            return .page(try WebPage.search(data, query: query))
        }
        if http.statusCode == 204 {
            return .page(WebPage(title: approved.host, url: approved.url, text: "The site returned no content."))
        }
        guard ["text/html","application/xhtml+xml","text/plain"].contains(http.mimeType ?? "") else {
            throw GlimmerError("The reader supports HTML and plain text pages only.")
        }
        return .page(try WebPage.read(data, url: approved.url, plain: http.mimeType == "text/plain"))
    }

    static func redirect(_ response: HTTPURLResponse, from original: WebRequest) throws -> WebResult {
        guard [301, 302, 303, 307, 308].contains(response.statusCode),
              let location = response.value(forHTTPHeaderField: "Location"),
              let target = URL(string: location, relativeTo: original.url)?.absoluteURL else {
            throw GlimmerError("The site returned an unsupported redirect.")
        }
        if original.body != nil && [307, 308].contains(response.statusCode) {
            throw GlimmerError("The site requested a second submission. The form was not resent.")
        }
        return .redirect(try .visit(target.absoluteString, redirect: true))
    }
}
