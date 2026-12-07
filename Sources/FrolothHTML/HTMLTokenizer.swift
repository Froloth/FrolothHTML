import Foundation

/// The tokenizer states in which a caller can start (WHATWG HTML §13.2.5).
public enum HTMLTokenizerState: Sendable, Equatable {
    case data
    case plaintext
    case rcdata
    case rawtext
    case scriptData
    case cdataSection
}

public struct HTMLTokenAttribute: Sendable, Equatable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

public enum HTMLToken: Sendable, Equatable {
    case doctype(name: String?, publicID: String?, systemID: String?, forceQuirks: Bool)
    /// Attributes keep source order. A duplicate attribute name is dropped; the first one wins.
    case startTag(name: String, attributes: [HTMLTokenAttribute], selfClosing: Bool)
    case endTag(name: String)
    case comment(String)
    /// Consecutive characters may arrive as one token or as several.
    case character(String)
}

/// A WHATWG HTML tokenizer. It applies input stream preprocessing (newline normalization)
/// to the string it receives. Parse errors are not reported.
///
/// The tokenizer works on the UTF-8 bytes of the input. Every character the state machine
/// tests for is ASCII, so any other byte is copied through unchanged.
public struct HTMLTokenizer {
    /// The tokenizer states of WHATWG HTML §13.2.5. Character reference states are not listed:
    /// `decodeCharacterReference` handles them in one call.
    enum State {
        case data, rcdata, rawtext, scriptData, plaintext
        case tagOpen, endTagOpen, tagName
        case rcdataLessThan, rcdataEndTagOpen, rcdataEndTagName
        case rawtextLessThan, rawtextEndTagOpen, rawtextEndTagName
        case scriptDataLessThan, scriptDataEndTagOpen, scriptDataEndTagName
        case scriptDataEscapeStart, scriptDataEscapeStartDash
        case scriptDataEscaped, scriptDataEscapedDash, scriptDataEscapedDashDash
        case scriptDataEscapedLessThan, scriptDataEscapedEndTagOpen, scriptDataEscapedEndTagName
        case scriptDataDoubleEscapeStart, scriptDataDoubleEscaped
        case scriptDataDoubleEscapedDash, scriptDataDoubleEscapedDashDash
        case scriptDataDoubleEscapedLessThan, scriptDataDoubleEscapeEnd
        case beforeAttributeName, attributeName, afterAttributeName, beforeAttributeValue
        case attributeValueDoubleQuoted, attributeValueSingleQuoted, attributeValueUnquoted
        case afterAttributeValueQuoted, selfClosingStartTag
        case bogusComment, markupDeclarationOpen
        case commentStart, commentStartDash, comment
        case commentLessThanSign, commentLessThanSignBang, commentLessThanSignBangDash
        case commentLessThanSignBangDashDash
        case commentEndDash, commentEnd, commentEndBang
        case doctype, beforeDoctypeName, doctypeName, afterDoctypeName
        case afterDoctypePublicKeyword, beforeDoctypePublicIdentifier
        case doctypePublicIdentifierDoubleQuoted, doctypePublicIdentifierSingleQuoted
        case afterDoctypePublicIdentifier, betweenDoctypePublicAndSystemIdentifiers
        case afterDoctypeSystemKeyword, beforeDoctypeSystemIdentifier
        case doctypeSystemIdentifierDoubleQuoted, doctypeSystemIdentifierSingleQuoted
        case afterDoctypeSystemIdentifier, bogusDoctype
        case cdataSection, cdataSectionBracket, cdataSectionEnd
    }

    var bytes: [UInt8]
    /// Index of the next byte. It is one past the end after the end of the input is consumed.
    var pos = 0
    var state: State
    var finished = false
    /// Pending plain text. It becomes one character token before any other token.
    var text: [UInt8] = []
    var queue: [HTMLToken] = []
    var queueHead = 0

