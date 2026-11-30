import Foundation

// `innerHTML` and `outerHTML` of an `HTMLNode`: the HTML fragment serializing algorithm of the WHATWG HTML
// standard (§13.3), for a document without a browsing context, where the scripting flag is off. The serialization
// of the site rules (plan N6) needs it: `ExtractedArticle.html`, the MDN `originalHTML`, and the reparse of the
// article content that `entry.cjs` does with `innerHTML`.

extension HTMLNode {
    private static let voidNames: Set<String> = [
        "area", "base", "basefont", "bgsound", "br", "col", "embed", "frame", "hr", "img", "input", "keygen",
        "link", "meta", "param", "source", "track", "wbr"
    ]

    /// Elements whose text children the serializer writes without escaping.
    private static let rawTextNames: Set<String> = [
        "style", "script", "xmp", "iframe", "noembed", "noframes", "plaintext"
    ]

    /// `element.innerHTML`: the serialization of the children. A `template` element serializes its contents.
    public var innerHTML: String {
        var output = ""
        output.reserveCapacity(1024)
        serialize(children: templateContent?.children ?? children, parentIsRawText: isRawTextParent, into: &output)
        return output
    }

    /// `element.outerHTML`.
    public var outerHTML: String {
        var output = ""
        output.reserveCapacity(1024)
        serialize(node: self, into: &output)
        return output
    }

    private var isRawTextParent: Bool {
        namespace == .html && Self.rawTextNames.contains(localName)
    }

    private func serialize(node: HTMLNode, into output: inout String) {
        switch node.kind {
        case .element:
            serializeElement(node, into: &output)
        case .text:
            output += node.data
        case .comment:
            output += "<!--" + node.data + "-->"
        case .documentType(let name, _, _):
            output += "<!DOCTYPE " + name + ">"
        case .document, .documentFragment:
            serialize(children: node.children, parentIsRawText: false, into: &output)
        }
    }

    /// Writes the children in order. An element keeps its place on an explicit stack, so the depth of the
    /// tree does not matter.
    private func serialize(children: [HTMLNode], parentIsRawText: Bool, into output: inout String) {
        struct Frame {
            var children: [HTMLNode]
            var next = 0
            var closing: String?
            var rawText: Bool
        }
        var stack = [Frame(children: children, closing: nil, rawText: parentIsRawText)]
        while let top = stack.last {
            if top.next >= top.children.count {
                if let closing = top.closing { output += closing }
                stack.removeLast()
                continue
            }
            stack[stack.count - 1].next += 1
            let node = top.children[top.next]
            switch node.kind {
            case .text:
                if top.rawText { output += node.data } else { Self.escape(node.data, attribute: false, into: &output) }
            case .comment:
                output += "<!--" + node.data + "-->"
            case .documentType(let name, _, _):
                output += "<!DOCTYPE " + name + ">"
            case .element:
                Self.writeStartTag(node, into: &output)
                if node.namespace == .html, Self.voidNames.contains(node.localName) { continue }
                stack.append(Frame(
                    children: node.templateContent?.children ?? node.children, closing: "</" + node.localName + ">",
                    rawText: node.isRawTextParent
                ))
            case .document, .documentFragment:
                stack.append(Frame(children: node.children, closing: nil, rawText: false))
            }
        }
    }

    private func serializeElement(_ node: HTMLNode, into output: inout String) {
        Self.writeStartTag(node, into: &output)
        if node.namespace == .html, Self.voidNames.contains(node.localName) { return }
        serialize(
            children: node.templateContent?.children ?? node.children, parentIsRawText: node.isRawTextParent,
            into: &output
        )
        output += "</" + node.localName + ">"
    }

    private static func writeStartTag(_ node: HTMLNode, into output: inout String) {
        output += "<" + node.localName
        for attribute in node.attributes {
            output += " " + qualifiedName(attribute) + "=\""
            escape(attribute.value, attribute: true, into: &output)
            output += "\""
        }
        output += ">"
    }

    private static func qualifiedName(_ attribute: HTMLAttribute) -> String {
        guard let namespace = attribute.namespace else { return attribute.name }
        if namespace == .xmlns, attribute.name == "xmlns" { return "xmlns" }
        return namespace.rawValue + ":" + attribute.name
    }

    /// Escapes `&`, the no-break space, `<`, and `>` in text and in attribute values, and `"` in an attribute value.
    /// WebKit escapes `<` and `>` in attribute values too (checked on macOS 27.2, 2026-11-27, in the golden
    /// `article.json` of `Fixtures/golden`), as the current HTML standard says.
    private static func escape(_ text: String, attribute: Bool, into output: inout String) {
        var needsEscape = false
        for byte in text.utf8 where byte == 0x26 || byte == 0xC2 || byte == 0x22 || byte == 0x3C || byte == 0x3E {
            needsEscape = true
            break
        }
        guard needsEscape else {
            output += text
            return
        }
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": output += "&amp;"
            case "\u{A0}": output += "&nbsp;"
            case "\"" where attribute: output += "&quot;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            default: output.unicodeScalars.append(scalar)
            }
        }
    }
}
