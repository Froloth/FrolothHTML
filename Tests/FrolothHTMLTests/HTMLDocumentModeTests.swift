@testable import FrolothHTML
import Testing

/// The document mode of input without a DOCTYPE (`HTMLParseOptions.documentMode`).
struct HTMLDocumentModeTests {
    private static let table = "<p>a<table><tr><td>b</table>"

    private static func parent(of tag: String, in html: String, mode: HTMLDocumentMode?) -> String? {
        let document = HTMLParser.parse(html, options: HTMLParseOptions(documentMode: mode))
        return document.descendants.first { $0.localName == tag }?.parent?.localName
    }

    /// Only quirks mode keeps a `table` inside an open `p` (WHATWG HTML §13.2.6.4.7, "A start tag whose tag name is
    /// table").
    @Test(arguments: [
        (nil as HTMLDocumentMode?, "p"), (.quirks, "p"), (.limitedQuirks, "body"), (.noQuirks, "body")
    ])
    func modeDecidesTableInParagraph(mode: HTMLDocumentMode?, parent: String) {
        #expect(Self.parent(of: "table", in: Self.table, mode: mode) == parent)
    }

    /// A DOCTYPE in the input decides the mode, whatever the option says.
    @Test func doctypeOverridesTheOption() {
        let standards = "<!DOCTYPE html>" + Self.table
        #expect(Self.parent(of: "table", in: standards, mode: .quirks) == "body")
        let quirks = "<!DOCTYPE foo>" + Self.table
        #expect(Self.parent(of: "table", in: quirks, mode: .noQuirks) == "p")
    }
}
