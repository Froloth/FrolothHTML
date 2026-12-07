import Foundation

// DOM operations for a document without a browsing context.

extension HTMLNode {
    // MARK: Creation

    /// `document.createElement(name)` of an HTML document: the name is lowercase.
    public static func makeElement(_ name: String, attributes: [HTMLAttribute] = []) -> HTMLNode {
        let lowered = name.lowercased()
        return HTMLNode(
            kind: .element, namespace: .html, localName: lowered, tag: HTMLTag.lookup(lowered), attributes: attributes
        )
    }

    public static func makeText(_ data: String) -> HTMLNode {
        HTMLNode(kind: .text, data: data)
    }

    public static func makeFragment() -> HTMLNode {
        HTMLNode(kind: .documentFragment)
    }

    // MARK: Attributes

    public func hasAttribute(_ name: String) -> Bool {
        attributes.contains { $0.namespace == nil && $0.name == name }
    }

    /// `setAttribute(name, value)` for a lowercase name.
    public func setAttribute(_ name: String, _ value: String) {
        if let index = attributes.firstIndex(where: { $0.namespace == nil && $0.name == name }) {
            attributes[index].value = value
        } else {
            attributes.append(HTMLAttribute(name: name, value: value))
        }
    }

    /// `removeAttribute(name)` for a lowercase name.
    public func removeAttribute(_ name: String) {
        guard !attributes.isEmpty else { return }
        attributes.removeAll { $0.namespace == nil && $0.name == name }
    }

    private static let classSeparators: Set<Unicode.Scalar> = [" ", "\t", "\n", "\u{0C}", "\r"]

    /// `classList`: the class tokens, split at ASCII whitespace, in order.
    public var classTokens: [String] {
        guard let value = attribute("class") else { return [] }
        return value.unicodeScalars.split(whereSeparator: { Self.classSeparators.contains($0) }).map {
            String(String.UnicodeScalarView($0))
        }
    }

    /// Whether the `class` attribute has this token. The tokens are split at ASCII whitespace. The comparison is on
    /// UTF-8 bytes without a copy, because the callers test every element of a page.
    public func hasClass(_ name: String) -> Bool {
        guard let value = attribute("class") else { return false }
        var target = name
        return target.withUTF8 { word in
            guard !word.isEmpty else { return false }
            var value = value
            return value.withUTF8 { bytes in
                var start = 0
                var index = 0
                while index <= bytes.count {
                    let atEnd = index == bytes.count
                    if atEnd || Self.isClassSeparator(bytes[index]) {
                        if index - start == word.count, Self.equal(bytes, start, word) { return true }
                        start = index + 1
                    }
                    index += 1
                }
                return false
            }
        }
    }

    @inline(__always)
    private static func isClassSeparator(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0C || byte == 0x0D
    }

    @inline(__always)
    private static func equal(
        _ bytes: UnsafeBufferPointer<UInt8>, _ start: Int, _ word: UnsafeBufferPointer<UInt8>
    ) -> Bool {
        var offset = 0
        while offset < word.count {
            if bytes[start + offset] != word[offset] { return false }
            offset += 1
        }
        return true
    }

    /// Whether this is an element with this local name in any namespace, as a CSS type selector matches.
    public func isNamed(_ name: String) -> Bool {
        kind == .element && localName == name
    }

    // MARK: Tree changes

    /// `parent.append(node)`: the node leaves its old parent first.
    public func append(_ node: HTMLNode) {
        appendChild(node)
    }

    /// `parent.append(...nodes)`.
    public func append(contentsOf nodes: [HTMLNode]) {
        for node in nodes { appendChild(node) }
    }

    /// `parent.prepend(node)`.
    public func prepend(_ node: HTMLNode) {
        node.remove()
        node.parent = self
        children.insert(node, at: 0)
    }

    /// `parent.replaceChildren(...nodes)`.
    public func replaceChildren(with nodes: [HTMLNode]) {
        for child in children { child.parent = nil }
        children = []
        append(contentsOf: nodes)
    }

    /// `node.replaceWith(...nodes)`. A node without a parent stays as it is. A replacement node may be a
    /// child of this node, as in `node.replaceWith(...node.childNodes)`.
    public func replaceWith(_ nodes: [HTMLNode]) {
        guard let parent else { return }
        let replacements = nodes.filter { $0 !== self }
        for node in replacements { node.remove() }
        guard let index = parent.indexOfChild(self) else {
            for node in replacements { parent.appendChild(node) }
            return
        }
        for node in replacements { node.parent = parent }
        parent.children.replaceSubrange(index...index, with: replacements)
        self.parent = nil
    }

