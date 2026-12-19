import Foundation
import libxml2

struct WebSource: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let url: URL?
    let text: String
}

struct WebPage: Identifiable, Sendable {
    let id = UUID()
    let title: String
    var url: URL?
    var text = ""
    var links = [WebSource]()
    var forms = [WebForm]()
    var skipped = 0
    var results = false
    var saved: Date?

    func sources(for question: String) -> [WebSource] {
        if results { return Array(links.prefix(6)) }
        // Use nearby passages for long articles, keeping room for the model's reply.
        let words = Set(question.lowercased().split { !$0.isLetter && !$0.isNumber }
            .filter { $0.count >= 4 }.map(String.init))
        var chunks = [String]()
        var rest = text[...]
        while !rest.isEmpty {
            let slice = rest.prefix(1000)
            chunks.append(String(slice))
            rest = rest[slice.endIndex...]
        }
        if chunks.count > 5 {
            let scores: [(Int, Int)] = chunks.enumerated().map { i, chunk in
                (i, words.filter { chunk.localizedCaseInsensitiveContains($0) }.count)
            }
            let ranked = scores.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
            chunks = ranked.prefix(5).map { $0.0 }.sorted().map { chunks[$0] }
        }
        return [WebSource(title: title, url: url, text: chunks.joined(separator: "\n"))]
    }

    static func search(_ data: Data, query: String) throws -> WebPage {
        let feed = SearchFeed()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = feed
        guard parser.parse(), !feed.items.isEmpty else {
            throw GlimmerError("Bing returned no readable results. Try a different search or open a page directly.")
        }
        return WebPage(title: query, links: feed.items, results: true)
    }

    static func read(_ data: Data, url: URL?, plain: Bool = false, filename: String? = nil) throws -> WebPage {
        let fallback = filename ?? url?.host ?? "Local page"
        guard !data.isEmpty, data.count <= 2_000_000 else { throw GlimmerError("Choose a nonempty page under 2 MB.") }
        if plain {
            return WebPage(title: fallback, url: url, text: String(String(decoding: data, as: UTF8.self).prefix(100000)))
        }
        // Parse inert data. No web view, script execution, CSS, linked resources, or page-driven navigation.
        let flags = HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue
        guard let doc = data.withUnsafeBytes({ bytes in
            htmlReadMemory(bytes.bindMemory(to: CChar.self).baseAddress, Int32(data.count), nil, "UTF-8", Int32(flags))
        }) else { throw GlimmerError("Couldn’t read this HTML page.") }
        defer { xmlFreeDoc(doc) }
        guard let root = xmlDocGetRootElement(doc) else { throw GlimmerError("This page is empty.") }
        var title = fallback
        var lines = [String](), line = "", links = [WebSource](), forms = [WebForm]()
        var skipped = 0, count = 0, length = 0
        var seen = Set<URL>()
        func flush() {
            if !line.isEmpty { lines.append(line); line = "" }
        }
        func walk(_ node: HTMLNode, depth: Int) {
            guard depth < 96, count < 40000 else { return }
            count += 1
            if node.pointee.type == XML_TEXT_NODE {
                if length < 100000, let raw = node.pointee.content {
                    let piece = String(String(cString: raw).cleanWebText.prefix(100000 - length))
                    if !piece.isEmpty {
                        if !line.isEmpty { line += " " }
                        line += piece
                        length += piece.count
                    }
                }
                return
            }
            guard node.pointee.type == XML_ELEMENT_NODE else { return }
            let tag = node.tag
            if ["script","style","template","iframe","object","svg","noscript","textarea","select","button"].contains(tag)
                || node.attr("hidden") != nil || node.attr("aria-hidden") == "true" { return }
            if tag == "title" { title = String(node.words.prefix(180)); return }
            if tag == "form" {
                if let url, forms.count < 8, let form = node.form(base: url) { forms.append(form) }
                else { skipped += 1 }
                return
            }
            if tag == "a", links.count < 150, let url, let href = node.attr("href"),
               !href.isEmpty, !href.hasPrefix("#"), let resolved = URL(string: href, relativeTo: url)?.absoluteURL,
               let target = try? WebRequest.checked(resolved), target != url, seen.insert(target).inserted {
                let label = String(node.words.prefix(160))
                links.append(WebSource(title: label.isEmpty ? target.host ?? "Link" : label, url: target, text: ""))
            }
            let block = ["p","li","div","section","br","hr","tr","h1","h2","h3","h4","h5","h6","article"].contains(tag)
            if block { flush() }
            var child = node.pointee.children
            while let next = child {
                walk(next, depth: depth + 1)
                child = next.pointee.next
            }
            if block { flush() }
        }
        walk(root, depth: 0)
        flush()
        guard !lines.isEmpty || !forms.isEmpty || !links.isEmpty else {
            throw GlimmerError("No readable content. This site may need scripts or sign-in.")
        }
        return WebPage(title: title.isEmpty ? fallback : title, url: url, text: lines.joined(separator: "\n"),
                       links: links, forms: forms, skipped: skipped)
    }
}

