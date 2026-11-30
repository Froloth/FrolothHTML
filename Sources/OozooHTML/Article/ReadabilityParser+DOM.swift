// This file is part of the Swift port of Mozilla Readability 0.6.0 (https://github.com/mozilla/readability,
// tag 0.6.0, commit 04fd32f72b448c12b02ba6c40928b67e510bac49), plan N5 and ADR-0004.
// Changes: the DOM calls of `Readability.js` (`nextElementSibling`, `replaceChild`, `getElementsByTagName`,
// `className`, `getAttribute`, `_setNodeTag`, and others) became helpers on the `HTMLNode` tree. A DOM
// keeps sibling links, so `nextElementSibling` is constant time; this tree keeps an array of children, so the
// parser remembers the last index of each parent.
//
// Readability is
//
//   Copyright (c) 2010 Arc90 Inc
//
//   Licensed under the Apache License, Version 2.0 (the "License");
//   you may not use this file except in compliance with the License.
//   You may obtain a copy of the License at
//
//       http://www.apache.org/licenses/LICENSE-2.0
//
//   Unless required by applicable law or agreed to in writing, software
//   distributed under the License is distributed on an "AS IS" BASIS,
//   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//   See the License for the specific language governing permissions and
//   limitations under the License.

import Foundation

// MARK: Navigation

extension ReadabilityParser {
    /// The index of the node among the children of its parent. The search starts at the last known index.
    func childIndex(of node: HTMLNode, in parent: HTMLNode) -> Int? {
        let children = parent.children
        guard !children.isEmpty else { return nil }
        let key = ObjectIdentifier(parent)
        let hint = min(indexHints[key] ?? 0, children.count - 1)
        if children[hint] === node { return hint }
        var offset = 1
        while hint + offset < children.count || hint - offset >= 0 {
            for index in [hint + offset, hint - offset] where index >= 0 && index < children.count {
                if children[index] === node {
                    indexHints[key] = index
                    return index
                }
            }
            offset += 1
        }
        return nil
    }

    func firstElementChild(_ node: HTMLNode) -> HTMLNode? {
        node.children.first { $0.isElement }
    }

    /// `node.nextSibling`.
    func nextSibling(_ node: HTMLNode) -> HTMLNode? {
        guard let parent = node.parent, let index = childIndex(of: node, in: parent),
              index + 1 < parent.children.count else { return nil }
        return parent.children[index + 1]
    }

    /// `node.nextElementSibling`.
    func nextElementSibling(_ node: HTMLNode) -> HTMLNode? {
        guard let parent = node.parent, var index = childIndex(of: node, in: parent) else { return nil }
        let children = parent.children
        index += 1
        while index < children.count {
            if children[index].isElement { return children[index] }
            index += 1
        }
        return nil
    }

    /// `node.previousElementSibling`.
    func previousElementSibling(_ node: HTMLNode) -> HTMLNode? {
        guard let parent = node.parent, var index = childIndex(of: node, in: parent) else { return nil }
        let children = parent.children
        index -= 1
        while index >= 0 {
            if children[index].isElement { return children[index] }
            index -= 1
        }
        return nil
    }

    /// `_getNextNode(node, ignoreSelfAndKids)`: the next element in depth-first order.
    func getNextNode(_ start: HTMLNode, ignoreSelfAndKids: Bool = false) -> HTMLNode? {
        if !ignoreSelfAndKids, let child = firstElementChild(start) { return child }
        if let sibling = nextElementSibling(start) { return sibling }
        var node: HTMLNode? = start
        repeat {
            node = node?.parent
        } while node != nil && nextElementSibling(node!) == nil
        return node.flatMap { nextElementSibling($0) }
    }

    /// `_getNodeAncestors(node, maxDepth)`: the parent chain, nearest first, up to `maxDepth` when it is not 0.
    func ancestors(of node: HTMLNode, maxDepth: Int = 0) -> [HTMLNode] {
        var result: [HTMLNode] = []
        var current = node
        while let parent = current.parent {
            result.append(parent)
            if maxDepth != 0, result.count == maxDepth { break }
            current = parent
        }
        return result
    }

    /// `_hasAncestorTag(node, tagName, maxDepth, filterFn)`. A negative `maxDepth` means no limit.
    func hasAncestorTag(
        _ start: HTMLNode, _ name: String, maxDepth: Int = 3, filter: ((HTMLNode) -> Bool)? = nil
    ) -> Bool {
        var depth = 0
        var node = start
        while let parent = node.parent {
            if maxDepth > 0, depth > maxDepth { return false }
            if isHTMLElement(parent, name), filter?(parent) ?? true { return true }
            node = parent
            depth += 1
        }
        return false
    }
}

