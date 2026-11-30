import Foundation

// The list of active formatting elements and the adoption agency algorithm (WHATWG HTML §13.2.4.3, §13.2.6.4.7).
extension HTMLTreeBuilder {
    func isSpecial(_ node: HTMLNode) -> Bool {
        switch node.namespace {
        case .html: node.tag.isSpecialHTML
        case .mathML: node.tag.isMathMLTextPoint || node.tag == .annotationXML
        case .svg: node.tag == .foreignObject || node.tag == .desc || node.tag == .title
        }
    }

    func pushMarker() { formatting.append(nil) }

    func clearFormattingToMarker() {
        while let entry = formatting.popLast() {
            if entry == nil { break }
        }
    }

    private func sameAttributes(_ first: HTMLNode, _ second: HTMLNode) -> Bool {
        guard first.attributes.count == second.attributes.count else { return false }
        return first.attributes.allSatisfy { attribute in second.attributes.contains(attribute) }
    }

    /// Pushes onto the list of active formatting elements, with the Noah's Ark clause.
    func pushFormatting(_ element: HTMLNode) {
        var count = 0
        var earliest = -1
        var index = formatting.count - 1
        while index >= 0, let entry = formatting[index] {
            if entry.tag == element.tag, entry.localName == element.localName, sameAttributes(entry, element) {
                count += 1
                earliest = index
            }
            index -= 1
        }
        if count >= 3 { formatting.remove(at: earliest) }
        formatting.append(element)
    }

    func clone(_ node: HTMLNode) -> HTMLNode {
        HTMLNode(
            kind: .element, namespace: node.namespace, localName: node.localName, tag: node.tag,
            attributes: node.attributes
        )
    }

    func formattingIndex(of node: HTMLNode) -> Int? {
        var index = formatting.count - 1
        while index >= 0 {
            if formatting[index] === node { return index }
            index -= 1
        }
        return nil
    }

    func reconstructFormatting() {
        guard !formatting.isEmpty, let lastEntry = formatting[formatting.count - 1],
              stackIndex(of: lastEntry) == nil else { return }
        var index = formatting.count - 1
        while index > 0, let previous = formatting[index - 1], stackIndex(of: previous) == nil { index -= 1 }
        while index < formatting.count {
            guard let old = formatting[index] else { break }
            let element = clone(old)
            insert(element, at: insertionLocation())
            stack.append(element)
            formatting[index] = element
            index += 1
        }
    }

    /// The adoption agency algorithm. Returns `false` when the caller runs the steps of
    /// "any other end tag".
    func runAdoptionAgency(_ subject: HTMLTag) -> Bool {
        if let node = stack.last, node.isHTML(subject), formattingIndex(of: node) == nil {
            stack.removeLast()
            return true
        }
        for _ in 0..<8 {
            var found = formatting.count - 1
            while found >= 0, let entry = formatting[found], entry.tag != subject { found -= 1 }
            guard found >= 0, let formattingElement = formatting[found] else { return false }
            guard let stackPosition = stackIndex(of: formattingElement) else {
                formatting.remove(at: found)
                return true
            }
            if !has(node: formattingElement) { return true }
            guard let furthestIndex = (stackPosition + 1..<stack.count).first(where: { isSpecial(stack[$0]) }) else {
                stack.removeSubrange(stackPosition...)
                formatting.remove(at: found)
                return true
            }
            adopt(formattingElement, stackPosition: stackPosition, furthestIndex: furthestIndex, listIndex: found)
        }
        return true
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func adopt(_ formattingElement: HTMLNode, stackPosition: Int, furthestIndex: Int, listIndex: Int) {
        let furthestBlock = stack[furthestIndex]
        let commonAncestor = stack[stackPosition - 1]
        var bookmark = listIndex
        var lastNode = furthestBlock
        var nodeIndex = furthestIndex
        var inner = 0
        while true {
            inner += 1
            nodeIndex -= 1
            let node = stack[nodeIndex]
            if node === formattingElement { break }
            var entryIndex = formattingIndex(of: node)
            if inner > 3, let found = entryIndex {
                formatting.remove(at: found)
                if found < bookmark { bookmark -= 1 }
                entryIndex = nil
            }
            guard let entry = entryIndex else {
                stack.remove(at: nodeIndex)
                continue
            }
            let replacement = clone(node)
            formatting[entry] = replacement
            stack[nodeIndex] = replacement
            if lastNode === furthestBlock { bookmark = entry + 1 }
            lastNode.detach()
            replacement.appendNew(lastNode)
            lastNode = replacement
        }
        lastNode.detach()
        insert(lastNode, at: insertionLocation(overrideTarget: commonAncestor))
        let replacement = clone(formattingElement)
        replacement.children = furthestBlock.children
        for child in replacement.children { child.parent = replacement }
        furthestBlock.children = []
        furthestBlock.appendNew(replacement)
        if let old = formattingIndex(of: formattingElement) {
            formatting.remove(at: old)
            if old < bookmark { bookmark -= 1 }
        }
        formatting.insert(replacement, at: bookmark)
        if let old = stackIndex(of: formattingElement) { stack.remove(at: old) }
        if let block = stackIndex(of: furthestBlock) { stack.insert(replacement, at: block + 1) }
    }
}
