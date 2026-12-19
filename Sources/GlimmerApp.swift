import SwiftUI

@main
@MainActor
struct GlimmerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var chat = Chat(server: LocalServer())

    var body: some Scene {
        Window("Muse Glimmer", id: "chat") {
            Workspace(chat: chat, server: chat.server)
                .frame(minWidth: 770, minHeight: 550)
                .onAppear {
                    delegate.chat = chat
                    delegate.chrome.start(chat)
                    if chat.server.state == .stopped { chat.server.start() }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1030, height: 720)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { chat.settings = true }.keyboardShortcut(",").disabled(chat.webOpen)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Chat") { chat.newChat() }
                    .keyboardShortcut("n")
                    .disabled(chat.busy || chat.preparing || chat.settings || chat.webOpen)
                Button("Attach Image…") { chat.chooseImage() }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                    .disabled(chat.preparing || chat.settings || chat.webOpen)
                Button("Web and Saved Pages…") { chat.webOpen = true }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                    .disabled(chat.busy || chat.preparing || chat.settings || chat.webOpen)
                Button("Stop Response") { chat.stop() }
                    .keyboardShortcut(".")
                    .disabled(!chat.busy)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var chat: Chat?
    let chrome = ChromeConnection()
    func applicationWillFinishLaunching(_ notification: Notification) {
        // A child can close its input before we send the shutdown command.
        signal(SIGPIPE, SIG_IGN)
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        chrome.stop()
        guard let chat, chat.server.processID != nil else { return .terminateNow }
        chat.stop()
        chat.server.stop { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

extension Color {
    static let iris = Color(red: 0.36, green: 0.33, blue: 0.86)
    static let glimmerInk = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ?
            NSColor(srgbRed: 0.72, green: 0.72, blue: 1, alpha: 1) :
            NSColor(srgbRed: 0.30, green: 0.26, blue: 0.76, alpha: 1)
    })
}

struct AppMark: View {
    let size: CGFloat
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable().interpolation(.high).frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct Workspace: View {
    @ObservedObject var chat: Chat
    @ObservedObject var server: LocalServer
    @State private var sidebar = true
    @State private var removing: UUID?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            if sidebar {
                navigation.frame(width: 222)
                    .background(.regularMaterial)
                    .background(Color.iris.opacity(scheme == .dark ? 0.09 : 0.05))
                Divider()
            }
            VStack(spacing: 0) {
                header
                if let message = server.state.error {
                    LoadError(message: message, settings: { chat.settings = true }, retry: { server.start() })
                } else if server.state == .stopped {
                    HStack {
                        Text("Load the model to send messages.")
                        Button("Load model") { server.start() }
                    }.padding(10)
                }
                if chat.current.exchanges.isEmpty {
                    welcome
                } else {
                    Transcript(chat: chat, server: server).id(chat.current.id)
                }
                Composer(chat: chat, server: server)
                    .frame(maxWidth: 830)
                    .padding(.horizontal, 28).padding(.bottom, 16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(scheme == .dark ? Color(white: 0.115) : Color(white: 0.995))
        }
        .ignoresSafeArea(.container, edges: .top)
        .tint(.glimmerInk)
        .sheet(isPresented: $chat.webOpen, onDismiss: { chat.browser.cancel() }) {
            WebPanel(chat: chat, server: server, browser: chat.browser)
        }
        .sheet(isPresented: $chat.settings) {
            ModelSettings(chat: chat, server: server, paths: server.paths)
        }
        .sheet(item: $chat.preview) { item in
            VStack(spacing: 16) {
                Image(nsImage: item.image).resizable().scaledToFit().frame(maxWidth: 620, maxHeight: 430)
                HStack {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Done") { chat.preview = nil }.keyboardShortcut(.defaultAction)
                }
            }.padding(22).frame(width: 664)
        }
        .alert("Delete this chat?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { id in
            Button("Delete", role: .destructive) { chat.remove(id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("This removes its messages and photos from this session.") }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Button { sidebar.toggle() } label: { Image(systemName: "sidebar.left").font(.system(size: 15)) }
                .help("Toggle sidebar").keyboardShortcut("s", modifiers: [.control, .command])
            if !sidebar {
                Button { chat.newChat() } label: { Image(systemName: "square.and.pencil").font(.system(size: 15)) }
                    .disabled(chat.busy || chat.preparing).help("New chat")
            }
            Text(chat.current.title).lineLimit(1).font(.system(size: 14, weight: .semibold))
            Spacer()
            Button { chat.settings = true } label: {
                HStack(spacing: 7) {
                    if server.state.isLoading || server.state == .stopping {
                        ProgressView().controlSize(.small)
                    } else {
                        Circle().fill(server.state == .ready ? .green : (server.state.error == nil ? .gray : .orange))
                            .frame(width: 7, height: 7)
                    }
                    Text(server.state == .ready && chat.busy ? "Responding" : server.state.label)
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    Image(systemName: "gearshape").font(.system(size: 14)).padding(.leading, 5)
                }.contentShape(Rectangle())
            }.help("Model status and settings")
        }
        .buttonStyle(.plain)
        .padding(.leading, sidebar ? 22 : 92).padding(.trailing, 22)
        .frame(height: 55)
        .background(WindowDragArea())
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 0) {
            WindowDragArea().frame(height: 55)
            Button { chat.newChat() } label: {
                HStack(spacing: 9) {
                    Image(systemName: "square.and.pencil")
                    Text("New chat").fontWeight(.medium)
                    Spacer()
                    Text("⌘N").font(.caption).opacity(0.8)
                }
                .foregroundStyle(.white).padding(.horizontal, 12).frame(height: 36)
                .background(Color.iris.gradient, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain).disabled(chat.busy || chat.preparing)
            .padding(.horizontal, 15).padding(.top, 8)
            Text("This session").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.leading, 21).padding(.top, 26).padding(.bottom, 8)
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(chat.chats) { item in
                        let selected = item.id == chat.current.id
                        ChatRow(item: item, selected: selected, disabled: chat.busy || chat.preparing,
                                select: { chat.select(item.id) }, remove: { removing = item.id })
                    }
                }.padding(.horizontal, 11)
            }
            Divider().padding(.horizontal, 16)
            Button { chat.settings = true } label: {
                HStack(spacing: 8) {
                    AppMark(size: 38)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Muse Glimmer 1.5").font(.system(size: 12, weight: .semibold)).fixedSize()
                        Text("30B  ·  Text + vision").font(.system(size: 11)).fixedSize().foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.leading, 13).padding(.trailing, 19).padding(.vertical, 18)
        }
    }

    private var welcome: some View {
        VStack(spacing: 0) {
            Spacer()
            AppMark(size: 90)
                .background(RadialGradient(colors: [Color.iris.opacity(0.15), .clear], center: .center,
                                           startRadius: 10, endRadius: 130).frame(width: 300, height: 270))
            Text("Muse Glimmer").font(.system(size: 30, weight: .semibold, design: .rounded))
                .padding(.top, 10)
            Text("Ask a question or share a photo.").font(.system(size: 15)).foregroundStyle(.secondary)
                .padding(.top, 7)
            HStack(spacing: 10) {
                starter("lightbulb", "Explain a topic") { chat.draft = "Explain in simple terms how " ; chat.focus += 1 }
                starter("pencil.line", "Draft a note") { chat.draft = "Help me write a short note about " ; chat.focus += 1 }
                starter("photo", "Add a photo") { chat.chooseImage() }
            }
            .disabled(!chat.draft.isEmpty || chat.preparing || chat.current.attachment != nil)
            .padding(.top, 26)
            Spacer()
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func starter(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(Color.glimmerInk)
                Text(label)
            }
            .font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).frame(height: 33)
            .background(.thinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.primary.opacity(0.08)))
        }.buttonStyle(.plain)
    }
}