    var tagName: [UInt8] = []
    var isEndTag = false
    var selfClosing = false
    var attributes: [HTMLTokenAttribute] = []
    var attributeName: [UInt8] = []
    var attributeValue: [UInt8] = []
    var pendingName = ""
    var hasPendingAttribute = false
    var dropAttribute = false
    var lastStartTag: [UInt8]
    /// Set by the tree builder while the adjusted current node is not in the HTML namespace.
    var allowsCDATA = false
    /// Letters of a possible `script` tag name in the script data escape states.
    var temp: [UInt8] = []
    /// Index of the `<` of an end tag that may turn out to be plain text.
    var tagStart = 0

    var comment: [UInt8] = []
    var doctypeName: [UInt8]?
    var publicID: [UInt8]?
    var systemID: [UInt8]?
    var forceQuirks = false

    /// - Parameters:
    ///   - input: The decoded document text.
    ///   - state: The initial tokenizer state.
    ///   - lastStartTag: The tag name of the last start tag, used to find an appropriate end tag
    ///     in the RCDATA, RAWTEXT, and script data states.
    public init(_ input: String, state: HTMLTokenizerState = .data, lastStartTag: String? = nil) {
        var data = Array(input.utf8)
        let hasCarriageReturn = data.withUnsafeBufferPointer { buffer in
            buffer.baseAddress.map { memchr($0, Int32(ASCII.carriageReturn), buffer.count) != nil } ?? false
        }
        if hasCarriageReturn { data = HTMLTokenizer.normalizeNewlines(data) }
        bytes = data
        self.lastStartTag = Array((lastStartTag ?? "").utf8)
        switch state {
        case .data: self.state = .data
        case .plaintext: self.state = .plaintext
        case .rcdata: self.state = .rcdata
        case .rawtext: self.state = .rawtext
        case .scriptData: self.state = .scriptData
        case .cdataSection: self.state = .cdataSection
        }
    }

    /// Returns the next token, or `nil` after the end of the input.
    public mutating func nextToken() -> HTMLToken? {
        if queueHead == queue.count {
            queue.removeAll(keepingCapacity: true)
            queueHead = 0
            while queue.isEmpty && !finished { step() }
            if queue.isEmpty { return nil }
        }
        let token = queue[queueHead]
        queueHead += 1
        return token
    }
}

/// Byte values the state machine tests for.
enum ASCII {
    static let tab = 0x09, newline = 0x0A, formFeed = 0x0C, space = 0x20
    static let carriageReturn: UInt8 = 0x0D
    static let nul = 0x00, bang = 0x21, quote = 0x22, hash = 0x23, amp = 0x26, apostrophe = 0x27
    static let dash = 0x2D, slash = 0x2F, semicolon = 0x3B, less = 0x3C, equals = 0x3D, greater = 0x3E
    static let question = 0x3F, lBracket = 0x5B, rBracket = 0x5D, backtick = 0x60
    /// The UTF-8 form of U+FFFD.
    static let replacement: [UInt8] = [0xEF, 0xBF, 0xBD]
    static let eof = -1

    /// Builds a string from UTF-8 bytes. Invalid bytes cannot occur, because the input was a `String`.
    static func string<Bytes: Collection>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        // swiftlint:disable:next optional_data_string_conversion
        String(decoding: bytes, as: UTF8.self)
    }

    static func isWhitespace(_ char: Int) -> Bool {
        char == space || char == newline || char == tab || char == formFeed
    }

    static func isUpper(_ char: Int) -> Bool { char >= 0x41 && char <= 0x5A }

    static func isAlpha(_ char: Int) -> Bool { isUpper(char) || (char >= 0x61 && char <= 0x7A) }

    static func isDigit(_ char: Int) -> Bool { char >= 0x30 && char <= 0x39 }

    static func isAlphanumeric(_ char: Int) -> Bool { isAlpha(char) || isDigit(char) }

    /// Lowercases an ASCII letter and leaves other bytes alone.
    static func lowered(_ char: Int) -> UInt8 {
        UInt8(truncatingIfNeeded: isUpper(char) ? char + 0x20 : char)
    }
}

