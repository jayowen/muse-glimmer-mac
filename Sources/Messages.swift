import SwiftUI

struct Composer: View {
    @ObservedObject var chat: Chat
    @ObservedObject var server: LocalServer
    @State private var targeted = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(spacing: 10) {
            if let warning = chat.notice {
                HStack {
                    Text(warning).foregroundStyle(.orange)
                    Spacer()
                    Button("Dismiss") { chat.notice = nil }.buttonStyle(.link)
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                if let item = chat.current.attachment {
                    HStack {
                        Button { chat.preview = item } label: {
                            Image(nsImage: item.image).resizable().scaledToFill()
                                .frame(width: 48, height: 42).clipShape(RoundedRectangle(cornerRadius: 7))
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                        }.buttonStyle(.plain).help("Preview photo")
                        Button { chat.removeImage() } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.buttonStyle(.plain).help("Remove photo")
                    }
                    .padding(.trailing, 10)
                    .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                }
                MessageEditor(text: Binding(get: { chat.draft }, set: { chat.draft = $0 }),
                              focusID: chat.focus, send: chat.send, stop: chat.stop,
                              pasteImage: { chat.attach(paste: $0) })
                    .frame(maxWidth: .infinity).padding(.horizontal, 4)
                HStack(spacing: 12) {
                    Button { chat.chooseImage() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "paperclip").font(.system(size: 15))
                            Text(chat.preparing ? "Preparing…" : chat.current.attachment == nil ? "Attach image" : "Replace image")
                                .font(.system(size: 12, weight: .medium))
                        }.foregroundStyle(.secondary).padding(.leading, 3)
                    }
                    .buttonStyle(.plain).disabled(chat.preparing).help("Attach image (⇧⌘I)")
                    Button { chat.webOpen = true } label: {
                        Label("Web", systemImage: "globe").font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.plain).foregroundStyle(Color.glimmerInk)
                    .disabled(chat.busy || chat.preparing).help("Search, browse or read saved pages (⇧⌘B)")
                    Spacer()
                    if chat.busy {
                        Text("Esc to stop").font(.caption).foregroundStyle(.secondary)
                        Button { chat.stop() } label: {
                            Image(systemName: "stop.fill").font(.system(size: 13))
                                .foregroundStyle(.white).frame(width: 32, height: 32)
                                .background(Color.iris, in: Circle())
                        }.buttonStyle(.plain).accessibilityLabel("Stop response").help("Stop response")
                    } else {
                        Button { chat.send() } label: {
                            Image(systemName: "arrow.up").font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white).frame(width: 32, height: 32)
                                .background(chat.canSend ? Color.iris : Color.secondary.opacity(0.38), in: Circle())
                        }.buttonStyle(.plain).disabled(!chat.canSend)
                            .accessibilityLabel("Send").help("Send (Return)")
                    }
                }
            }
            .padding(.top, 17).padding(.horizontal, 14).padding(.bottom, 12)
            .background(scheme == .dark ? Color(white: 0.16) : .white, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(
                targeted ? Color.iris : Color.primary.opacity(0.15), lineWidth: targeted ? 2 : 1))
            .shadow(color: .black.opacity(0.055), radius: 12, y: 4)
            .dropDestination(for: URL.self) { files, _ in
                guard files.count == 1, let file = files.first, file.isFileURL else {
                    chat.notice = "Drop one local image at a time."
                    return false
                }
                chat.attach(file: file)
                return true
            } isTargeted: { targeted = $0 }
            HStack(spacing: 5) {
                Image(systemName: "lock")
                Text("On this Mac  ·  Chats clear when you quit")
                Spacer()
                Text("Shift + Return for a new line")
            }.font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 6)
        }
    }
}

