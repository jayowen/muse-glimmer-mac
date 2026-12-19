import Foundation

@main struct MarkdownTests {
    static func main() {
        let sample = """
        # A heading
        **Bold** and *italic*, with `code`.

        1. First
        2. Second
           - Nested

        > Quote with [a **label**](https://example.org)

        ---

        Name | Count
        ---|---
        **Tea** | 3

        ```swift
        let a = "**literal**"
        ```

        ![Diagram](https://example.org/image.png)

        ## Last
        """
        let blocks = ReplyDocument(sample).blocks
        precondition(blocks.map(\.kind) == [.heading(1), .paragraph, .paragraph, .paragraph, .paragraph,
                                            .paragraph, .separator, .table, .code("swift"), .paragraph, .heading(2)])
        precondition(String(blocks[1].text.characters) == "Bold and italic, with code.")
        let styles = blocks[1].text.runs.compactMap(\.inlinePresentationIntent)
        precondition(styles.contains(.stronglyEmphasized) && styles.contains(.emphasized) && styles.contains(.code))
        precondition(blocks.compactMap(\.marker) == ["1.", "2.", "•"] && blocks[4].depth == 2)
        precondition(blocks[5].quote && String(blocks[5].text.characters) == "Quote with a label (https://example.org)")
        precondition(blocks[7].rows.map { $0.map { String($0.characters) } } == [["Name","Count"],["Tea","3"]])
        precondition(String(blocks[8].text.characters) == "let a = \"**literal**\"\n")
        precondition(String(blocks[9].text.characters) == "Diagram")
        precondition(blocks.allSatisfy { $0.text.runs.allSatisfy { $0.imageURL == nil && $0.link == nil } })

        // Render every possible cut, including truncated tables, links and code.
        for i in sample.indices.dropFirst(12) {
            let partial = ReplyDocument(String(sample[..<i]))
            precondition(partial.blocks.first?.kind == .heading(1))
        }
        let stopped = ReplyDocument("**Ready**\n\n```swift\nlet a = 1")
        precondition(stopped.blocks.last?.kind == .code("swift"))
        precondition(String(stopped.blocks.first!.text.characters) == "Ready")
        print("PASS: mixed Markdown, inert links and images, streaming and interrupted code")
    }
}