extension HTMLTokenizer {
    /// Converts CR LF and lone CR to LF (input stream preprocessing).
    static func normalizeNewlines(_ data: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(data.count)
        data.withUnsafeBufferPointer { buffer in
            var start = 0
            var index = 0
            while index < buffer.count {
                guard buffer[index] == ASCII.carriageReturn else {
                    index += 1
                    continue
                }
                result.append(contentsOf: UnsafeBufferPointer(rebasing: buffer[start..<index]))
                result.append(0x0A)
                if index + 1 < buffer.count, buffer[index + 1] == 0x0A { index += 1 }
                index += 1
                start = index
            }
            result.append(contentsOf: UnsafeBufferPointer(rebasing: buffer[start..<buffer.count]))
        }
        return result
    }

    /// Consumes one byte. Returns `ASCII.eof` at the end of the input.
    @inline(__always)
    mutating func next() -> Int {
        defer { pos += 1 }
        return pos < bytes.count ? Int(bytes[pos]) : ASCII.eof
    }

    @inline(__always)
    mutating func reconsume(_ newState: State) {
        pos -= 1
        state = newState
    }

    mutating func appendText(_ char: Int) {
        text.append(UInt8(truncatingIfNeeded: char))
    }

    /// Appends U+FFFD for a NUL, otherwise the byte itself.
    mutating func appendText(_ char: Int, replacingNul: Bool) {
        if replacingNul && char == ASCII.nul {
            text.append(contentsOf: ASCII.replacement)
        } else {
            appendText(char)
        }
    }

    mutating func flushText() {
        guard !text.isEmpty else { return }
        queue.append(.character(ASCII.string(text)))
        text.removeAll(keepingCapacity: true)
    }

    /// Ends the token stream: pending text goes out and no further state runs.
    mutating func finish() {
        flushText()
        finished = true
    }

    /// Appends the bytes from `pos` up to the first of three stop bytes (or the end) to `text`
    /// and consumes the stop byte. Returns the stop byte, or `ASCII.eof`.
    mutating func scanText(_ first: Int, _ second: Int, _ third: Int) -> Int {
        let start = pos
        let end = scanEnd(first, second, third)
        if end > start { text.append(contentsOf: bytes[start..<end]) }
        pos = end
        return next()
    }

    /// Like `scanText`, but the bytes go to `buffer`.
    mutating func scan(into buffer: inout [UInt8], _ first: Int, _ second: Int, _ third: Int) -> Int {
        let start = pos
        let end = scanEnd(first, second, third)
        if end > start { buffer.append(contentsOf: bytes[start..<end]) }
        pos = end
        return next()
    }

    private func scanEnd(_ first: Int, _ second: Int, _ third: Int) -> Int {
        let stopA = UInt8(truncatingIfNeeded: first), stopB = UInt8(truncatingIfNeeded: second)
        let stopC = UInt8(truncatingIfNeeded: third)
        return bytes.withUnsafeBufferPointer { buffer in
            var index = pos
            while index < buffer.count {
                let byte = buffer[index]
                if byte == stopA || byte == stopB || byte == stopC { break }
                index += 1
            }
            return index
        }
    }

