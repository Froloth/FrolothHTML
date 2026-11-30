import Foundation

// The rules for parsing tokens in foreign content (WHATWG HTML §13.2.6.5).
extension HTMLTreeBuilder {
    func foreignCharacters(_ text: Substring) {
        var hasNul = false
        var hasNonSpace = false
        for byte in text.utf8 {
            if byte == 0 {
                hasNul = true
            } else if byte != 0x20 && byte != 0x0A && byte != 0x09 && byte != 0x0C {
                hasNonSpace = true
            }
        }
        if hasNul {
            insertText(Substring(String(text).replacingOccurrences(of: "\u{0}", with: "\u{FFFD}")))
        } else {
            insertText(text)
        }
        if hasNonSpace { framesetOK = false }
    }

    func foreignStart(_ start: HTMLStartTag) {
        let isFontBreakout = start.tag == .font
            && (start.attribute("color") != nil || start.attribute("face") != nil || start.attribute("size") != nil)
        if start.tag.breaksOutOfForeign || isFontBreakout {
            popToHTMLContent()
            processStartByMode(start)
            return
        }
        guard let namespace = adjustedCurrentNode?.namespace else { return }
        insertForeignElement(start, namespace: namespace)
    }

    /// Pops elements until the current node is an HTML element or an integration point.
    private func popToHTMLContent() {
        while let node = stack.last, node.namespace != .html, !isHTMLIntegrationPoint(node),
              !(node.namespace == .mathML && node.tag.isMathMLTextPoint) {
            stack.removeLast()
        }
    }

    /// Inserts a MathML or SVG element for the token. The caller pops it when it is self-closing.
    func insertForeignElement(_ start: HTMLStartTag, namespace: HTMLNamespace) {
        var name = start.name
        if namespace == .svg { name = HTMLForeignNames.svgTags[name] ?? name }
        let element = HTMLNode(
            kind: .element, namespace: namespace, localName: name, tag: start.tag,
            attributes: HTMLForeignNames.adjust(start.attributes, namespace: namespace)
        )
        insert(element, at: insertionLocation())
        if start.selfClosing { return }
        stack.append(element)
    }

    /// The `math` and `svg` start tags in the "in body" insertion mode.
    func startForeignRoot(_ start: HTMLStartTag) {
        reconstructFormatting()
        insertForeignElement(start, namespace: start.tag == .math ? .mathML : .svg)
    }

    func foreignEnd(_ end: HTMLEndTag) {
        if end.tag == .script, currentNode.namespace == .svg, currentNode.tag == .script {
            stack.removeLast()
            return
        }
        if end.tag == .br || end.tag == .p {
            popToHTMLContent()
            processEndByMode(end)
            return
        }
        var index = stack.count - 1
        while true {
            let node = stack[index]
            if index == 0 { return }
            if node.localName.lowercased() == end.name {
                stack.removeSubrange(index...)
                return
            }
            index -= 1
            if stack[index].namespace == .html {
                processEndByMode(end)
                return
            }
        }
    }
}