    public func replaceWith(_ node: HTMLNode) {
        replaceWith([node])
    }

    // MARK: Navigation

    /// `previousSibling`.
    public var previousSibling: HTMLNode? {
        guard let parent, let index = parent.indexOfChild(self), index > 0 else { return nil }
        return parent.children[index - 1]
    }

    /// `nextSibling`.
    public var nextSibling: HTMLNode? {
        guard let parent, let index = parent.indexOfChild(self), index + 1 < parent.children.count else { return nil }
        return parent.children[index + 1]
    }

    /// `nextElementSibling`.
    public var nextElementSibling: HTMLNode? {
        guard let parent, let index = parent.indexOfChild(self) else { return nil }
        return parent.children[(index + 1)...].first { $0.isElement }
    }

    /// `parentElement`.
    public var parentElement: HTMLNode? {
        guard let parent, parent.isElement else { return nil }
        return parent
    }

    /// The element descendants in tree order, without recursion and without template contents.
    public func descendantElements() -> [HTMLNode] {
        var result: [HTMLNode] = []
        var stack: [(node: HTMLNode, next: Int)] = [(self, 0)]
        while let top = stack.last {
            guard top.next < top.node.children.count else {
                stack.removeLast()
                continue
            }
            stack[stack.count - 1].next += 1
            let child = top.node.children[top.next]
            guard child.isElement else { continue }
            result.append(child)
            if !child.children.isEmpty { stack.append((child, 0)) }
        }
        return result
    }

    // MARK: Documents

    /// `document.head`: the first `head` child of the document element.
    public var headElement: HTMLNode? {
        documentElement?.children.first { $0.isElement && $0.namespace == .html && $0.localName == "head" }
    }

    /// `document.body`: the first `body` or `frameset` child of the document element.
    public var bodyElement: HTMLNode? {
        documentElement?.children.first {
            $0.isElement && $0.namespace == .html && ($0.localName == "body" || $0.localName == "frameset")
        }
    }

    /// `document.title`: the data of the text children of the first HTML `title` element in tree order, with
    /// ASCII white space stripped and collapsed.
    public var documentTitle: String {
        var title: HTMLNode?
        var stack: [(node: HTMLNode, next: Int)] = [(self, 0)]
        search: while let top = stack.last {
            guard top.next < top.node.children.count else {
                stack.removeLast()
                continue
            }
            stack[stack.count - 1].next += 1
            let child = top.node.children[top.next]
            guard child.isElement else { continue }
            if child.namespace == .html, child.localName == "title" {
                title = child
                break search
            }
            if !child.children.isEmpty { stack.append((child, 0)) }
        }
        guard let title else { return "" }
        var text = ""
        for child in title.children where child.kind == .text { text += child.data }
        var output = String.UnicodeScalarView()
        var pendingSpace = false
        for scalar in text.unicodeScalars {
            if scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\u{0C}" || scalar == "\r" {
                pendingSpace = !output.isEmpty
            } else {
                if pendingSpace { output.append(" ") }
                pendingSpace = false
                output.append(scalar)
            }
        }
        return String(output)
    }

    // MARK: Text

    /// The length of `textContent` in UTF-16 code units, counted without building the string.
    public var textContentLength: Int {
        switch kind {
        case .text, .comment: return data.utf16.count
        case .documentType: return 0
        default: break
        }
        var length = 0
        var stack: [HTMLNode] = [self]
        while let node = stack.popLast() {
            for child in node.children {
                if child.kind == .text { length += child.data.utf16.count } else { stack.append(child) }
            }
        }
        return length
    }

    // MARK: Cloning

    /// `cloneNode(true)`: a copy of the subtree without a parent. A `template` element copies its contents.
    public func deepCopy() -> HTMLNode {
        let copy = shallowCopy()
        var stack: [(source: HTMLNode, copy: HTMLNode)] = [(self, copy)]
        if let content = templateContent { copy.templateContent = content.deepCopy() }
        while let (source, target) = stack.popLast() {
            target.children.reserveCapacity(source.children.count)
            for child in source.children {
                let childCopy = child.shallowCopy()
                childCopy.parent = target
                target.children.append(childCopy)
                if let content = child.templateContent { childCopy.templateContent = content.deepCopy() }
                if !child.children.isEmpty { stack.append((child, childCopy)) }
            }
        }
        return copy
    }

    /// `cloneNode(false)`.
    public func shallowCopy() -> HTMLNode {
        HTMLNode(kind: kind, namespace: namespace, localName: localName, tag: tag, attributes: attributes, data: data)
    }
}
