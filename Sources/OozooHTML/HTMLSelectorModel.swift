import Foundation

/// The compiled form of a selector list. Matching walks each complex selector right to left.
struct HTMLSelectorList {
    var complexes: [HTMLComplexSelector]
}

enum HTMLCombinator {
    case descendant, child, nextSibling, subsequentSibling
}

/// Compounds from left to right. Each compound after the first records how it relates to the
/// compound on its left. A relative selector starts with an anchor compound for the `:has` subject.
struct HTMLComplexSelector {
    var compounds: [HTMLCompoundSelector]
}

struct HTMLCompoundSelector {
    /// The relation to the compound on the left. Unused for the first compound.
    var combinator: HTMLCombinator = .descendant
    /// `nil` for `*` or when no type is written.
    var type: HTMLTypeSelector?
    var simples: [HTMLSimpleSelector] = []
}

struct HTMLTypeSelector {
    /// The name as written, for elements outside the HTML namespace.
    var name: String
    /// The ASCII-lowercased name, for HTML elements.
    var lowercasedName: String
}

enum HTMLAttributeOperator {
    case exists, equals, includes, prefix, suffix, substring
}

struct HTMLAttributeSelector {
    var name: String
    var lowercasedName: String
    var comparison: HTMLAttributeOperator
    /// The expected value as UTF-8.
    var value: [UInt8]
    /// The expected value with ASCII letters lowercased, for case-insensitive comparison.
    var foldedValue: [UInt8]
    /// Whether the value compares ASCII case-insensitively on HTML elements.
    var foldsCase: Bool
}

enum HTMLSimpleSelector {
    case id(String)
    case className(String)
    case attribute(HTMLAttributeSelector)
    case matchesAny(HTMLSelectorList)
    case has([HTMLComplexSelector])
    case nthChild(step: Int, offset: Int)
    case scope
    /// The subject of the enclosing `:has()`.
    case anchor
}
