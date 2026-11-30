import Foundation

extension MarkdownTree {
    private static let voidNames: Set<String> = [
        "area", "base", "basefont", "bgsound", "br", "col", "embed", "frame", "hr", "img", "input", "keygen",
        "link", "meta", "param", "source", "track", "wbr"
    ]

    /// Elements whose text children the serializer writes without escaping.
    private static let rawTextNames: Set<String> = [
        "style", "script", "xmp", "iframe", "noembed", "noframes", "plaintext"
    ]

    /// `element.outerHTML`: the HTML fragment serializing algorithm of the WHATWG HTML standard,
    /// for a document with scripting off.
    func outerHTML(_ node: Int) -> String {
        var output = ""
        var current = node
        var openElements: [Int] = []
        while current != -1 || !openElements.isEmpty {
            if current == -1 {
                let element = openElements.removeLast()
                output += "</" + nodes[element].localName + ">"
                current = element == node ? -1 : nodes[element].next
            } else if serializeStart(current, into: &output) {
                openElements.append(current)
                current = nodes[current].first
            } else {
                current = current == node ? -1 : nodes[current].next
            }
        }
        return output
    }

    /// Writes a leaf or start tag. Returns whether the element needs a closing tag.
    private func serializeStart(_ node: Int, into output: inout String) -> Bool {
        switch nodes[node].kind {
        case .text:
            let parent = nodes[node].parent
            if parent != -1, nodes[parent].isHTML, Self.rawTextNames.contains(nodes[parent].localName) {
                output += nodes[node].data
            } else {
                output += Self.escape(nodes[node].data, attribute: false)
            }
        case .comment:
            output += "<!--" + nodes[node].data + "-->"
        case .element:
            let name = nodes[node].localName
            output += "<" + name
            for attribute in nodes[node].attributes {
                let value = Self.escape(attribute.value, attribute: true)
                output += " " + Self.qualifiedName(attribute) + "=\"" + value + "\""
            }
            output += ">"
            return !nodes[node].isHTML || !Self.voidNames.contains(name)
        }
        return false
    }

    private static func qualifiedName(_ attribute: HTMLAttribute) -> String {
        guard let namespace = attribute.namespace else { return attribute.name }
        if namespace == .xmlns, attribute.name == "xmlns" { return "xmlns" }
        return namespace.rawValue + ":" + attribute.name
    }

    /// Escapes `&`, the no-break space, and `<` and `>` in text, or `"` in an attribute value.
    private static func escape(_ text: String, attribute: Bool) -> String {
        var output = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": output += "&amp;"
            case "\u{A0}": output += "&nbsp;"
            case "\"" where attribute: output += "&quot;"
            case "<" where !attribute: output += "&lt;"
            case ">" where !attribute: output += "&gt;"
            default: output.unicodeScalars.append(scalar)
            }
        }
        return output
    }
}
