import Foundation

// The insertion modes from "initial" through "after head", and "text".
extension HTMLTreeBuilder {
    private static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x0A || byte == 0x09 || byte == 0x0C
    }

    /// Splits the text after its leading whitespace.
    func splitLeadingWhitespace(_ text: Substring) -> (whitespace: Substring, rest: Substring) {
        let utf8 = text.utf8
        var index = utf8.startIndex
        while index < utf8.endIndex, Self.isWhitespace(utf8[index]) { utf8.formIndex(after: &index) }
        return (text[..<index], text[index...])
    }

    // MARK: Characters in the modes that ignore or insert whitespace and treat other text alike

    // swiftlint:disable:next cyclomatic_complexity
    func lateCharacters(_ text: Substring) {
        let split = splitLeadingWhitespace(text)
        if !split.whitespace.isEmpty { lateWhitespace(split.whitespace) }
        let rest = split.rest
        guard !rest.isEmpty else { return }
        switch mode {
        case .initial:
            initialAnythingElse()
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
        case .afterBody, .afterAfterBody:
            mode = .inBody
        case .inColumnGroup:
            if currentNode.isHTML(.colgroup) {
                stack.removeLast()
                mode = .inTable
            } else {
                processCharacters(rest.dropFirst())
                return
            }
        default:
            // The frameset modes ignore other text. The text runs up to the next whitespace.
            let utf8 = rest.utf8
            let end = utf8.firstIndex(where: Self.isWhitespace) ?? utf8.endIndex
            processCharacters(rest[end...])
            return
        }
        processCharacters(rest)
    }

    private func lateWhitespace(_ space: Substring) {
        switch mode {
        case .initial, .beforeHTML, .beforeHead: break
        case .inHead, .inHeadNoscript, .afterHead, .inColumnGroup, .inFrameset, .afterFrameset: insertText(space)
        default: bodyCharacters(space)
        }
    }

    // MARK: Initial and before html

    func processDoctype(name: String?, publicID: String?, systemID: String?, forceQuirks: Bool) {
        document.appendNew(HTMLNode(
            kind: .documentType(name: name ?? "", publicID: publicID ?? "", systemID: systemID ?? "")
        ))
        quirks = Self.quirksMode(name: name, publicID: publicID, systemID: systemID, forceQuirks: forceQuirks)
        mode = .beforeHTML
    }

    func initialAnythingElse() {
        quirks = defaultQuirks
        mode = .beforeHTML
    }

    func beforeHTMLStart(_ start: HTMLStartTag) {
        if start.tag == .html {
            let root = createElement(start)
            document.appendNew(root)
            stack.append(root)
            mode = .beforeHead
        } else {
            insertHTMLRoot()
            mode = .beforeHead
            processStart(start)
        }
    }

    func beforeHTMLEnd(_ end: HTMLEndTag) {
        switch end.tag {
        case .head, .body, .html, .br:
            insertHTMLRoot()
            mode = .beforeHead
            processEnd(end)
        default: break
        }
    }

    // MARK: Before head and in head

    func beforeHeadStart(_ start: HTMLStartTag) {
        switch start.tag {
        case .html: bodyStart(start)
        case .head:
            headElement = insertHTMLElement(start)
            mode = .inHead
        default:
            insertHeadElement()
            mode = .inHead
            processStart(start)
        }
    }

    func beforeHeadEnd(_ end: HTMLEndTag) {
        switch end.tag {
        case .head, .body, .html, .br:
            insertHeadElement()
            mode = .inHead
            processEnd(end)
        default: break
        }
    }

    /// The generic raw text and RCDATA element parsing algorithms.
    func parseTextElement(_ start: HTMLStartTag, state: HTMLTokenizer.State) {
        insertHTMLElement(start)
        tokenizer.state = state
        originalMode = mode
        mode = .text
    }

    func inHeadStart(_ start: HTMLStartTag) {
        switch start.tag {
        case .html: bodyStart(start)
        case .base, .basefont, .bgsound, .link, .meta: insertVoidElement(start)
        case .title: parseTextElement(start, state: .rcdata)
        case .noscript:
            if scripting {
                parseTextElement(start, state: .rawtext)
            } else {
                insertHTMLElement(start)
                mode = .inHeadNoscript
            }
        case .noframes, .style: parseTextElement(start, state: .rawtext)
        case .script: parseTextElement(start, state: .scriptData)
        case .template:
            insertHTMLElement(start)
            pushMarker()
            framesetOK = false
            mode = .inTemplate
            templateModes.append(.inTemplate)
        case .head: break
        default:
            stack.removeLast()
            mode = .afterHead
            processStart(start)
        }
    }

    func inHeadEnd(_ end: HTMLEndTag) {
        switch end.tag {
        case .head:
            stack.removeLast()
            mode = .afterHead
        case .template:
            guard stackHas(.template) else { return }
            generateAllImpliedEndTags()
            popUntil(.template)
            clearFormattingToMarker()
            templateModes.removeLast()
            resetInsertionMode()
        case .body, .html, .br:
            stack.removeLast()
            mode = .afterHead
            processEnd(end)
        default: break
        }
    }

    func inHeadNoscriptStart(_ start: HTMLStartTag) {
        switch start.tag {
        case .html: bodyStart(start)
        case .basefont, .bgsound, .link, .meta, .noframes, .style: inHeadStart(start)
        case .head, .noscript: break
        default:
            stack.removeLast()
            mode = .inHead
            processStart(start)
        }
    }

    func inHeadNoscriptEnd(_ end: HTMLEndTag) {
        switch end.tag {
        case .noscript:
            stack.removeLast()
            mode = .inHead
        case .br:
            stack.removeLast()
            mode = .inHead
            processEnd(end)
        default: break
        }
    }

    // MARK: After head

    func afterHeadStart(_ start: HTMLStartTag) {
        switch start.tag {
        case .html: bodyStart(start)
        case .body:
            insertHTMLElement(start)
            framesetOK = false
            mode = .inBody
        case .frameset:
            insertHTMLElement(start)
            mode = .inFrameset
        case .base, .basefont, .bgsound, .link, .meta, .noframes, .script, .style, .template, .title:
            guard let head = headElement else { return }
            stack.append(head)
            inHeadStart(start)
            if let index = stackIndex(of: head) { stack.remove(at: index) }
        case .head: break
        default:
            insertBodyElement()
            mode = .inBody
            processStart(start)
        }
    }

    func afterHeadEnd(_ end: HTMLEndTag) {
        switch end.tag {
        case .template: inHeadEnd(end)
        case .body, .html, .br:
            insertBodyElement()
            mode = .inBody
            processEnd(end)
        default: break
        }
    }

    // MARK: Text

    func textEnd(_ end: HTMLEndTag) {
        stack.removeLast()
        mode = originalMode
    }
}