private struct ChatRow: View {
    let item: Conversation
    let selected: Bool
    let disabled: Bool
    let select: () -> Void
    let remove: () -> Void
    @State private var hover = false
    var body: some View {
        HStack(spacing: 4) {
            Button(action: select) {
                HStack(spacing: 9) {
                    Image(systemName: item.exchanges.first?.attachment == nil ? "bubble.left" : "photo")
                        .font(.system(size: 13)).foregroundStyle(selected ? Color.glimmerInk : .secondary)
                    Text(item.title).lineLimit(1).fontWeight(selected ? .medium : .regular)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            if hover && !disabled {
                Button(action: remove) {
                    Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(.secondary)
                }.help("Delete chat")
            }
        }
        .buttonStyle(.plain).padding(.horizontal, 11).frame(height: 34)
        .background(selected ? Color.iris.opacity(0.13) : Color.primary.opacity(hover ? 0.05 : 0),
                    in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .contextMenu { Button("Delete chat", role: .destructive, action: remove).disabled(disabled) }
        .disabled(disabled && !selected)
    }
}

private struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView { override var mouseDownCanMoveWindow: Bool { true } }
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct LoadError: View {
    let message: String
    let settings, retry: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).lineLimit(4).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            Button("Settings", action: settings)
            Button("Retry", action: retry)
        }.padding(12).background(.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 22)
    }
}
