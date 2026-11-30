import Foundation

enum MKind: UInt8 {
    case element
    case text
    case comment
}

/// A node of the converter's working tree. Links are indices into `MarkdownTree.nodes`; -1 is none.
struct MNode {
    var kind: MKind
    var tag: MTag = .other
    var isHTML = true
    var localName = ""
    var attributes: [HTMLAttribute] = []
    /// The data of a text or comment node.
    var data = ""
    var parent = -1
    var first = -1
    var last = -1
    var prev = -1
    var next = -1

    // State of one conversion, set after the tree stops changing.
    var isCode = false
    var isBlank = false
    /// Whether the `textContent` of the node matches `/^\s*$/`.
    var onlyWhitespace = true
    var hasVoidDescendant = false
    var hasMeaningfulDescendant = false
    /// The index among the element children of the parent.
    var elementIndex = 0
    var cachedText: String?
}

/// A copy of a DOM tree that the converter changes. Turndown works on a clone of its input, and the
/// extractor normalizes a copy of its page before Turndown, so the caller's `HTMLNode` tree stays as it is.
/// The tree is an arena: nodes are values in one array and refer to each other by index. It is a struct,
/// so the compiler checks exclusive access to the array statically, not at run time.
struct MarkdownTree {
    var nodes: [MNode] = []
    /// Image marker state of one conversion: the marker prefix, and the image URLs in numbering order.
    var notationAttribute = HTMLNode.defaultNotationAttribute
    var imageMarker: String?
    /// See `HTMLMarkdownConverter.convert(_:baseURL:imageMarker:centersTableColumns:)`.
    var centersTableColumns = false
    var imageURLs: [String] = []

    /// Copies the children of `root`, and `root` itself as the first node. Document type nodes are not copied.
    /// Template contents are not copied: no converter step reads them.
    init?(cloning root: HTMLNode) {
        guard let rootNode = Self.copy(of: root) else { return nil }
        nodes.reserveCapacity(256)
        nodes.append(rootNode)
        var stack: [(source: HTMLNode, copy: Int)] = [(root, 0)]
        while let (source, copy) = stack.popLast() {
            for child in source.children {
                guard let node = Self.copy(of: child) else { continue }
                nodes.append(node)
                let id = nodes.count - 1
                append(id, to: copy)
                if child.isElement { stack.append((child, id)) }
            }
        }
    }

    init() {}

    private static func copy(of source: HTMLNode) -> MNode? {
        switch source.kind {
        case .element:
            var node = MNode(kind: .element)
            node.isHTML = source.namespace == .html
            node.localName = source.localName
            node.tag = MTag.lookup(node.isHTML ? source.localName : source.localName.lowercased())
            node.attributes = source.attributes
            return node
        case .document, .documentFragment:
            var node = MNode(kind: .element)
            node.isHTML = false
            node.localName = "#document"
            return node
        case .text:
            var node = MNode(kind: .text)
            node.data = source.data
            return node
        case .comment:
            var node = MNode(kind: .comment)
            node.data = source.data
            return node
        case .documentType:
            return nil
        }
    }

    // MARK: Names

    /// The tag for a Turndown test of an uppercase `nodeName`: only an HTML element has an uppercase name.
    @inline(__always)
    func upperTag(_ node: Int) -> MTag {
        nodes[node].isHTML ? nodes[node].tag : .other
    }

    @inline(__always)
    func isElement(_ node: Int) -> Bool { node >= 0 && nodes[node].kind == .element }

    /// Whether the node is an element with this local name, in any namespace, as a CSS type selector matches.
    func isNamed(_ node: Int, _ name: String) -> Bool {
        nodes[node].kind == .element && nodes[node].localName == name
    }

    // MARK: Attributes

    func attribute(_ node: Int, _ name: String) -> String? {
        for attribute in nodes[node].attributes where attribute.namespace == nil && attribute.name == name {
            return attribute.value
        }
        return nil
    }

    func hasAttribute(_ node: Int, _ name: String) -> Bool { attribute(node, name) != nil }

    mutating func setAttribute(_ node: Int, _ name: String, _ value: String) {
        if let index = nodes[node].attributes.firstIndex(where: { $0.namespace == nil && $0.name == name }) {
            nodes[node].attributes[index].value = value
        } else {
            nodes[node].attributes.append(HTMLAttribute(name: name, value: value))
        }
    }

    mutating func removeAttribute(_ node: Int, _ name: String) {
        if let index = nodes[node].attributes.firstIndex(where: { $0.namespace == nil && $0.name == name }) {
            nodes[node].attributes.remove(at: index)
        }
    }

    /// `element.className`: the `class` attribute, or an empty string.
    func className(_ node: Int) -> String { attribute(node, "class") ?? "" }

    /// Whether the `class` attribute has this token. HTML splits the attribute at ASCII whitespace.
    func hasClass(_ node: Int, _ name: String) -> Bool {
        guard let value = attribute(node, "class") else { return false }
        // HTML splits at ASCII whitespace. Compare scalars: a combining mark would join a space into a Character.
        let separators: Set<Unicode.Scalar> = [" ", "\t", "\n", "\u{0C}", "\r"]
        return value.unicodeScalars.split(whereSeparator: { separators.contains($0) }).contains {
            $0.elementsEqual(name.unicodeScalars)
        }
    }

    // MARK: Creation and links

