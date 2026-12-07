import Foundation

/// The stack of open elements. Besides the nodes, it counts the HTML elements of each tag, so
/// that "has an element in scope" answers `false` at once when no such element is open. That
/// keeps deeply nested documents from costing a scan of the whole stack for every start tag.
struct HTMLOpenElements {
    private var nodes: [HTMLNode] = []
    private var counts = [Int32](repeating: 0, count: HTMLTag.allCases.count)

    init() {}

    init(_ initial: [HTMLNode]) {
        for node in initial { append(node) }
    }

    var count: Int { nodes.count }
    var last: HTMLNode? { nodes.last }

    subscript(index: Int) -> HTMLNode {
        get { nodes[index] }
        set {
            uncount(nodes[index])
            nodes[index] = newValue
            countNode(newValue)
        }
    }

    /// Whether at least one HTML element with this tag is open.
    func hasOpen(_ tag: HTMLTag) -> Bool { counts[Int(tag.rawValue)] > 0 }

    mutating func append(_ node: HTMLNode) {
        nodes.append(node)
        countNode(node)
    }

    @discardableResult
    mutating func removeLast() -> HTMLNode {
        let node = nodes.removeLast()
        uncount(node)
        return node
    }

    mutating func popLast() -> HTMLNode? {
        nodes.isEmpty ? nil : removeLast()
    }

    mutating func remove(at index: Int) {
        uncount(nodes[index])
        nodes.remove(at: index)
    }

    mutating func insert(_ node: HTMLNode, at index: Int) {
        nodes.insert(node, at: index)
        countNode(node)
    }

    mutating func removeSubrange(_ range: PartialRangeFrom<Int>) {
        for node in nodes[range] { uncount(node) }
        nodes.removeSubrange(range)
    }

    func contains(where predicate: (HTMLNode) -> Bool) -> Bool {
        nodes.contains(where: predicate)
    }

    private mutating func countNode(_ node: HTMLNode) {
        if node.namespace == .html { counts[Int(node.tag.rawValue)] += 1 }
    }

    private mutating func uncount(_ node: HTMLNode) {
        if node.namespace == .html { counts[Int(node.tag.rawValue)] -= 1 }
    }
}
