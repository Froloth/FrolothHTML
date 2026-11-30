import Foundation

/// Compiles a selector string. It throws `unsupported` for valid CSS outside the supported
/// list and `invalid` for malformed syntax. Both carry the full selector string.
struct HTMLSelectorParser {
    let source: String
    let bytes: [UInt8]
    var position = 0

    static func compile(_ selector: String) throws -> HTMLSelectorList {
        var parser = HTMLSelectorParser(source: selector)
        let complexes = try parser.parseList(relative: false, nested: false)
        return HTMLSelectorList(complexes: complexes)
    }

    init(source: String) {
        self.source = source
        self.bytes = Array(source.utf8)
    }

    var invalid: HTMLSelectorError { .invalid(source) }
    var unsupported: HTMLSelectorError { .unsupported(source) }
    var peek: UInt8? { position < bytes.count ? bytes[position] : nil }

    func peek(at offset: Int) -> UInt8? {
        position + offset < bytes.count ? bytes[position + offset] : nil
    }

    @discardableResult
    private mutating func skipWhitespace() -> Bool {
        let start = position
        while let byte = peek, HTMLSelectorSyntax.isWhitespace(byte) { position += 1 }
        return position > start
    }

    // MARK: Lists and complex selectors

    private mutating func parseList(relative: Bool, nested: Bool) throws -> [HTMLComplexSelector] {
        var result: [HTMLComplexSelector] = []
        if nested {
            skipWhitespace()
            if peek == UInt8(ascii: ")") {
                position += 1
                return result
            }
        }
        while true {
            result.append(try parseComplex(relative: relative))
            skipWhitespace()
            switch peek {
            case UInt8(ascii: ","):
                position += 1
            case UInt8(ascii: ")") where nested:
                position += 1
                return result
            case nil:
                return result
            default:
                throw invalid
            }
        }
    }

    private mutating func parseCombinator() -> HTMLCombinator? {
        let combinator: HTMLCombinator
        switch peek {
        case UInt8(ascii: ">"): combinator = .child
        case UInt8(ascii: "+"): combinator = .nextSibling
        case UInt8(ascii: "~"): combinator = .subsequentSibling
        default: return nil
        }
        position += 1
        return combinator
    }

    private mutating func parseComplex(relative: Bool) throws -> HTMLComplexSelector {
        skipWhitespace()
        var compounds: [HTMLCompoundSelector] = []
        var pending: HTMLCombinator = .descendant
        if let leading = parseCombinator() {
            guard relative else { throw invalid }
            pending = leading
            skipWhitespace()
        }
        if relative {
            compounds.append(HTMLCompoundSelector(simples: [.anchor]))
        }
        while true {
            var compound = try parseCompound()
            compound.combinator = pending
            compounds.append(compound)
            let hadWhitespace = skipWhitespace()
            if let combinator = parseCombinator() {
                pending = combinator
                skipWhitespace()
            } else if peek == nil || peek == UInt8(ascii: ",") || peek == UInt8(ascii: ")") {
                return HTMLComplexSelector(compounds: compounds)
            } else if hadWhitespace {
                pending = .descendant
            } else {
                throw invalid
            }
        }
    }

    // MARK: Compound selectors

    private mutating func parseCompound() throws -> HTMLCompoundSelector {
        var compound = HTMLCompoundSelector()
        var hasContent = false
        if peek == UInt8(ascii: "|") { throw unsupported }
        if peek == UInt8(ascii: "*") {
            position += 1
            hasContent = true
        } else if let name = try parseIdentifier() {
            let lowercased = HTMLSelectorSyntax.asciiLowercased(name)
            compound.type = HTMLTypeSelector(name: name, lowercasedName: lowercased)
            hasContent = true
        }
        if hasContent, peek == UInt8(ascii: "|") { throw unsupported }
        while let simple = try parseSimple() {
            compound.simples.append(simple)
            hasContent = true
        }
        guard hasContent else { throw invalid }
        return compound
    }

    /// Reads one `#id`, `.class`, `[attribute]` or pseudo-class, or returns nil at any other byte.
    private mutating func parseSimple() throws -> HTMLSimpleSelector? {
        guard let byte = peek else { return nil }
        switch byte {
        case UInt8(ascii: "#"), UInt8(ascii: "."):
            position += 1
            guard let name = try parseIdentifier() else { throw invalid }
            return byte == UInt8(ascii: "#") ? .id(name) : .className(name)
        case UInt8(ascii: "["):
            position += 1
            return .attribute(try parseAttribute())
        case UInt8(ascii: ":"):
            position += 1
            return try parsePseudoClass()
        default:
            return nil
        }
    }

