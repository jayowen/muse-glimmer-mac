import SwiftUI

// Foundation parses the full document, including unfinished fenced code. SwiftUI
// Text draws inline styles, but needs separate views for block layout.
struct ReplyDocument {
    struct Block: Identifiable {
        enum Kind: Equatable {
            case paragraph, heading(Int), code(String?), separator, table
        }
        let id: Int
        var kind: Kind = .paragraph
        var marker: String?
        var depth = 0
        var quote = false
        var text = AttributedString()
        var rows: [[AttributedString]] = []
    }

    private(set) var blocks = [Block]()

    init(_ source: String) {
        guard let parsed = try? AttributedString(markdown: source, options: .init(
            interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible
        )) else {
            blocks = [Block(id: 0, text: AttributedString(source))]
            return
        }

        var seenItems = Set<Int>()
        var linkLabel = ""
        for run in parsed.runs {
            let components = run.presentationIntent?.components ?? []
            var block = Block(id: components.first?.identity ?? 0)
            var row = 0, column = 0
            var item: (id: Int, number: Int)?
            for part in components {
                switch part.kind {
                case .header(let level): block.kind = .heading(level)
                case .codeBlock(let language): block.kind = .code(language)
                case .thematicBreak: block.kind = .separator
                case .blockQuote: block.quote = true
                case .listItem(let ordinal):
                    if item == nil { item = (part.identity, ordinal) }
                case .unorderedList, .orderedList:
                    block.depth += 1
                    if block.depth == 1, let item, !seenItems.contains(item.id) {
                        if case .orderedList = part.kind { block.marker = "\(item.number)." }
                        else { block.marker = "•" }
                    }
                case .table:
                    block = Block(id: part.identity, kind: .table)
                case .tableCell(let n): column = n
                case .tableRow(let n): row = n
                default: break
                }
            }
            if let item { seenItems.insert(item.id) }

            // Rebuild only the display attributes. Do not make model links
            // actionable, request remote images, or interpret embedded HTML.
            var piece = AttributedString(String(parsed[run.range].characters))
            if let style = run.inlinePresentationIntent {
                if style.contains(.softBreak) || style.contains(.lineBreak) {
                    piece = AttributedString("\n")
                } else {
                    piece.inlinePresentationIntent = style
                    if style.contains(.code) {
                        piece.font = .system(size: 14, design: .monospaced)
                        piece.backgroundColor = Color.secondary.opacity(0.14)
                    }
                }
            }
            if let url = run.link {
                linkLabel += String(piece.characters)
                let end = run.range.upperBound
                if end == parsed.endIndex || parsed[end...].runs.first?.link != url {
                    if linkLabel != url.absoluteString {
                        var address = AttributedString(" (\(url.absoluteString))")
                        address.foregroundColor = .secondary
                        piece.append(address)
                    }
                    linkLabel = ""
                }
            }
            if run.imageURL != nil { piece.inlinePresentationIntent = .emphasized }

            if blocks.last?.id != block.id { blocks.append(block) }
            let i = blocks.count - 1
            if block.kind == .table {
                while blocks[i].rows.count <= row { blocks[i].rows.append([]) }
                while blocks[i].rows[row].count <= column { blocks[i].rows[row].append(AttributedString()) }
                blocks[i].rows[row][column].append(piece)
            } else {
                blocks[i].text.append(piece)
            }
        }
        if blocks.isEmpty && !source.isEmpty {
            blocks = [Block(id: 0, text: AttributedString(source))]
        }
    }
}

struct MarkdownReply: View, Equatable {
    let source: String

    var body: some View {
        let document = ReplyDocument(source)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(document.blocks) { block in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    if block.depth > 0 {
                        Text(verbatim: block.marker ?? "")
                            .frame(minWidth: 18, alignment: .trailing)
                            .foregroundStyle(.secondary)
                    }
                    contents(block)
                        .padding(.leading, block.quote ? 12 : 0)
                        .overlay(alignment: .leading) {
                            if block.quote { Capsule().fill(Color.accentColor.opacity(0.55)).frame(width: 3) }
                        }
                }
                .padding(.leading, CGFloat(min(6, max(0, block.depth - 1))) * 20)
                .padding(.top, block.id == document.blocks.first?.id ? 0 : block.depth > 0 ? 5 : 12)
            }
        }
        .font(.system(size: 15))
        .lineSpacing(4)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func contents(_ block: ReplyDocument.Block) -> some View {
        switch block.kind {
        case .paragraph:
            Text(block.text)
        case .heading(let level):
            Text(block.text)
                .font(.system(size: level == 1 ? 23 : level == 2 ? 20 : 17, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
        case .separator:
            Divider()
        case .code(let language):
            let raw = String(block.text.characters)
            let code = raw.hasSuffix("\n") ? String(raw.dropLast()) : raw
            VStack(alignment: .leading, spacing: 9) {
                if let language, !language.isEmpty {
                    Text(verbatim: language).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                ScrollView(.horizontal) {
                    Text(verbatim: code)
                        .font(.system(size: 13.5, design: .monospaced))
                        .fixedSize()
                        .padding(.bottom, 4)
                }
            }
            .padding(12)
            .background(.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        case .table:
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 0) {
                    ForEach(block.rows.indices, id: \.self) { r in
                        if r > 0 { Divider().gridCellUnsizedAxes(.horizontal) }
                        GridRow {
                            ForEach(block.rows[r].indices, id: \.self) { c in
                                Text(block.rows[r][c])
                                    .font(.system(size: 14, weight: r == 0 ? .semibold : .regular))
                                    .frame(maxWidth: 280, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.vertical, 7)
                            }
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 4)
                .background(.secondary.opacity(0.075), in: RoundedRectangle(cornerRadius: 9))
            }
        }
    }
}