private extension String {
    var cleanWebText: String { split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}

private typealias HTMLNode = UnsafeMutablePointer<xmlNode>

private extension UnsafeMutablePointer where Pointee == xmlNode {
    var tag: String { String(cString: pointee.name).lowercased() }
    func attr(_ key: String) -> String? {
        guard let raw = xmlGetProp(self, key) else { return nil }
        defer { xmlFree(raw) }
        return String(cString: raw)
    }
    var words: String {
        guard let raw = xmlNodeGetContent(self) else { return "" }
        defer { xmlFree(raw) }
        return String(cString: raw).cleanWebText
    }

    // Fail closed for forms we cannot reproduce faithfully, including submit overrides.
    func form(base: URL) -> WebForm? {
        let method = (attr("method") ?? "GET").uppercased()
        let action = attr("action") ?? ""
        guard ["GET","POST"].contains(method),
              (attr("enctype") ?? "application/x-www-form-urlencoded").lowercased() == "application/x-www-form-urlencoded",
              let target = URL(string: action, relativeTo: base)?.absoluteURL,
              let url = try? WebRequest.checked(target), url.host == base.host else { return nil }
        var fields = [WebField](), button: String?, valid = true
        var submit: WebField?
        func collect(_ node: HTMLNode) {
            guard valid, node.pointee.type == XML_ELEMENT_NODE, node.attr("disabled") == nil else { return }
            let tag = node.tag
            if ["input","textarea","button","select"].contains(tag) {
                let type = (node.attr("type") ?? (tag == "button" ? "submit" : "text")).lowercased()
                let name = node.attr("name") ?? ""
                let value = node.attr("value") ?? ""
                guard node.attr("form") == nil, node.attr("formaction") == nil, node.attr("formmethod") == nil,
                      node.attr("formenctype") == nil, tag != "select", name.count <= 180, value.utf8.count <= 8192
                else { valid = false; return }
                if ["reset","button"].contains(type) { return }
                if type == "submit" {
                    guard button == nil else { valid = false; return }
                    button = tag == "button" ? node.words : value
                    if !name.isEmpty { submit = WebField(name: name, label: name, value: value, locked: true) }
                    return
                }
                guard ["text","search","email","number","url","tel","hidden"].contains(type), fields.count < 24
                else { valid = false; return }
                if name.isEmpty { return }
                let label = node.attr("aria-label") ?? node.attr("placeholder") ?? name
                fields.append(WebField(name: name, label: String(label.prefix(120)), value: tag == "textarea" ? node.words : value,
                                       hidden: type == "hidden", locked: type == "hidden" || node.attr("readonly") != nil))
                return
            }
            var child = node.pointee.children
            while let next = child { collect(next); child = next.pointee.next }
        }
        collect(self)
        guard valid, button != nil || !fields.isEmpty else { return nil }
        if let submit { fields.append(submit) }
        return WebForm(action: url, method: method, fields: fields, button: String((button?.isEmpty == false ? button! : "Submit").prefix(100)))
    }
}

private final class SearchFeed: NSObject, XMLParserDelegate {
    var items = [WebSource]()
    private var entry: [String:String]?
    private var key = ""
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String : String]) {
        if elementName == "item" { entry = [:] }
        key = elementName
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if ["title","description","link"].contains(key) { entry?[key, default: ""] += string }
    }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        self.parser(parser, foundCharacters: String(decoding: CDATABlock, as: UTF8.self))
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard elementName == "item", let row = entry else { return }
        entry = nil
        guard items.count < 10, let title = row["title"], let link = row["link"],
              let raw = URL(string: link.cleanWebText), let url = try? WebRequest.checked(raw) else { return }
        items.append(WebSource(title: String(title.cleanWebText.prefix(160)), url: url,
                               text: String((row["description"] ?? "").cleanWebText.prefix(520))))
    }
}
