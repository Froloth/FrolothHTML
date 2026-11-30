import Foundation

/// The namespace of an element (WHATWG HTML §13.2.6.5, foreign elements).
public enum HTMLNamespace: Sendable, Equatable {
    case html
    case svg
    case mathML
}

/// The namespace of an adjusted foreign attribute (WHATWG HTML "adjust foreign attributes").
public enum HTMLAttributeNamespace: String, Sendable, Equatable {
    case xlink
    case xml
    case xmlns
}

public struct HTMLAttribute: Sendable, Equatable {
    public var namespace: HTMLAttributeNamespace?
    /// The local name. For an adjusted foreign attribute such as `xlink:href`, this is `href`.
    public var name: String
    public var value: String

    public init(namespace: HTMLAttributeNamespace? = nil, name: String, value: String) {
        self.namespace = namespace
        self.name = name
        self.value = value
    }
}

/// A node of a parsed document. The tree follows the DOM: a document holds an optional
/// document type, comments, and one `html` element. A `template` element keeps its children
/// in `templateContent`, not in `children`, as the DOM does.
public final class HTMLNode {
    public enum Kind: Sendable, Equatable {
        case document
        case documentFragment
        case documentType(name: String, publicID: String, systemID: String)
        case element
        case text
        case comment
    }

    public let kind: Kind
    /// For an element: its namespace. For other nodes: `.html`.
    public internal(set) var namespace: HTMLNamespace
    /// For an element: the local name with the case of the HTML specification. HTML elements
    /// are lowercase. Adjusted SVG names keep their case, for example `linearGradient`.
    public internal(set) var localName: String
    public internal(set) var attributes: [HTMLAttribute]
    /// For a text or comment node: its data.
    public internal(set) var data: String
    public internal(set) weak var parent: HTMLNode?
    public internal(set) var children: [HTMLNode]
    /// For a `template` element in the HTML namespace: the document fragment of its contents.
    public internal(set) var templateContent: HTMLNode?

    /// For an element: the tag of its lowercase name, for fast tests in the tree builder.
    let tag: HTMLTag

    init(
        kind: Kind, namespace: HTMLNamespace = .html, localName: String = "", tag: HTMLTag = .unknown,
        attributes: [HTMLAttribute] = [], data: String = ""
    ) {
        self.kind = kind
        self.namespace = namespace
        self.localName = localName
        self.tag = tag
        self.attributes = attributes
        self.data = data
        self.children = []
        if tag == .template, namespace == .html, case .element = kind {
            templateContent = HTMLNode(kind: .documentFragment)
        }
    }

    /// Whether this is an element in the HTML namespace with this tag.
    @inline(__always)
    func isHTML(_ expected: HTMLTag) -> Bool { tag == expected && namespace == .html }

    public var isElement: Bool { kind == .element }

    /// The value of the first attribute with this name and no namespace.
    public func attribute(_ name: String) -> String? {
        attributes.first { $0.namespace == nil && $0.name == name }?.value
    }

    /// The `textContent` of the DOM: the concatenated data of all descendant text nodes in
    /// tree order. It does not enter template contents.
    public var textContent: String {
        switch kind {
        case .text, .comment:
            return data
        case .documentType:
            return ""
        default:
            var result = ""
            // An explicit stack keeps the depth of the tree out of the call stack.
            var stack = Array(children.reversed())
            while let node = stack.popLast() {
                if node.kind == .text {
                    result += node.data
                } else if !node.children.isEmpty {
                    stack.append(contentsOf: node.children.reversed())
                }
            }
            return result
        }
    }

    /// The element children in tree order.
    public var elementChildren: [HTMLNode] { children.filter(\.isElement) }

    /// The document element when this node is a document.
    public var documentElement: HTMLNode? { children.first(where: \.isElement) }

    /// Removes this node from its parent. A node without a parent stays unchanged.
    public func remove() {
        guard let parent else { return }
        parent.children.removeAll { $0 === self }
        self.parent = nil
    }

    /// The index of a child, searched from the end: the tree builder works near the end.
    func indexOfChild(_ child: HTMLNode) -> Int? {
        var index = children.count - 1
        while index >= 0 {
            if children[index] === child { return index }
            index -= 1
        }
        return nil
    }

    /// Appends a node that has no parent yet.
    @inline(__always)
    func appendNew(_ node: HTMLNode) {
        node.parent = self
        children.append(node)
    }

    /// Removes this node from its parent, searching from the end. The tree builder removes
    /// recent children most of the time.
    func detach() {
        guard let parent else { return }
        var index = parent.children.count - 1
        while index >= 0, parent.children[index] !== self { index -= 1 }
        if index >= 0 { parent.children.remove(at: index) }
        self.parent = nil
    }

    /// Appends a node as the last child. The node leaves its previous parent first.
    func appendChild(_ node: HTMLNode) {
        node.remove()
        node.parent = self
        children.append(node)
    }

    /// Inserts a node before `reference`, or appends it when `reference` is not a child.
    func insertChild(_ node: HTMLNode, before reference: HTMLNode?) {
        node.remove()
        node.parent = self
        if let reference, let index = indexOfChild(reference) {
            children.insert(node, at: index)
        } else {
            children.append(node)
        }
    }

    /// The descendants in tree order, not entering template contents.
    public var descendants: [HTMLNode] {
        var result: [HTMLNode] = []
        func walk(_ node: HTMLNode) {
            for child in node.children {
                result.append(child)
                walk(child)
            }
        }
        walk(self)
        return result
    }
}
