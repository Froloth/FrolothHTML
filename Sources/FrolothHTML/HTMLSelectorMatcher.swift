import Foundation

/// Matches compiled selectors against elements, right to left.
struct HTMLSelectorMatcher {
    /// The node that `:scope` matches.
    let scope: HTMLNode?
    /// The subject of the enclosing `:has()`, for the anchor compound of a relative selector.
    var anchor: HTMLNode?

    init(scope: HTMLNode?, anchor: HTMLNode? = nil) {
        self.scope = scope
        self.anchor = anchor
    }

    func matches(_ list: HTMLSelectorList, _ element: HTMLNode) -> Bool {
        for complex in list.complexes where matches(complex, element) { return true }
        return false
    }

    func matches(_ complex: HTMLComplexSelector, _ element: HTMLNode) -> Bool {
        matches(complex, complex.compounds.count - 1, element)
    }

    private func matches(_ complex: HTMLComplexSelector, _ index: Int, _ element: HTMLNode) -> Bool {
        guard matches(complex.compounds[index], element) else { return false }
        if index == 0 { return true }
        switch complex.compounds[index].combinator {
        case .child:
            guard let parent = element.parent, parent.isElement else { return false }
            return matches(complex, index - 1, parent)
        case .descendant:
            var ancestor = element.parent
            while let node = ancestor, node.isElement {
                if matches(complex, index - 1, node) { return true }
                ancestor = node.parent
            }
            return false
        case .nextSibling:
            guard let previous = Self.previousElementSibling(of: element) else { return false }
            return matches(complex, index - 1, previous)
        case .subsequentSibling:
            return matchesEarlierSibling(complex, index - 1, of: element)
        }
    }

    private func matchesEarlierSibling(_ complex: HTMLComplexSelector, _ index: Int, of element: HTMLNode) -> Bool {
        guard let siblings = element.parent?.children else { return false }
        for sibling in siblings {
            if sibling === element { break }
            if sibling.isElement, matches(complex, index, sibling) { return true }
        }
        return false
    }

    private static func previousElementSibling(of element: HTMLNode) -> HTMLNode? {
        guard let siblings = element.parent?.children else { return nil }
        var previous: HTMLNode?
        for sibling in siblings {
            if sibling === element { return previous }
            if sibling.isElement { previous = sibling }
        }
        return nil
    }

    // MARK: Compounds

    private func matches(_ compound: HTMLCompoundSelector, _ element: HTMLNode) -> Bool {
        if let type = compound.type {
            if element.namespace == .html {
                guard element.localName == type.lowercasedName else { return false }
            } else {
                guard element.localName == type.name else { return false }
            }
        }
        for simple in compound.simples where !matches(simple, element) { return false }
        return true
    }

    private func matches(_ simple: HTMLSimpleSelector, _ element: HTMLNode) -> Bool {
        switch simple {
        case .id(let name):
            return element.attributes.contains { $0.namespace == nil && $0.name == "id" && $0.value == name }
        case .className(let name):
            guard let value = element.attribute("class") else { return false }
            return Self.containsWord(value, name.utf8)
        case .attribute(let selector):
            return matches(selector, element)
        case .matchesAny(let list):
            return matches(list, element)
        case .has(let relatives):
            return relatives.contains { hasMatch($0, element) }
        case .nthChild(let step, let offset):
            return Self.matchesNth(element, step: step, offset: offset)
        case .scope:
            return element === scope
        case .anchor:
            return element === anchor
        }
    }

    private static func matchesNth(_ element: HTMLNode, step: Int, offset: Int) -> Bool {
        var position = 1
        if let siblings = element.parent?.children {
            position = 0
            for sibling in siblings where sibling.isElement {
                position += 1
                if sibling === element { break }
            }
        }
        let distance = position - offset
        if step == 0 { return distance == 0 }
        return distance % step == 0 && distance / step >= 0
    }

    // MARK: Attributes

    private func matches(_ selector: HTMLAttributeSelector, _ element: HTMLNode) -> Bool {
        let isHTML = element.namespace == .html
        let key = isHTML ? selector.lowercasedName : selector.name
        for attribute in element.attributes where attribute.namespace == nil && attribute.name == key {
            if selector.comparison == .exists { return true }
            return Self.matches(selector, attribute.value, folds: isHTML && selector.foldsCase)
        }
        return false
    }

