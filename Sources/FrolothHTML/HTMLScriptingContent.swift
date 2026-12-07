import Foundation

public extension HTMLNode {
    /// Removes what WebKit drops when it parses a document with page JavaScript off: `script`
    /// elements, event handler attributes (`on…`), and `javascript:` URLs in URL attributes.
    /// Checked against WebKit `DOMParser` on macOS 27.2 (2026-11-27). Template contents are included.
    func removeScriptingContent(inDocumentMarkup: Bool = false) {
        var stack: [HTMLNode] = [self]
        var scripts: [HTMLNode] = []
        while let node = stack.popLast() {
            stack.append(contentsOf: node.children)
            if let content = node.templateContent { stack.append(content) }
            guard node.isElement else { continue }
            if node.namespace != .mathML, node.localName == "script" {
                scripts.append(node)
                continue
            }
            if !node.attributes.isEmpty {
                node.attributes.removeAll { attribute in
                    // WebKit also drops a bare "on" when it parses explicit document markup.
                    let handler = attribute.namespace == nil && (inDocumentMarkup || attribute.name.utf8.count > 2)
                        && attribute.name.lowercased().hasPrefix("on")
                    let javaScriptURL = Self.urlAttributes.contains(attribute.name)
                        && Self.isJavaScriptURL(attribute.value)
                    return handler || javaScriptURL
                }
            }
        }
        for script in scripts { script.remove() }
    }

    private static let urlAttributes: Set<String> = [
        "href", "src", "action", "formaction", "poster", "background", "cite", "data", "codebase", "longdesc",
        "lowsrc", "usemap", "ping", "manifest", "icon", "dynsrc", "profile"
    ]

    /// Whether a URL attribute value uses the `javascript:` scheme after URL parsing strips
    /// leading C0 controls and spaces and removes tabs and newlines.
    private static func isJavaScriptURL(_ value: String) -> Bool {
        var scheme: [UInt8] = []
        for byte in value.utf8 {
            if scheme.isEmpty, byte <= 0x20 { continue }
            if byte == 0x09 || byte == 0x0A || byte == 0x0D { continue }
            if byte == UInt8(ascii: ":") { break }
            scheme.append(byte | 0x20)
            if scheme.count > 10 { return false }
        }
        return scheme == Array("javascript".utf8)
    }
}
