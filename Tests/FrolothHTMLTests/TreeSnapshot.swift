import FrolothHTML

/// A text form of a tree: kinds, names, attributes, data, and template contents.
enum TreeSnapshot {
    static func of(_ node: HTMLNode) -> String {
        var lines: [String] = []
        func walk(_ node: HTMLNode, _ depth: Int) {
            let attributes = node.attributes.map { "\($0.namespace?.rawValue ?? "")\($0.name)=\($0.value)" }
            lines.append(String(repeating: " ", count: depth)
                + "\(node.kind) \(node.namespace) \(node.localName) \(attributes) \(node.data.debugDescription)")
            for child in node.children { walk(child, depth + 1) }
            if let content = node.templateContent { walk(content, depth + 1) }
        }
        walk(node, 0)
        return lines.joined(separator: "\n")
    }
}
