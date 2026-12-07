import Foundation

/// The insertion modes of WHATWG HTML §13.2.6.4.
enum HTMLInsertionMode {
    case initial, beforeHTML, beforeHead, inHead, inHeadNoscript, afterHead, inBody, text
    case inTable, inTableText, inCaption, inColumnGroup, inTableBody, inRow, inCell
    case inSelect, inSelectInTable, inTemplate, afterBody, inFrameset, afterFrameset, afterAfterBody, afterAfterFrameset
}

enum HTMLQuirksMode {
    case none, quirks, limited

    init(_ mode: HTMLDocumentMode) {
        switch mode {
        case .quirks: self = .quirks
        case .limitedQuirks: self = .limited
        case .noQuirks: self = .none
        }
    }
}

/// A start tag token, with its tag resolved once.
struct HTMLStartTag {
    let tag: HTMLTag
    let name: String
    var attributes: [HTMLTokenAttribute]
    let selfClosing: Bool

    func attribute(_ name: String) -> String? {
        attributes.first { $0.name == name }?.value
    }
}

/// An end tag token, with its tag resolved once.
struct HTMLEndTag {
    let tag: HTMLTag
    let name: String
}

/// The tree construction stage of WHATWG HTML §13.2.6. It pulls tokens from the tokenizer and
/// builds the tree. The stack, scope, and formatting algorithms are in `HTMLTreeBuilder+Stack.swift`
/// and `HTMLTreeBuilder+Formatting.swift`; the insertion modes are in the other extensions.
final class HTMLTreeBuilder {
    var tokenizer: HTMLTokenizer
    let document = HTMLNode(kind: .document)
    let scripting: Bool
    var mode = HTMLInsertionMode.initial
    var originalMode = HTMLInsertionMode.initial
    var templateModes: [HTMLInsertionMode] = []
    var stack = HTMLOpenElements()
    /// The list of active formatting elements. A `nil` entry is a marker.
    var formatting: [HTMLNode?] = []
    var headElement: HTMLNode?
    var formElement: HTMLNode?
    var framesetOK = true
    var quirks = HTMLQuirksMode.none
    /// The mode of a document that has no DOCTYPE.
    var defaultQuirks = HTMLQuirksMode.quirks
    var fosterParenting = false
    var skipNewline = false
    var stopped = false
    /// The context element of a fragment parse.
    var contextElement: HTMLNode?
    var pendingTableText = ""
    var selectedContents: [HTMLNode] = []

    init(_ html: String, scripting: Bool, context: HTMLFragmentContext? = nil) {
        tokenizer = HTMLTokenizer(html)
        self.scripting = scripting
        guard let fragmentContext = context else { return }
        let root = HTMLNode(kind: .element, localName: "html", tag: .html)
        document.appendNew(root)
        stack = HTMLOpenElements([root])
        let name = fragmentContext.localName
        let element = HTMLNode(
            kind: .element, namespace: fragmentContext.namespace, localName: name,
            tag: HTMLTag.lookup(name.lowercased())
        )
        contextElement = element
        if element.isHTML(.template) { templateModes = [.inTemplate] }
        resetInsertionMode()
        tokenizer.state = Self.tokenizerState(for: element, scripting: scripting)
    }

    private static func tokenizerState(for context: HTMLNode, scripting: Bool) -> HTMLTokenizer.State {
        guard context.namespace == .html else { return .data }
        switch context.tag {
        case .title, .textarea: return .rcdata
        case .style, .xmp, .iframe, .noembed, .noframes: return .rawtext
        case .script: return .scriptData
        case .noscript: return scripting ? .rawtext : .data
        case .plaintext: return .plaintext
        default: return .data
        }
    }

    func run() {
        while !stopped, let token = tokenizer.nextToken() {
            process(token)
            tokenizer.allowsCDATA = adjustedCurrentNode.map { $0.namespace != .html } ?? false
        }
        while !stopped { processEOF() }
        finish()
    }

    /// Fills the `selectedcontent` elements the way a browser does after parsing.
    private func finish() {
        for content in selectedContents { Self.fillSelectedContent(content) }
    }

    // MARK: Dispatch

    func process(_ token: HTMLToken) {
        let skip = skipNewline
        skipNewline = false
        switch token {
        case let .character(text):
            var text = text[...]
            if skip, text.utf8.first == 0x0A {
                text = Substring(text.utf8.dropFirst())
                if text.isEmpty { return }
            }
            processCharacters(text)
        case let .startTag(name, attributes, selfClosing):
            let tag = HTMLTag.lookup(name)
            processStart(HTMLStartTag(tag: tag, name: name, attributes: attributes, selfClosing: selfClosing))
        case let .endTag(name):
            processEnd(HTMLEndTag(tag: HTMLTag.lookup(name), name: name))
        case let .comment(data):
            processComment(data)
        case let .doctype(name, publicID, systemID, forceQuirks):
            if mode == .initial {
                processDoctype(name: name, publicID: publicID, systemID: systemID, forceQuirks: forceQuirks)
            }
        }
    }

    func processCharacters(_ text: Substring) {
        if isForeign(isStart: false, isCharacter: true, tag: .unknown) {
            foreignCharacters(text)
            return
        }
        switch mode {
        case .inBody, .inTemplate: bodyCharacters(text)
        case .text: insertText(text)
        case .inTable, .inTableBody, .inRow: tableCharacters(text)
        case .inTableText: pendingTableText.append(contentsOf: text.filter { $0 != "\u{0}" })
        case .inCaption, .inCell, .inSelect, .inSelectInTable: bodyCharacters(text)
        default: lateCharacters(text)
        }
    }

