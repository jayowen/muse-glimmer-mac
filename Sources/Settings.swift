import SwiftUI
import UniformTypeIdentifiers

struct ModelSettings: View {
    @ObservedObject var chat: Chat
    @ObservedObject var server: LocalServer
    @State var paths: ModelPaths
    @State private var warning: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                AppMark(size: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Muse Glimmer 1.5").font(.title2.bold())
                    Text(server.state.label + (server.endpoint.map { "  ·  127.0.0.1:\($0.port)" } ?? ""))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                if server.state == .ready || server.state.isLoading {
                    Button("Unload model") { server.stop() }.disabled(chat.busy)
                } else if server.state != .stopping {
                    Button("Load model") { apply() }
                }
            }
            Divider()
            path("Server", $paths.server, executable: true)
            path("Model", $paths.model)
            path("Image projector", $paths.projector)
            Text("Choose the trusted llama-server build and its two matching GGUF files. The app reads them in place. Changing paths reloads the model.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let issue = warning ?? server.state.error {
                Text(issue).foregroundStyle(.orange).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).lineLimit(4)
            }
            Divider()
            HStack {
                Button("Use default paths") { paths = ModelPaths(); warning = nil }
                Spacer()
                Button(paths == server.paths ? "Done" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save and reload") { apply() }
                    .keyboardShortcut(.defaultAction).disabled(chat.busy || server.state == .stopping || paths == server.paths)
            }
        }.padding(24).frame(width: 600)
    }

    private func path(_ label: String, _ value: Binding<String>, executable: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).fontWeight(.medium)
            HStack {
                TextField(label, text: value).labelsHidden().textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .help(value.wrappedValue)
                Button("Choose…") {
                    let panel = NSOpenPanel()
                    panel.allowsMultipleSelection = false
                    panel.canChooseDirectories = false
                    panel.prompt = "Choose"
                    panel.title = "Choose \(label.lowercased())"
                    if !executable { panel.allowedContentTypes = [UTType(filenameExtension: "gguf") ?? .data] }
                    panel.directoryURL = URL(fileURLWithPath: (value.wrappedValue as NSString).expandingTildeInPath).deletingLastPathComponent()
                    if panel.runModal() == .OK, let url = panel.url {
                        value.wrappedValue = url.path
                        warning = nil
                    }
                }
            }
        }
    }

    private func apply() {
        do {
            _ = try paths.validated()
            if paths != server.paths { server.reload(with: paths) } else { server.start() }
            dismiss()
        } catch {
            warning = error.localizedDescription
        }
    }
}
