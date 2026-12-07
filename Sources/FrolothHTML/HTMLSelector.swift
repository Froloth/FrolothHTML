import Foundation

public enum HTMLSelectorError: Error, Equatable {
    /// The selector is valid CSS but uses a feature outside the supported list.
    case unsupported(String)
    /// The selector is not valid CSS.
    case invalid(String)
}

/// Compiled selectors by source string. Later units call the same selectors many times per page.
private final class HTMLSelectorCache: @unchecked Sendable {
    static let shared = HTMLSelectorCache()
    private let lock = NSLock()
    private var entries: [String: HTMLSelectorList] = [:]
    private let limit = 512

    func compiled(_ selector: String) throws -> HTMLSelectorList {
        lock.lock()
        let cached = entries[selector]
        lock.unlock()
        if let cached { return cached }
        let list = try HTMLSelectorParser.compile(selector)
        lock.lock()
        if entries.count >= limit { entries.removeAll(keepingCapacity: true) }
        entries[selector] = list
        lock.unlock()
        return list
    }
}

/// CSS selector matching over `HTMLNode` trees (spec AC-21.1, AC-22.2).
///
/// Supported features, and nothing else:
/// - Selector lists separated by commas
/// - Combinators: descendant (whitespace), `>`, `+`, `~`
/// - Type selectors (ASCII case-insensitive for HTML elements) and `*`
/// - `#id` and `.class`
/// - Attribute selectors `[a]`, `[a=v]`, `[a~=v]`, `[a^=v]`, `[a$=v]`, `[a*=v]`, with quoted or bare values
/// - `:is(<selector list>)`, `:has(<relative selector list>)`, `:nth-child(An+B)` including `odd` and `even`,
///   and `:scope`
///
/// Any other pseudo-class, any pseudo-element, a namespace prefix, or an attribute flag
/// throws `HTMLSelectorError.unsupported`. Malformed syntax throws `HTMLSelectorError.invalid`.
/// `:scope` is the node the query runs on; on a document it matches the document element.
/// Queries do not enter template contents.
public extension HTMLNode {
    /// The matching descendant elements in tree order.
    func querySelectorAll(_ selector: String) throws -> [HTMLNode] {
        let list = try HTMLSelectorCache.shared.compiled(selector)
        let matcher = HTMLSelectorMatcher(scope: selectorScope)
        var result: [HTMLNode] = []
        _ = HTMLSelectorMatcher.anyDescendantElement(of: self) { element in
            if matcher.matches(list, element) { result.append(element) }
            return false
        }
        return result
    }

    func querySelector(_ selector: String) throws -> HTMLNode? {
        let list = try HTMLSelectorCache.shared.compiled(selector)
        let matcher = HTMLSelectorMatcher(scope: selectorScope)
        var found: HTMLNode?
        _ = HTMLSelectorMatcher.anyDescendantElement(of: self) { element in
            guard matcher.matches(list, element) else { return false }
            found = element
            return true
        }
        return found
    }

    /// Whether this element matches the selector.
    func matches(_ selector: String) throws -> Bool {
        let list = try HTMLSelectorCache.shared.compiled(selector)
        return isElement && HTMLSelectorMatcher(scope: self).matches(list, self)
    }

    /// This element or its nearest ancestor element that matches the selector.
    func closest(_ selector: String) throws -> HTMLNode? {
        let list = try HTMLSelectorCache.shared.compiled(selector)
        let matcher = HTMLSelectorMatcher(scope: self)
        var node: HTMLNode? = self
        while let current = node, current.isElement {
            if matcher.matches(list, current) { return current }
            node = current.parent
        }
        return nil
    }

    /// The node `:scope` matches for a query on this node.
    private var selectorScope: HTMLNode? {
        kind == .document ? documentElement : self
    }
}