    private static func fold(_ byte: UInt8, _ folds: Bool) -> UInt8 {
        folds && byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
    }

    private static func matches(_ selector: HTMLAttributeSelector, _ value: String, folds: Bool) -> Bool {
        let needle = folds ? selector.foldedValue : selector.value
        // An empty value never matches these operators, as in Selectors Level 4.
        if needle.isEmpty, selector.comparison != .equals { return false }
        let utf8 = value.utf8
        func equal(_ lhs: UInt8, _ rhs: UInt8) -> Bool { fold(lhs, folds) == rhs }
        switch selector.comparison {
        case .exists:
            return true
        case .equals:
            return utf8.count == needle.count && utf8.starts(with: needle, by: equal)
        case .prefix:
            return utf8.starts(with: needle, by: equal)
        case .suffix:
            guard utf8.count >= needle.count else { return false }
            return utf8.dropFirst(utf8.count - needle.count).starts(with: needle, by: equal)
        case .substring:
            var slice = utf8[...]
            while slice.count >= needle.count {
                if slice.starts(with: needle, by: equal) { return true }
                slice = slice.dropFirst()
            }
            return false
        case .includes:
            return containsWord(value, needle, equal: equal)
        }
    }

    private static func containsWord<N: Collection>(
        _ value: String, _ word: N, equal: (UInt8, UInt8) -> Bool = { $0 == $1 }
    ) -> Bool where N.Element == UInt8 {
        if word.isEmpty { return false }
        let utf8 = value.utf8
        var start = utf8.startIndex
        var index = start
        while true {
            let atEnd = index == utf8.endIndex
            if atEnd || isWhitespace(utf8[index]) {
                let candidate = utf8[start..<index]
                if candidate.count == word.count, candidate.starts(with: word, by: equal) { return true }
                if atEnd { return false }
                start = utf8.index(after: index)
            }
            index = utf8.index(after: index)
        }
    }

    private static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0C || byte == 0x0D
    }

    // MARK: :has

    /// Whether a candidate related to `subject` by the leading combinator matches the relative selector.
    private func hasMatch(_ relative: HTMLComplexSelector, _ subject: HTMLNode) -> Bool {
        let inner = HTMLSelectorMatcher(scope: scope, anchor: subject)
        let combinator = relative.compounds[1].combinator
        let isSimple = relative.compounds.count == 2
        switch combinator {
        case .child where isSimple:
            return subject.children.contains { $0.isElement && inner.matches(relative, $0) }
        case .descendant, .child:
            return Self.anyDescendantElement(of: subject) { inner.matches(relative, $0) }
        case .nextSibling where isSimple:
            guard let next = Self.nextElementSibling(of: subject) else { return false }
            return inner.matches(relative, next)
        case .nextSibling, .subsequentSibling:
            guard let siblings = subject.parent?.children,
                  let index = siblings.firstIndex(where: { $0 === subject }) else { return false }
            for sibling in siblings[(index + 1)...] where sibling.isElement {
                if inner.matches(relative, sibling) { return true }
                if !isSimple, Self.anyDescendantElement(of: sibling, { inner.matches(relative, $0) }) { return true }
            }
            return false
        }
    }

    private static func nextElementSibling(of element: HTMLNode) -> HTMLNode? {
        guard let siblings = element.parent?.children,
              let index = siblings.firstIndex(where: { $0 === element }) else { return nil }
        return siblings[(index + 1)...].first { $0.isElement }
    }

    /// Visits the descendant elements in tree order, without recursion, until `body` returns true.
    static func anyDescendantElement(of root: HTMLNode, _ body: (HTMLNode) -> Bool) -> Bool {
        var stack: [(node: HTMLNode, next: Int)] = [(root, 0)]
        while let top = stack.last {
            guard top.next < top.node.children.count else {
                stack.removeLast()
                continue
            }
            stack[stack.count - 1].next += 1
            let child = top.node.children[top.next]
            guard child.isElement else { continue }
            if body(child) { return true }
            stack.append((child, 0))
        }
        return false
    }
}