    func processStart(_ start: HTMLStartTag) {
        if isForeign(isStart: true, isCharacter: false, tag: start.tag) {
            foreignStart(start)
        } else {
            processStartByMode(start)
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    func processStartByMode(_ start: HTMLStartTag) {
        switch mode {
        case .initial: initialAnythingElse(); processStart(start)
        case .beforeHTML: beforeHTMLStart(start)
        case .beforeHead: beforeHeadStart(start)
        case .inHead: inHeadStart(start)
        case .inHeadNoscript: inHeadNoscriptStart(start)
        case .afterHead: afterHeadStart(start)
        case .inBody: bodyStart(start)
        case .text: break
        case .inTable: tableStart(start)
        case .inTableText: flushTableText(); processStart(start)
        case .inCaption: captionStart(start)
        case .inColumnGroup: columnGroupStart(start)
        case .inTableBody: tableBodyStart(start)
        case .inRow: rowStart(start)
        case .inCell: cellStart(start)
        case .inSelect: selectStart(start)
        case .inSelectInTable: selectInTableStart(start)
        case .inTemplate: templateStart(start)
        case .afterBody: afterBodyStart(start)
        case .inFrameset: framesetStart(start)
        case .afterFrameset: afterFramesetStart(start)
        case .afterAfterBody: afterAfterBodyStart(start)
        case .afterAfterFrameset: afterAfterFramesetStart(start)
        }
    }

    func processEnd(_ end: HTMLEndTag) {
        if isForeign(isStart: false, isCharacter: false, tag: end.tag) {
            foreignEnd(end)
        } else {
            processEndByMode(end)
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    func processEndByMode(_ end: HTMLEndTag) {
        switch mode {
        case .initial: initialAnythingElse(); processEnd(end)
        case .beforeHTML: beforeHTMLEnd(end)
        case .beforeHead: beforeHeadEnd(end)
        case .inHead: inHeadEnd(end)
        case .inHeadNoscript: inHeadNoscriptEnd(end)
        case .afterHead: afterHeadEnd(end)
        case .inBody: bodyEnd(end)
        case .text: textEnd(end)
        case .inTable: tableEnd(end)
        case .inTableText: flushTableText(); processEnd(end)
        case .inCaption: captionEnd(end)
        case .inColumnGroup: columnGroupEnd(end)
        case .inTableBody: tableBodyEnd(end)
        case .inRow: rowEnd(end)
        case .inCell: cellEnd(end)
        case .inSelect: selectEnd(end)
        case .inSelectInTable: selectInTableEnd(end)
        case .inTemplate: templateEnd(end)
        case .afterBody: afterBodyEnd(end)
        case .inFrameset, .afterFrameset, .afterAfterFrameset: framesetEnd(end)
        case .afterAfterBody: afterAfterBodyEnd(end)
        }
    }

    func processComment(_ data: String) {
        switch mode {
        case .initial, .beforeHTML, .afterAfterBody, .afterAfterFrameset:
            document.appendNew(HTMLNode(kind: .comment, data: data))
        case .afterBody:
            stack[0].appendNew(HTMLNode(kind: .comment, data: data))
        case .inTableText:
            flushTableText()
            processComment(data)
        default:
            insertComment(data)
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    func processEOF() {
        switch mode {
        case .initial: initialAnythingElse()
        case .beforeHTML:
            insertHTMLRoot()
            mode = .beforeHead
        case .beforeHead:
            insertHeadElement()
            mode = .inHead
        case .inHead:
            stack.removeLast()
            mode = .afterHead
        case .inHeadNoscript:
            stack.removeLast()
            mode = .inHead
        case .afterHead:
            insertBodyElement()
            mode = .inBody
        case .text:
            stack.removeLast()
            mode = originalMode
        case .inTableText:
            flushTableText()
        case .inTemplate: templateEOF()
        case .inBody, .inTable, .inCaption, .inColumnGroup, .inTableBody, .inRow, .inCell, .inSelect,
             .inSelectInTable:
            if templateModes.isEmpty { stopped = true } else { templateEOF() }
        case .afterBody, .inFrameset, .afterFrameset, .afterAfterBody, .afterAfterFrameset:
            stopped = true
        }
    }

    // MARK: Foreign content

    /// Whether the token goes to the rules for foreign content (WHATWG HTML §13.2.6).
    func isForeign(isStart: Bool, isCharacter: Bool, tag: HTMLTag) -> Bool {
        guard let node = adjustedCurrentNode, node.namespace != .html else { return false }
        if node.namespace == .mathML {
            if node.tag.isMathMLTextPoint, isCharacter || (isStart && tag != .mglyph && tag != .malignmark) {
                return false
            }
            if node.tag == .annotationXML, isStart, tag == .svg { return false }
        }
        if isHTMLIntegrationPoint(node), isStart || isCharacter { return false }
        return true
    }

    func isHTMLIntegrationPoint(_ node: HTMLNode) -> Bool {
        switch node.namespace {
        case .svg:
            return node.tag == .foreignObject || node.tag == .desc || node.tag == .title
        case .mathML:
            guard node.tag == .annotationXML, let value = node.attribute("encoding") else { return false }
            let lowered = value.lowercased()
            return lowered == "text/html" || lowered == "application/xhtml+xml"
        case .html:
            return false
        }
    }

    /// The context element when the stack holds only the root of a fragment parse.
    var adjustedCurrentNode: HTMLNode? {
        if stack.count == 1, let contextElement { return contextElement }
        return stack.last
    }

    var currentNode: HTMLNode { stack[stack.count - 1] }
}
