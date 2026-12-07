import Foundation

/// Character classes and small parsers for the selector grammar.
enum HTMLSelectorSyntax {
    static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0C || byte == 0x0D
    }

    static func string(_ bytes: some Sequence<UInt8>) -> String {
        String(bytes: Array(bytes), encoding: .utf8) ?? ""
    }

    static func isIdentifierByte(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
            || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "-") || byte >= 0x80
    }

    static func isHexDigit(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x46) || (byte >= 0x61 && byte <= 0x66)
    }

    static func hexValue(_ byte: UInt8) -> UInt32 {
        switch byte {
        case 0x30...0x39: UInt32(byte - 0x30)
        case 0x41...0x46: UInt32(byte - 0x41 + 10)
        default: UInt32(byte - 0x61 + 10)
        }
    }

    /// The attribute names whose values match ASCII case-insensitively on HTML elements
    /// (WHATWG HTML, "Case-sensitivity of selectors").
    static let caseInsensitiveValueAttributes: Set<String> = [
        "accept", "accept-charset", "align", "alink", "axis", "bgcolor", "charset", "checked", "clear",
        "codetype", "color", "compact", "declare", "defer", "dir", "direction", "disabled", "enctype",
        "face", "frame", "hreflang", "http-equiv", "lang", "language", "link", "media", "method",
        "multiple", "nohref", "noresize", "noshade", "nowrap", "readonly", "rel", "rev", "rules",
        "scope", "scrolling", "selected", "shape", "target", "text", "type", "valign", "valuetype", "vlink"
    ]

    /// Parses `odd`, `even`, an integer, or `An+B` from lowercased bytes.
    static func parseAnPlusB(_ input: [UInt8]) -> (Int, Int)? {
        var start = 0
        var end = input.count
        while start < end, isWhitespace(input[start]) { start += 1 }
        while end > start, isWhitespace(input[end - 1]) { end -= 1 }
        let trimmed = Array(input[start..<end])
        if trimmed == Array("odd".utf8) { return (2, 1) }
        if trimmed == Array("even".utf8) { return (2, 0) }
        var cursor = NthCursor(bytes: trimmed)
        return cursor.parse()
    }

    private struct NthCursor {
        let bytes: [UInt8]
        var index = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        mutating func skipSpaces() {
            while index < bytes.count, HTMLSelectorSyntax.isWhitespace(bytes[index]) { index += 1 }
        }

        mutating func digits() -> Int? {
            let start = index
            var value = 0
            while index < bytes.count, bytes[index] >= 0x30, bytes[index] <= 0x39 {
                value = min(value * 10 + Int(bytes[index] - 0x30), 1 << 30)
                index += 1
            }
            return index > start ? value : nil
        }

        mutating func parse() -> (Int, Int)? {
            var sign = 1
            if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") {
                sign = bytes[index] == UInt8(ascii: "-") ? -1 : 1
                index += 1
            }
            let leading = digits()
            guard index < bytes.count, bytes[index] == UInt8(ascii: "n") else {
                guard let leading, index == bytes.count else { return nil }
                return (0, sign * leading)
            }
            index += 1
            let step = sign * (leading ?? 1)
            skipSpaces()
            if index == bytes.count { return (step, 0) }
            let offsetSign = bytes[index] == UInt8(ascii: "-") ? -1 : (bytes[index] == UInt8(ascii: "+") ? 1 : 0)
            guard offsetSign != 0 else { return nil }
            index += 1
            skipSpaces()
            guard let offset = digits() else { return nil }
            return index == bytes.count ? (step, offsetSign * offset) : nil
        }
    }

    static func asciiLowercased(_ text: String) -> String {
        guard text.utf8.contains(where: { $0 >= 0x41 && $0 <= 0x5A }) else { return text }
        return string(text.utf8.map { $0 >= 0x41 && $0 <= 0x5A ? $0 | 0x20 : $0 })
    }
}