// MARK: Mutation

extension ReadabilityParser {
    /// `node.remove()`. A node without a parent stays unchanged.
    func removeFromParent(_ node: HTMLNode) {
        guard let parent = node.parent else { return }
        invalidateStats(from: parent)
        if let index = childIndex(of: node, in: parent) {
            parent.children.remove(at: index)
            indexHints[ObjectIdentifier(parent)] = index
        }
        node.parent = nil
    }

    /// `parent.appendChild(child)`: the child leaves its old parent first.
    func appendChild(_ parent: HTMLNode, _ child: HTMLNode) {
        removeFromParent(child)
        invalidateStats(from: parent)
        child.parent = parent
        parent.children.append(child)
    }

    /// `parent.replaceChild(newChild, oldChild)`: the new child takes the place of the old one.
    func replaceChild(_ newChild: HTMLNode, with oldChild: HTMLNode) {
        guard let parent = oldChild.parent else { return }
        invalidateStats(from: parent)
        if newChild !== oldChild { removeFromParent(newChild) }
        guard newChild !== oldChild, let index = childIndex(of: oldChild, in: parent) else { return }
        parent.children[index] = newChild
        newChild.parent = parent
        oldChild.parent = nil
        indexHints[ObjectIdentifier(parent)] = index
    }

    /// `document.createElement(name)` in an HTML document.
    func createElement(_ name: String) -> HTMLNode {
        let lowered = name.lowercased()
        return HTMLNode(kind: .element, namespace: .html, localName: lowered, tag: HTMLTag.lookup(lowered))
    }

    func createTextNode(_ text: String) -> HTMLNode {
        HTMLNode(kind: .text, data: text)
    }

    /// Moves all children of a node to the end of another node, which has none yet.
    func moveChildren(from source: HTMLNode, to target: HTMLNode) {
        invalidateStats(from: source)
        invalidateStats(from: target)
        target.children = source.children
        for child in target.children { child.parent = target }
        source.children = []
    }

    /// `_setNodeTag(node, tag)`: a new element takes the children, the attributes, and the score.
    @discardableResult
    func setNodeTag(_ node: HTMLNode, _ tag: String) -> HTMLNode {
        let replacement = createElement(tag)
        moveChildren(from: node, to: replacement)
        replaceChild(replacement, with: node)
        replacement.attributes = node.attributes
        if let score = scores.removeValue(forKey: ObjectIdentifier(node)) {
            scores[ObjectIdentifier(replacement)] = Score(node: replacement, value: score.value)
        }
        return replacement
    }

    /// `node.cloneNode(true)`: a `template` element copies its contents too.
    func deepClone(_ node: HTMLNode) -> HTMLNode {
        node.deepCopy()
    }
}

// MARK: Elements and attributes

extension ReadabilityParser {
    /// Whether the node is an HTML element with this lowercase name: `node.tagName === NAME`.
    func isHTMLElement(_ node: HTMLNode, _ name: String) -> Bool {
        node.namespace == .html && node.isElement && node.localName == name
    }

    func isHTMLElement(_ node: HTMLNode, in matcher: TagMatcher) -> Bool {
        node.namespace == .html && node.isElement && matcher.matches(node)
    }

    func hasAttribute(_ node: HTMLNode, _ name: String) -> Bool {
        node.attributes.contains { $0.namespace == nil && $0.name == name }
    }

    /// `node.setAttribute(name, value)` for a lowercase name.
    func setAttribute(_ node: HTMLNode, _ name: String, _ value: String) {
        if let index = node.attributes.firstIndex(where: { $0.namespace == nil && $0.name == name }) {
            node.attributes[index].value = value
        } else {
            node.attributes.append(HTMLAttribute(name: name, value: value))
        }
    }

    func removeAttribute(_ node: HTMLNode, _ name: String) {
        guard !node.attributes.isEmpty else { return }
        node.attributes.removeAll { $0.namespace == nil && $0.name == name }
    }

    /// `node.className` as a string, or nil for an SVG element: its `className` is an `SVGAnimatedString` object.
    func classNameString(_ node: HTMLNode) -> String? {
        node.namespace == .svg ? nil : (node.attribute("class") ?? "")
    }

    /// `node.className + " " + node.id`.
    func matchString(_ node: HTMLNode) -> String {
        let name = classNameString(node) ?? "[object SVGAnimatedString]"
        return name + " " + (node.attribute("id") ?? "")
    }

