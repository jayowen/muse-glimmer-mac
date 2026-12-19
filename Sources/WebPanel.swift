import SwiftUI
import UniformTypeIdentifiers

struct WebPanel: View {
    @ObservedObject var chat: Chat
    @ObservedObject var server: LocalServer
    @ObservedObject var browser: WebBrowser
    @State private var remove: SavedPage?
    @State private var section = "Read"
    @State private var readyToApprove: UUID?
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let request = browser.pending {
                approval(request).id(request.id)
                    .task(id: request.id) {
                        // A second click on a link must not land on a new approval button.
                        try? await Task.sleep(for: .milliseconds(550))
                        if !Task.isCancelled { readyToApprove = request.id }
                    }
            } else {
                HStack {
                    Label("Web", systemImage: "globe").font(.title2.bold())
                    Spacer()
                    Toggle("Offline only", isOn: $browser.offline).toggleStyle(.switch).controlSize(.small)
                        .help("Block live requests for this session")
                    Button("Saved") { browser.show(nil) }
                    Button("Open file…") { chooseFile() }
                    Button("Done") { close() }.keyboardShortcut(.cancelAction)
                }
                HStack {
                    Button { browser.back() } label: { Image(systemName: "chevron.left") }
                        .disabled(!browser.canGoBack).help("Back without reloading")
                    if browser.offline {
                        Label("Live search and navigation are off", systemImage: "wifi.slash").foregroundStyle(.secondary)
                        Spacer()
                    } else {
                        addressBar
                    }
                }
                if let note = browser.notice {
                    Text(verbatim: note).foregroundStyle(.orange).lineLimit(3)
                }
                Divider()
                if let page = browser.page {
                    reader(page).id(page.id)
                } else { library }
                Divider()
                Label(browser.offline ? "Offline only for this session. Files and saved pages stay on this Mac." :
                        "Muse runs on this Mac. Every live request needs your approval.", systemImage: "lock")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(22).frame(width: 730, height: 570, alignment: .topLeading)
        .disabled(browser.working != nil)
        .overlay {
            if let label = browser.working {
                VStack(spacing: 16) {
                    ProgressView().controlSize(.small)
                    Text(label)
                    Button("Stop") { browser.cancel() }.keyboardShortcut(.cancelAction)
                }.padding(30).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .tint(Color.glimmerInk)
        .onAppear { addressFocused = browser.pending == nil && browser.page == nil }
        .onChange(of: browser.page?.id) { section = "Read" }
        .onChange(of: browser.notice) {
            if browser.notice?.hasPrefix("Filled ") == true { section = "Forms" }
        }
        .onDisappear { browser.cancel() }
        .alert("Remove this saved copy?", isPresented: Binding(get: { remove != nil },
                set: { if !$0 { remove = nil } }), presenting: remove) { item in
            Button("Remove", role: .destructive) { browser.delete(item) }
            Button("Cancel", role: .cancel) {}
        } message: { item in Text(verbatim: item.title) }
    }

    @ViewBuilder private var addressBar: some View {
        TextField("Search the web or enter a web address", text: $browser.address)
            .textFieldStyle(.roundedBorder).focused($addressFocused)
            .onSubmit {
                let first = browser.address.split(separator: "/").first ?? ""
                if browser.address.contains("://") || (first.contains(".") && !first.contains(" ")) {
                    browser.review { try .visit(browser.address) }
                } else { browser.review { try .search(browser.address) } }
            }
        Button("Search Bing") { browser.review { try .search(browser.address) } }
            .disabled(browser.address.isEmpty)
        Button("Open URL") { browser.review { try .visit(browser.address) } }
            .disabled(browser.address.isEmpty)
    }

    private func close() { browser.cancel(); chat.webOpen = false }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .html, UTType(filenameExtension: "md") ?? .text]
        panel.prompt = "Read offline"
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let file = panel.url { browser.localFile(file) }
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Saved on this Mac", systemImage: "bookmark").font(.headline)
                Spacer()
                TextField("Search saved text", text: $browser.filter).frame(width: 235).textFieldStyle(.roundedBorder)
            }
            if browser.saved.isEmpty {
                ContentUnavailableView("Read offline", systemImage: "doc.text.magnifyingglass",
                    description: Text("Save a page for later, or open a text, Markdown or HTML file.\nAsk Muse about it without an internet connection."))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        let matches = browser.saved.filter { $0.matches(browser.filter) }
                        if matches.isEmpty { Text("No saved page matches.").foregroundStyle(.secondary) }
                        ForEach(matches) { item in
                            HStack {
                                Button { browser.show(item.page) } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(verbatim: item.title).font(.headline).foregroundStyle(Color.glimmerInk).lineLimit(1)
                                        Text("\(item.host ?? "Local file") · \(item.saved.formatted())").foregroundStyle(.secondary)
                                    }
                                }.buttonStyle(.plain)
                                Spacer()
                                Button { remove = item } label: { Image(systemName: "trash") }.help("Remove copy")
                            }
                            Divider()
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func reader(_ page: WebPage) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: page.title).lineLimit(1).font(.headline)
                if let date = page.saved { Text("Offline copy · \(date.formatted())").foregroundStyle(.secondary) }
                else { Text(page.results ? "Bing results · Ask uses the first 6 snippets" : page.url?.host ?? "Local file")
                    .foregroundStyle(.secondary) }
            }
            Spacer()
            if !page.results && page.url != nil {
                Picker("", selection: $section) {
                    Text("Read").tag("Read")
                    Text("Links \(page.links.count)").tag("Links")
                    Text("Forms \(page.forms.count)").tag("Forms")
                }.pickerStyle(.segmented).labelsHidden().frame(width: 235)
            }
            if !page.text.isEmpty && page.saved == nil {
                Button("Save offline") { browser.save() }.help("Keep a plain text copy until you remove it")
            }
        }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if section == "Forms" {
                    if page.skipped > 0 { Text("Skipped \(page.skipped) unsupported form(s).").foregroundStyle(.secondary) }
                    if browser.forms.isEmpty { Text("No simple forms here.") }
                    ForEach($browser.forms) { $form in
                        GroupBox {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach($form.fields) { $field in
                                    if !field.hidden {
                                        HStack {
                                            Text(verbatim: field.label).lineLimit(2).frame(width: 148, alignment: .leading)
                                            TextField("", text: $field.value).textFieldStyle(.roundedBorder).disabled(field.locked)
                                        }
                                    }
                                }
                                Button("Review “\(form.button)”…") { browser.review { try .submit(form) } }.disabled(browser.offline)
                            }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                } else if page.results || section == "Links" {
                    if page.links.isEmpty { Text("No links available.") }
                    ForEach(page.links) { source in
                        if let url = source.url {
                            VStack(alignment: .leading, spacing: 4) {
                                Button { browser.review { try .visit(url.absoluteString) } } label: {
                                    Text(verbatim: source.title).font(.headline).multilineTextAlignment(.leading)
                                }.buttonStyle(.link).disabled(browser.offline)
                                Text(verbatim: url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                if !source.text.isEmpty { Text(verbatim: source.text).textSelection(.enabled) }
                            }
                            Divider()
                        }
                    }
                } else {
                    Text(verbatim: page.text.isEmpty ? "Choose Links or Forms to explore this page." : page.text)
                        .font(.body).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 10)
        }.id(section).frame(maxWidth: .infinity, maxHeight: .infinity)
        HStack {
            TextField("Ask about this page or say “Open the pricing link”", text: $browser.instruction)
                .textFieldStyle(.roundedBorder)
            Button("Ask Muse") { chat.askWeb(browser.instruction, page: page) }
                .buttonStyle(.borderedProminent).disabled(!page.results && page.text.isEmpty)
                .help("Leave blank to summarize locally")
            if !page.links.isEmpty || !page.forms.isEmpty {
                Button("Use controls") {
                    if let endpoint = server.endpoint { browser.control(using: endpoint) }
                }.disabled(browser.instruction.isEmpty).help("Choose a link, fill a field or review a form")
            }
        }.disabled(server.state != .ready || chat.busy || browser.instruction.utf8.count > 2000)
        if server.state != .ready { Text("Load the model to ask Muse or use text commands.").foregroundStyle(.secondary) }
    }

    private func approval(_ request: WebRequest) -> some View {
        let heading: String = switch request.kind {
        case .form: "Submit this form?"
        case .search: "Send this search to Bing?"
        case .visit: "Open this page?"
        case .redirect: "Follow this redirect?"
        }
        return VStack(alignment: .leading, spacing: 16) {
            Label(heading, systemImage: "hand.raised").font(.title2.bold())
            Text(verbatim: request.host).font(.title3.bold()).foregroundStyle(Color.glimmerInk)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if case .search(let query) = request.kind {
                        Text("Search terms").font(.headline)
                        Text(verbatim: query)
                    }
                    Text("Destination · \(request.method)").font(.headline)
                    Text(verbatim: request.url.absoluteString).font(.system(.body, design: .monospaced))
                    if request.kind == .form {
                        Text("Form fields · \(request.fields.count)").font(.headline)
                        ForEach(request.fields) { field in
                            Text(verbatim: "\(field.name)\(field.hidden ? " (hidden)" : "") = \(field.value)")
                        }
                        if let body = request.body {
                            Text("Exact data sent").font(.headline)
                            Text(verbatim: body).font(.system(.body, design: .monospaced))
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(.trailing, 12)
            }
            Divider()
            Text("The site will see your IP address and this request. Review the full address and data before sending.")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { browser.cancel() }.keyboardShortcut(.cancelAction)
                Button(request.kind == .form ? "Submit once" : "Allow once") { browser.approve(request.id) }
                    .buttonStyle(.borderedProminent).disabled(readyToApprove != request.id)
            }
        }
    }
}
