import AppKit
import SwiftUI

struct MessageEditor: NSViewRepresentable {
    @Binding var text: String
    let focusID: Int
    let send: () -> Void
    let stop: () -> Void
    let pasteImage: (Data) -> Void

    private static let font = NSFont.systemFont(ofSize: 15)
    private static let line = ceil(NSLayoutManager().defaultLineHeight(for: font))

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: Self.line))
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets()

        let input = InputView(frame: scroll.contentView.bounds)
        input.font = Self.font
        input.textColor = .labelColor
        input.drawsBackground = false
        input.isRichText = false
        input.importsGraphics = false
        input.allowsUndo = true
        input.isAutomaticDashSubstitutionEnabled = false
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticTextReplacementEnabled = false
        input.isAutomaticSpellingCorrectionEnabled = false
        input.isAutomaticTextCompletionEnabled = false
        input.isAutomaticLinkDetectionEnabled = false
        input.isAutomaticDataDetectionEnabled = false
        input.isHorizontallyResizable = false
        input.isVerticallyResizable = true
        input.autoresizingMask = [.width]
        input.minSize = NSSize(width: 0, height: Self.line)
        input.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        input.textContainerInset = .zero
        input.textContainer?.lineFragmentPadding = 0
        input.textContainer?.widthTracksTextView = true
        input.setAccessibilityLabel("Message Muse Glimmer")
        scroll.documentView = input
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let input = scroll.documentView as? InputView else { return }
        let refocus = input.editor?.focusID != focusID
        input.editor = self
        if input.string != text && (!input.hasMarkedText() || refocus) {
            input.string = text
            input.undoManager?.removeAllActions()
            input.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
            input.scrollRangeToVisible(input.selectedRange())
            input.needsDisplay = true
            scroll.invalidateIntrinsicContentSize()
        }
        if refocus { input.requestFocus() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        // Measure separately so SwiftUI's trial widths never move the live insertion point.
        let limit = 7 * Self.line
        let sample = text.hasSuffix("\n") ? text + " " : text
        let bounds = (sample as NSString).boundingRect(
            with: NSSize(width: width, height: limit),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: Self.font]
        )
        return CGSize(width: width, height: min(limit, max(Self.line, ceil(bounds.height))))
    }

    private final class InputView: NSTextView {
        var editor: MessageEditor?
        private let draftUndo = UndoManager()
        override var undoManager: UndoManager? { draftUndo }

        func requestFocus() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window, window.attachedSheet == nil else { return }
                window.makeFirstResponder(self)
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { requestFocus() }
        }

        override func didChangeText() {
            super.didChangeText()
            editor?.text = string
            needsDisplay = true
            enclosingScrollView?.invalidateIntrinsicContentSize()
        }

        override func keyDown(with event: NSEvent) {
            // Let the input method handle Return and Escape while composing text.
            guard !hasMarkedText() else { return super.keyDown(with: event) }
            switch event.keyCode {
            case 36, 76:
                if event.modifierFlags.intersection([.shift, .option]).isEmpty {
                    editor?.send()
                } else {
                    insertNewline(nil)
                }
            case 53:
                editor?.stop()
            default:
                super.keyDown(with: event)
            }
        }

        private static let imageTypes: [NSPasteboard.PasteboardType] = [.png, .init("public.jpeg"), .tiff]
        override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
            Self.imageTypes + super.readablePasteboardTypes
        }

        override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
            guard Self.imageTypes.contains(type), let data = board.data(forType: type) else {
                return super.readSelection(from: board, type: type)
            }
            editor?.pasteImage(data)
            return true
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            if string.isEmpty {
                ("Message Muse Glimmer…" as NSString).draw(
                    at: textContainerOrigin,
                    withAttributes: [.font: MessageEditor.font, .foregroundColor: NSColor.placeholderTextColor]
                )
            }
        }
    }
}