    /// `node.getElementsByTagName(name)` and `querySelectorAll(name)` for lowercase names: the descendants
    /// in tree order, in any namespace.
    func descendants(of root: HTMLNode, named names: Set<String>) -> [HTMLNode] {
        let matcher = TagMatcher(names)
        var result: [HTMLNode] = []
        walkElements(root) { element in
            if matcher.matches(element) { result.append(element) }
            return true
        }
        return result
    }

    func descendants(of root: HTMLNode, named name: String) -> [HTMLNode] {
        descendants(of: root, named: [name])
    }

    func firstDescendant(of root: HTMLNode, named name: String) -> HTMLNode? {
        let matcher = TagMatcher([name])
        var found: HTMLNode?
        walkElements(root) { element in
            if matcher.matches(element) { found = element }
            return found == nil
        }
        return found
    }

    func countDescendants(of root: HTMLNode, named name: String) -> Int {
        let matcher = TagMatcher([name])
        var count = 0
        walkElements(root) { element in
            if matcher.matches(element) { count += 1 }
            return true
        }
        return count
    }

    /// What a walk does after it visited an element.
    enum WalkStep {
        case descend
        case skipChildren
        case stop
    }

    /// Calls `body` for each descendant element of `root` in tree order, until it returns false.
    /// The walk keeps its own stack, so the depth of the tree does not matter. `body` must not change the
    /// tree.
    func walkElements(_ root: HTMLNode, _ body: (HTMLNode) -> Bool) {
        walkElements(root, step: { body($0) ? WalkStep.descend : WalkStep.stop })
    }

    /// The walk of `walkElements(_:_:)`, where the visit decides whether the walk enters the children. The visit
    /// may remove the element that it gets, because the walk keeps its own copy of the children of each parent.
    /// The nodes stay alive through the tree that `root` holds, so the walk does not count references: the count
    /// of a node that a child holds with a weak reference goes through a slow path.
    func walkElements(_ root: HTMLNode, step body: (HTMLNode) -> WalkStep) {
        var stack: [(children: [HTMLNode], next: Int)] = [(root.children, 0)]
        while let top = stack.last {
            if top.next >= top.children.count {
                stack.removeLast()
                continue
            }
            stack[stack.count - 1].next = top.next + 1
            let unretained = Unmanaged.passUnretained(top.children[top.next])
            let keepGoing = unretained._withUnsafeGuaranteedRef { child -> Bool in
                guard child.isElement else { return true }
                switch body(child) {
                case .stop: return false
                case .skipChildren: return true
                case .descend:
                    if !child.children.isEmpty { stack.append((child.children, 0)) }
                    return true
                }
            }
            if !keepGoing { return }
        }
    }
}

extension ReadabilityParser {
    /// The depth-first walk of `_getNextNode` for a visit that changes the tree. `visit` gets an element and
    /// returns the element whose children the walk enters next, or nil to skip the children. The visit may
    /// remove the element, replace it by another element at the same place, and change its own children. It must
    /// not change the children of any other node. The walk reads the children of a node after the visit of
    /// that node, and the children of the parent as they were when the walk entered it.
    func walkMutating(_ root: HTMLNode, _ visit: (HTMLNode) -> HTMLNode?) {
        var stack: [(children: [HTMLNode], next: Int)] = []
        if let target = visit(root) { stack.append((target.children, 0)) }
        while let top = stack.last {
            if top.next >= top.children.count {
                stack.removeLast()
                continue
            }
            stack[stack.count - 1].next = top.next + 1
            let child = top.children[top.next]
            guard child.isElement, let target = visit(child) else { continue }
            stack.append((target.children, 0))
        }
    }
}

/// A set of element names that is tested with the tag of the node, because hashing a string for each node of a
/// large tree is slow. The tag of an element depends on its local name only, not on its namespace.
struct TagMatcher {
    private var tags = [Bool](repeating: false, count: HTMLTag.allCases.count)
    private var others: [String] = []

    init(_ names: some Collection<String>) {
        for name in names {
            let tag = HTMLTag.lookup(name)
            if tag == .unknown { others.append(name) } else { tags[Int(tag.rawValue)] = true }
        }
    }

    @inline(__always)
    func matches(_ node: HTMLNode) -> Bool {
        let tag = node.tag
        if tag != .unknown { return tags[Int(tag.rawValue)] }
        return !others.isEmpty && others.contains(node.localName)
    }
}