    // The state dispatch has one case per state, so it is long and has many branches.
    // swiftlint:disable cyclomatic_complexity function_body_length
    /// Runs the state at `state` for one step.
    mutating func step() {
        switch state {
        case .data, .rcdata, .rawtext, .scriptData, .plaintext: textState()
        case .tagOpen: tagOpenState()
        case .endTagOpen: endTagOpenState()
        case .tagName: tagNameState()
        case .rcdataLessThan: lessThanState(text: .rcdata, endTagOpen: .rcdataEndTagOpen)
        case .rcdataEndTagOpen: endTagOpenState(text: .rcdata, name: .rcdataEndTagName)
        case .rcdataEndTagName: endTagNameState(text: .rcdata)
        case .rawtextLessThan: lessThanState(text: .rawtext, endTagOpen: .rawtextEndTagOpen)
        case .rawtextEndTagOpen: endTagOpenState(text: .rawtext, name: .rawtextEndTagName)
        case .rawtextEndTagName: endTagNameState(text: .rawtext)
        case .scriptDataLessThan: scriptDataLessThanState()
        case .scriptDataEndTagOpen: endTagOpenState(text: .scriptData, name: .scriptDataEndTagName)
        case .scriptDataEndTagName: endTagNameState(text: .scriptData)
        case .scriptDataEscapeStart: scriptDataEscapeStartState()
        case .scriptDataEscapeStartDash: scriptDataEscapeStartDashState()
        case .scriptDataEscaped: scriptDataEscapedState()
        case .scriptDataEscapedDash: scriptDataEscapedDashState()
        case .scriptDataEscapedDashDash: scriptDataEscapedDashDashState()
        case .scriptDataEscapedLessThan: scriptDataEscapedLessThanState()
        case .scriptDataEscapedEndTagOpen:
            endTagOpenState(text: .scriptDataEscaped, name: .scriptDataEscapedEndTagName)
        case .scriptDataEscapedEndTagName: endTagNameState(text: .scriptDataEscaped)
        case .scriptDataDoubleEscapeStart: scriptDataDoubleEscapeStartState()
        case .scriptDataDoubleEscaped: scriptDataDoubleEscapedState()
        case .scriptDataDoubleEscapedDash: scriptDataDoubleEscapedDashState()
        case .scriptDataDoubleEscapedDashDash: scriptDataDoubleEscapedDashDashState()
        case .scriptDataDoubleEscapedLessThan: scriptDataDoubleEscapedLessThanState()
        case .scriptDataDoubleEscapeEnd: scriptDataDoubleEscapeEndState()
        case .beforeAttributeName: beforeAttributeNameState()
        case .attributeName: attributeNameState()
        case .afterAttributeName: afterAttributeNameState()
        case .beforeAttributeValue: beforeAttributeValueState()
        case .attributeValueDoubleQuoted: quotedAttributeValueState(quote: ASCII.quote)
        case .attributeValueSingleQuoted: quotedAttributeValueState(quote: ASCII.apostrophe)
        case .attributeValueUnquoted: unquotedAttributeValueState()
        case .afterAttributeValueQuoted: afterAttributeValueQuotedState()
        case .selfClosingStartTag: selfClosingStartTagState()
        case .bogusComment: bogusCommentState()
        case .markupDeclarationOpen: markupDeclarationOpenState()
        case .commentStart, .commentStartDash, .comment, .commentLessThanSign, .commentLessThanSignBang,
             .commentLessThanSignBangDash, .commentLessThanSignBangDashDash, .commentEndDash, .commentEnd,
             .commentEndBang:
            commentState()
        case .doctype, .beforeDoctypeName, .doctypeName, .afterDoctypeName, .afterDoctypePublicKeyword,
             .beforeDoctypePublicIdentifier, .doctypePublicIdentifierDoubleQuoted,
             .doctypePublicIdentifierSingleQuoted, .afterDoctypePublicIdentifier,
             .betweenDoctypePublicAndSystemIdentifiers, .afterDoctypeSystemKeyword,
             .beforeDoctypeSystemIdentifier, .doctypeSystemIdentifierDoubleQuoted,
             .doctypeSystemIdentifierSingleQuoted, .afterDoctypeSystemIdentifier, .bogusDoctype:
            doctypeState()
        case .cdataSection, .cdataSectionBracket, .cdataSectionEnd: cdataState()
        }
    }
}
// swiftlint:enable cyclomatic_complexity function_body_length