    private mutating func parsePseudoClass() throws -> HTMLSimpleSelector {
        if peek == UInt8(ascii: ":") { throw unsupported }
        guard let rawName = try parseIdentifier() else { throw invalid }
        let name = HTMLSelectorSyntax.asciiLowercased(rawName)
        let functional = peek == UInt8(ascii: "(")
        switch (name, functional) {
        case ("scope", false):
            return .scope
        case ("is", true):
            position += 1
            return .matchesAny(HTMLSelectorList(complexes: try parseList(relative: false, nested: true)))
        case ("has", true):
            position += 1
            return .has(try parseList(relative: true, nested: true))
        case ("nth-child", true):
            position += 1
            return try parseNthChild()
        case ("is", false), ("has", false), ("nth-child", false), ("scope", true):
            throw invalid
        default:
            throw unsupported
        }
    }

    // MARK: Attribute selectors

    private mutating func parseAttribute() throws -> HTMLAttributeSelector {
        skipWhitespace()
        if peek == UInt8(ascii: "|") || peek == UInt8(ascii: "*") { throw unsupported }
        guard let name = try parseIdentifier() else { throw invalid }
        skipWhitespace()
        if peek == UInt8(ascii: "|"), peek(at: 1) != UInt8(ascii: "=") { throw unsupported }
        let lowercased = HTMLSelectorSyntax.asciiLowercased(name)
        guard let comparison = try parseAttributeOperator() else {
            guard peek == UInt8(ascii: "]") || peek == nil else { throw invalid }
            position = min(position + 1, bytes.count)
            return HTMLAttributeSelector(
                name: name, lowercasedName: lowercased, comparison: .exists,
                value: [], foldedValue: [], foldsCase: false
            )
        }
        skipWhitespace()
        let value = try parseAttributeValue()
        skipWhitespace()
        if let flag = peek, flag != UInt8(ascii: "]") {
            let isFlag = HTMLSelectorSyntax.asciiLowercased(HTMLSelectorSyntax.string([flag])) == "i"
                || flag == UInt8(ascii: "s") || flag == UInt8(ascii: "S")
            throw isFlag ? unsupported : invalid
        }
        position = min(position + 1, bytes.count)
        let folds = HTMLSelectorSyntax.caseInsensitiveValueAttributes.contains(lowercased)
        return HTMLAttributeSelector(
            name: name, lowercasedName: lowercased, comparison: comparison, value: Array(value.utf8),
            foldedValue: Array(HTMLSelectorSyntax.asciiLowercased(value).utf8), foldsCase: folds
        )
    }

    private mutating func parseAttributeOperator() throws -> HTMLAttributeOperator? {
        guard let byte = peek else { return nil }
        if byte == UInt8(ascii: "=") {
            position += 1
            return .equals
        }
        guard peek(at: 1) == UInt8(ascii: "=") else { return nil }
        let comparison: HTMLAttributeOperator
        switch byte {
        case UInt8(ascii: "~"): comparison = .includes
        case UInt8(ascii: "^"): comparison = .prefix
        case UInt8(ascii: "$"): comparison = .suffix
        case UInt8(ascii: "*"): comparison = .substring
        case UInt8(ascii: "|"): throw unsupported
        default: return nil
        }
        position += 2
        return comparison
    }

    private mutating func parseAttributeValue() throws -> String {
        if let quote = peek, quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
            return try parseString(quote: quote)
        }
        guard let value = try parseIdentifier() else { throw invalid }
        return value
    }

    // MARK: :nth-child

    private mutating func parseNthChild() throws -> HTMLSimpleSelector {
        let start = position
        while let byte = peek, byte != UInt8(ascii: ")") { position += 1 }
        let text = HTMLSelectorSyntax.string(bytes[start..<position])
        if peek == UInt8(ascii: ")") { position += 1 }
        let lowercased = HTMLSelectorSyntax.asciiLowercased(text)
        if lowercased.contains(" of ") || lowercased.hasSuffix(" of") { throw unsupported }
        guard let (step, offset) = HTMLSelectorSyntax.parseAnPlusB(Array(lowercased.utf8)) else { throw invalid }
        return .nthChild(step: step, offset: offset)
    }
}