struct Transcript: View {
    @ObservedObject var chat: Chat
    @ObservedObject var server: LocalServer
    @State private var following = true
    @State private var userScrolling = false
    @State private var nearEnd = true

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 26) {
                    ForEach(chat.current.exchanges) { item in
                        ExchangeRow(turn: item, isLast: chat.current.exchanges.last?.id == item.id,
                                    retryEnabled: !chat.busy && server.state == .ready,
                                    editEnabled: !chat.busy && chat.draft.isEmpty && chat.current.attachment == nil && !chat.preparing,
                                    preview: { chat.preview = $0 }, retry: chat.retry, edit: chat.reuseLast,
                                    open: { url in
                                        chat.browser.review { try .visit(url.absoluteString) }
                                        chat.webOpen = true
                                    })
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.top, 22).frame(maxWidth: 780).padding(.horizontal, 32)
                .frame(maxWidth: .infinity)
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height - geometry.visibleRect.maxY < 36
            } action: { _, bottom in
                nearEnd = bottom
                if userScrolling || bottom { following = bottom }
            }
            .onScrollPhaseChange { _, phase in
                userScrolling = phase == .interacting || phase == .decelerating
                if userScrolling { following = nearEnd }
            }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: chat.current.exchanges.last?.id) {
                following = true
                proxy.scrollTo("end", anchor: .bottom)
            }
            .onChange(of: chat.current.exchanges.last?.answer) {
                if following { proxy.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: chat.busy) {
                if following { proxy.scrollTo("end", anchor: .bottom) }
            }
            .overlay(alignment: .bottom) {
                if !following && !nearEnd {
                    Button {
                        following = true
                        proxy.scrollTo("end", anchor: .bottom)
                    } label: {
                        Image(systemName: "arrow.down").frame(width: 32, height: 32).background(.regularMaterial, in: Circle())
                    }.buttonStyle(.plain).help("Jump to latest").padding(.bottom, 8)
                }
            }
        }
    }
}

private struct ExchangeRow: View {
    let turn: Exchange
    let isLast, retryEnabled, editEnabled: Bool
    let preview: (Attachment) -> Void
    let retry, edit: () -> Void
    let open: (URL) -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .trailing, spacing: 9) {
                if let item = turn.attachment {
                    Button { preview(item) } label: {
                        Image(nsImage: item.image).resizable().scaledToFit()
                            .frame(maxWidth: 230, maxHeight: 160, alignment: .trailing)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain).accessibilityLabel(item.name)
                }
                Text(verbatim: turn.question).textSelection(.enabled).font(.system(size: 15)).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 15).padding(.vertical, 11)
                    .background(Color.iris.opacity(0.115), in: RoundedRectangle(cornerRadius: 16))
            }.padding(.leading, 54).frame(maxWidth: .infinity, alignment: .trailing)
            HStack(alignment: .top, spacing: 9) {
                AppMark(size: 32)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Muse Glimmer").font(.system(size: 13, weight: .semibold)).padding(.top, 7)
                    if turn.omitted > 0 {
                        Label("Older messages left out to fit this reply.", systemImage: "info.circle")
                            .foregroundStyle(.secondary).font(.caption)
                    }
                    if !turn.answer.isEmpty {
                        MarkdownReply(source: turn.answer).equatable()
                    }
                    feedback
                    if !turn.sources.isEmpty {
                        Text("Sources").font(.caption.bold()).foregroundStyle(.secondary)
                        ForEach(Array(turn.sources.enumerated()), id: \.element.id) { i, source in
                            let label = "[\(i + 1)] \(source.title)"
                            if let url = source.url {
                                Button { open(url) } label: { Text(verbatim: label).lineLimit(1) }
                                    .buttonStyle(.link).help(url.absoluteString).disabled(!retryEnabled)
                            } else {
                                Text(verbatim: label + " · Offline").foregroundStyle(.secondary)
                            }
                        }
                    }
                    if turn.phase != .waiting && turn.phase != .streaming {
                        HStack(spacing: 16) {
                            if !turn.answer.isEmpty {
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(turn.answer, forType: .string)
                                    copied = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
                                } label: { Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") }
                            }
                            if isLast {
                                Button(action: retry) { Label("Retry", systemImage: "arrow.clockwise") }.disabled(!retryEnabled)
                                Button(action: edit) { Label("Reuse question", systemImage: "pencil") }.disabled(!editEnabled)
                            }
                        }.font(.system(size: 12)).foregroundStyle(.secondary).buttonStyle(.plain).padding(.top, 4)
                    }
                }
            }
        }
    }

    @ViewBuilder private var feedback: some View {
        switch turn.phase {
        case .waiting:
            HStack {
                ProgressView().controlSize(.small)
                Text(turn.attachment == nil ? "Preparing a reply…" : "Reading your image…").foregroundStyle(.secondary)
            }
        case .cancelled:
            Text("Stopped").font(.callout).foregroundStyle(.secondary)
        case .limited:
            Text("Reply reached its limit (\(turn.limit) tokens). Ask me to continue.").font(.callout).foregroundStyle(.secondary)
        case .failed(let error):
            Text(error).foregroundStyle(.orange).textSelection(.enabled)
        default: EmptyView()
        }
    }
}