    mutating func makeElement(_ name: String, attributes: [HTMLAttribute] = []) -> Int {
        var node = MNode(kind: .element)
        node.localName = name
        node.tag = MTag.lookup(name)
        node.attributes = attributes
        nodes.append(node)
        return nodes.count - 1
    }

    mutating func makeText(_ data: String) -> Int {
        var node = MNode(kind: .text)
        node.data = data
        nodes.append(node)
        return nodes.count - 1
    }

    mutating func detach(_ node: Int) {
        let parent = nodes[node].parent
        guard parent != -1 else { return }
        let before = nodes[node].prev
        let after = nodes[node].next
        if before != -1 { nodes[before].next = after } else { nodes[parent].first = after }
        if after != -1 { nodes[after].prev = before } else { nodes[parent].last = before }
        nodes[node].parent = -1
        nodes[node].prev = -1
        nodes[node].next = -1
    }

    /// `parent.append(child)`: the child leaves its old parent first.
    mutating func append(_ child: Int, to parent: Int) {
        detach(child)
        let last = nodes[parent].last
        nodes[child].parent = parent
        nodes[child].prev = last
        nodes[child].next = -1
        if last != -1 { nodes[last].next = child } else { nodes[parent].first = child }
        nodes[parent].last = child
    }

    /// Inserts `child` before `reference`, which must have a parent.
    mutating func insert(_ child: Int, before reference: Int) {
        detach(child)
        let parent = nodes[reference].parent
        let before = nodes[reference].prev
        nodes[child].parent = parent
        nodes[child].prev = before
        nodes[child].next = reference
        nodes[reference].prev = child
        if before != -1 { nodes[before].next = child } else { nodes[parent].first = child }
    }

    /// `node.replaceWith(...replacements)`. A node without a parent stays as it is.
    mutating func replace(_ node: Int, with replacements: [Int]) {
        guard nodes[node].parent != -1 else { return }
        for replacement in replacements { insert(replacement, before: node) }
        detach(node)
    }

    func children(of node: Int) -> [Int] {
        var result: [Int] = []
        var child = nodes[node].first
        while child != -1 {
            result.append(child)
            child = nodes[child].next
        }
        return result
    }

    /// The first element child, as `firstElementChild`.
    func firstElementChild(_ node: Int) -> Int? {
        var child = nodes[node].first
        while child != -1 {
            if nodes[child].kind == .element { return child }
            child = nodes[child].next
        }
        return nil
    }

    func lastElementChild(_ node: Int) -> Int? {
        var child = nodes[node].last
        while child != -1 {
            if nodes[child].kind == .element { return child }
            child = nodes[child].prev
        }
        return nil
    }

    /// The element children in order.
    func elementChildren(_ node: Int) -> [Int] {
        children(of: node).filter { nodes[$0].kind == .element }
    }

    /// The descendants in tree order, as a static list.
    func descendants(of root: Int) -> [Int] {
        var result: [Int] = []
        var node = nodes[root].first
        while node != -1 {
            result.append(node)
            if nodes[node].first != -1 {
                node = nodes[node].first
                continue
            }
            var climbing = node
            while climbing != root, nodes[climbing].next == -1 { climbing = nodes[climbing].parent }
            if climbing == root { break }
            node = nodes[climbing].next
        }
        return result
    }

    func descendantElements(of root: Int) -> [Int] {
        descendants(of: root).filter { nodes[$0].kind == .element }
    }

    /// The first descendant element in tree order for which `matches` is true: `querySelector`.
    func firstDescendant(of root: Int, where matches: (Int) -> Bool) -> Int? {
        for node in descendants(of: root) where nodes[node].kind == .element && matches(node) { return node }
        return nil
    }

    /// The nearest ancestor element (not the node itself) for which `matches` is true.
    func ancestor(of node: Int, where matches: (Int) -> Bool) -> Int? {
        var current = nodes[node].parent
        while current != -1 {
            if nodes[current].kind == .element, matches(current) { return current }
            current = nodes[current].parent
        }
        return nil
    }

    // MARK: Text

    /// The `textContent` of the DOM: the data of the descendant text nodes. Comments do not count.
    func textContent(_ node: Int) -> String {
        if nodes[node].kind != .element { return nodes[node].data }
        var result = ""
        for descendant in descendants(of: node) where nodes[descendant].kind == .text {
            result += nodes[descendant].data
        }
        return result
    }

    /// The `textContent` of an element, kept for the conversion phase.
    mutating func cachedTextContent(_ node: Int) -> String {
        if let cached = nodes[node].cachedText { return cached }
        let text = textContent(node)
        nodes[node].cachedText = text
        return text
    }

    // MARK: Copy

    /// A deep copy of the subtree, without a parent: `cloneNode(true)`.
    mutating func cloneSubtree(_ root: Int) -> Int {
        let rootCopy = addCopy(of: root)
        var stack: [(source: Int, copy: Int)] = [(root, rootCopy)]
        while let (source, copy) = stack.popLast() {
            var child = nodes[source].first
            while child != -1 {
                let childCopy = addCopy(of: child)
                append(childCopy, to: copy)
                stack.append((child, childCopy))
                child = nodes[child].next
            }
        }
        return rootCopy
    }

    private mutating func addCopy(of node: Int) -> Int {
        var copy = nodes[node]
        copy.parent = -1
        copy.first = -1
        copy.last = -1
        copy.prev = -1
        copy.next = -1
        copy.cachedText = nil
        nodes.append(copy)
        return nodes.count - 1
    }
}
