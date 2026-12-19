import Foundation

extension LocalSmoke {
    @MainActor static func checkWeb(_ chat: Chat, endpoint: LocalEndpoint) async throws {
        let data = Data("""
        <html><head><title>Sample coffee</title><meta http-equiv="refresh" content="0;url=/oops"></head>
        <body><script>fetch('/tracking')</script><img src="/tracker">
        <p>On Monday we sold 37 cups of coffee.</p><a href="/prices">Pricing</a>
        <form action="/signup" method="post"><input type="hidden" name="id" value="1&amp;2">
        <input name="name" placeholder="Name"><button>Join</button></form>
        <form action="https://other.example/"><input name="q"></form>
        <form><input type="password" name="secret"></form></body></html>
        """.utf8)
        let url = URL(string: "https://coffee.example/menu?private=remove")!
        let page = try WebPage.read(data, url: url)
        precondition(page.forms.count == 1 && page.skipped == 2 && page.links.count == 1)
        precondition(!page.text.contains("tracking") && !page.text.contains("1&2"))
        for target in ["http://example.com","file:///tmp/example","https://127.0.0.1:8080",
                       "https://[::1]","https://user:pass@example.com","https://machine.local","https://localhost"] {
            precondition((try? WebRequest.visit(target)) == nil)
        }
        var sent = [WebRequest]()
        let path = URL(fileURLWithPath: "build/qa/\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: path) }
        let browser = WebBrowser(file: path) { request in
            sent.append(request)
            if case .search = request.kind {
                let rss = "<rss><channel><item><title>Coffee</title><link>https://coffee.example/</link><description>Cups</description></item></channel></rss>"
                return .page(try WebPage.search(Data(rss.utf8), query: "a+b"))
            }
            if request.kind == .form {
                let response = HTTPURLResponse(url: request.url, statusCode: 303, httpVersion: nil,
                                               headerFields: ["Location": "/thanks"])!
                return try WebTransport.redirect(response, from: request)
            }
            return .page(page)
        }
        browser.review { try .search("a+b") }
        let cancelled = browser.pending!.id
        browser.cancel()
        browser.review { try .search("a+b") }
        let approved = browser.pending!.id
        browser.approve(cancelled)
        precondition(sent.isEmpty && browser.pending?.id == approved)
        browser.approve(approved)
        browser.approve(approved)
        try await wait { browser.working == nil }
        precondition(sent.count == 1 && sent[0].url.absoluteString.hasSuffix("q=a%2Bb"))
        precondition(browser.page?.links.first?.title == "Coffee")
        browser.review { try .visit("https://coffee.example/") }
        browser.approve(browser.pending!.id)
        try await wait { browser.working == nil }
        browser.instruction = "Fill the Name field with Alex"
        browser.control(using: endpoint)
        try await wait { browser.working == nil }
        guard browser.forms.first?.fields.last?.value == "Alex" else {
            throw GlimmerError(browser.notice ?? "Name control failed")
        }
        browser.instruction = "Open the Pricing link"
        browser.control(using: endpoint)
        try await wait { browser.working == nil }
        guard browser.pending?.url.path == "/prices", sent.count == 2 else { throw GlimmerError("Link control failed") }
        browser.cancel()
        browser.review { try .submit(browser.forms[0]) }
        let stale = browser.pending!.id
        browser.cancel()
        browser.forms[0].fields[1].value = "A + B"
        browser.review { try .submit(browser.forms[0]) }
        let form = browser.pending!
        browser.approve(stale)
        precondition(sent.count == 2 && form.body == "id=1%262&name=A+%2B+B")
        browser.forms[0].fields[1].value = "Changed"
        browser.approve(form.id)
        try await wait { browser.working == nil }
        precondition(sent.count == 3 && sent.last?.body == form.body && browser.pending?.kind == .redirect)
        browser.cancel()
        let replay = HTTPURLResponse(url: form.url, statusCode: 307, httpVersion: nil, headerFields: ["Location": "/again"])!
        precondition((try? WebTransport.redirect(replay, from: form)) == nil)
        let get = try WebRequest.submit(WebForm(action: url, method: "GET", fields: form.fields, button: "Go"))
        precondition(get.body == nil && get.url.query == form.body)
        browser.save()
        let restored = WebBrowser(file: path) { _ in fatalError("Offline request") }
        restored.review { try .visit("https://coffee.example/") }
        let prior = restored.pending!.id
        restored.offline = true
        restored.approve(prior)
        restored.review { try .search("private notes") }
        precondition(restored.pending == nil && restored.working == nil)
        let local = try WebPage.read(data, url: nil, filename: "Local article.html")
        precondition(local.links.isEmpty && local.forms.isEmpty && local.text.contains("37 cups"))
        guard let copy = restored.saved.first, copy.matches("37 cups") else { throw GlimmerError("Offline search failed") }
        let disk = try String(contentsOf: path, encoding: .utf8)
        precondition(!disk.contains("private=remove") && !disk.contains("Changed") && !disk.contains("signup"))
        restored.show(copy.page)
        chat.newChat()
        chat.askWeb("How many cups sold on Monday? Answer with the number.", page: copy.page)
        try await wait { !chat.busy }
        guard let answer = chat.current.exchanges.last, answer.answer.contains("37"), answer.sources.count == 1 else {
            throw GlimmerError("Could not answer from saved text")
        }
        restored.delete(copy)
        precondition(restored.saved.isEmpty && sent.count == 3)
        print("PASS web approval, cancel, replay, GET/POST, redirects, model fill/link, offline save, search and answer",answer.answer.prefix(80))
    }
}
