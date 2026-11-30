// `JSText.escapeMarkdown` is a Swift port of `escapeMarkdown` of Turndown 7.2.5
// (https://github.com/mixmark-io/turndown), changed to work on UTF-8 bytes. The other helpers reproduce
// the string semantics of the JavaScript that the production converter ran in WebKit.
//
// Turndown is
//
//   MIT License
//
//   Copyright (c) 2017 Dom Christie
//
//   Permission is hereby granted, free of charge, to any person obtaining a copy
//   of this software and associated documentation files (the "Software"), to deal
//   in the Software without restriction, including without limitation the rights
//   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
//   copies of the Software, and to permit persons to whom the Software is
//   furnished to do so, subject to the following conditions:
//
//   The above copyright notice and this permission notice shall be included in all
//   copies or substantial portions of the Software.
//
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//   FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//   LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
//   OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
//   SOFTWARE.

import Foundation

extension String {
    /// A string from UTF-8 bytes of valid strings: no byte is replaced.
    init(utf8Bytes bytes: some Collection<UInt8>) {
        self.init(decoding: bytes, as: UTF8.self)
    }
}

/// String helpers with the semantics of the JavaScript the production converter ran in WebKit.
/// Swift `String` compares by canonical equivalence and walks by grapheme cluster, so these
/// helpers work on UTF-8 bytes and Unicode scalars.
public enum JSText {
    /// The characters of `String.prototype.trim` and of `\s`: WhiteSpace and LineTerminator of ECMAScript.
    public static func isSpace(_ value: UInt32) -> Bool {
        switch value {
        case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF:
            true
        default: false
        }
    }

    /// The characters of the class `[ \t\r\n]`.
    public static func isASCIISpace(_ value: UInt32) -> Bool {
        value == 0x20 || value == 0x09 || value == 0x0D || value == 0x0A
    }

    /// The line terminators of ECMAScript: `^` of a multiline expression matches after each of them.
    static func isLineTerminator(_ value: UInt32) -> Bool {
        value == 0x0A || value == 0x0D || value == 0x2028 || value == 0x2029
    }

    public static func trim(_ text: String) -> String {
        let scalars = text.unicodeScalars
        var start = scalars.startIndex
        var end = scalars.endIndex
        while start < end, isSpace(scalars[start].value) { start = scalars.index(after: start) }
        while start < end {
            let before = scalars.index(before: end)
            guard isSpace(scalars[before].value) else { break }
            end = before
        }
        if start == scalars.startIndex, end == scalars.endIndex { return text }
        return String(scalars[start..<end])
    }

    /// Whether the text matches `/^\s*$/`.
    static func isBlank(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { isSpace($0.value) }
    }

    /// `string.replace(/^\n*/, '')` and `trimTrailingNewlines` of Turndown.
    static func trimNewlines(_ text: String) -> String {
        let bytes = text.utf8
        var start = bytes.startIndex
        var end = bytes.endIndex
        while start < end, bytes[start] == 0x0A { start = bytes.index(after: start) }
        while start < end, bytes[bytes.index(before: end)] == 0x0A { end = bytes.index(before: end) }
        if start == bytes.startIndex, end == bytes.endIndex { return text }
        return String(Substring(bytes[start..<end]))
    }

    /// `text.includes(needle)`: a search on UTF-8 bytes, without canonical equivalence.
    static func contains(_ text: String, _ needle: String) -> Bool {
        let haystack = Array(text.utf8)
        let target = Array(needle.utf8)
        guard let first = target.first else { return true }
        guard haystack.count >= target.count else { return false }
        var index = 0
        let last = haystack.count - target.count
        while index <= last {
            if haystack[index] == first {
                var offset = 1
                while offset < target.count, haystack[index + offset] == target[offset] { offset += 1 }
                if offset == target.count { return true }
            }
            index += 1
        }
        return false
    }

    /// Whether the two strings are equal after ASCII lowercasing. `expected` is lowercase ASCII.
    public static func equalsIgnoringASCIICase(_ text: String, _ expected: String) -> Bool {
        text.utf8.elementsEqual(expected.utf8) { actual, wanted in
            (actual >= 0x41 && actual <= 0x5A ? actual + 0x20 : actual) == wanted
        }
    }

    /// `text.split(separator)`: the pieces between the separators, empty pieces included.
    public static func split(_ text: String, on separator: Unicode.Scalar) -> [String] {
        var pieces: [String] = []
        var current = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar == separator {
                pieces.append(String(current))
                current = String.UnicodeScalarView()
            } else {
                current.append(scalar)
            }
        }
        pieces.append(String(current))
        return pieces
    }

    /// `text.split(/\s+/)[0]` for a text without leading whitespace: the text up to the first whitespace.
    static func firstToken(_ text: String) -> String {
        var token = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if isSpace(scalar.value) { break }
            token.append(scalar)
        }
        return String(token)
    }

    /// `text.split('\n')`: the pieces between line feeds, empty pieces included.
    public static func splitLines(_ text: String) -> [String] {
        split(text, on: "\n")
    }

    /// `text.toLowerCase()` for the ASCII letters only, as HTML compares attribute values.
    public static func asciiLowercased(_ text: String) -> String {
        String(utf8Bytes: text.utf8.map { $0 >= 0x41 && $0 <= 0x5A ? $0 + 0x20 : $0 })
    }

    /// Escapes Markdown as Turndown 7.2.5 `escapeMarkdown` does. Turndown applies thirteen
    /// replacements in order. Six have no anchor and escape one character each. The other seven
    /// are anchored at the start of the string and begin with different characters, so at most one
    /// of them applies, and the first six do not change what they test.
    static func escapeMarkdown(_ text: String) -> String {
        let insertion = escapeInsertionOffset(text)
        var needsEscape = insertion != nil
        if !needsEscape {
            for byte in text.utf8 where byte == 0x5C || byte == 0x2A || byte == 0x60 || byte == 0x5B
                || byte == 0x5D || byte == 0x5F {
                needsEscape = true
                break
            }
        }
        guard needsEscape else { return text }
        var output: [UInt8] = []
        output.reserveCapacity(text.utf8.count + 8)
        var offset = 0
        for byte in text.utf8 {
            if offset == insertion { output.append(0x5C) }
            // `\`, `*`, backtick, `[`, `]`, and `_`.
            if byte == 0x5C || byte == 0x2A || byte == 0x60 || byte == 0x5B || byte == 0x5D || byte == 0x5F {
                output.append(0x5C)
            }
            output.append(byte)
            offset += 1
        }
        return String(utf8Bytes: output)
    }

    /// The byte offset before which a start-anchored escape inserts a backslash, if one applies.
    private static func escapeInsertionOffset(_ text: String) -> Int? {
        let bytes = text.utf8
        guard let first = bytes.first else { return nil }
        let second = bytes.dropFirst().first
        switch first {
        case UInt8(ascii: "-"), UInt8(ascii: "="), UInt8(ascii: ">"):
            return 0
        case UInt8(ascii: "+"):
            return second == UInt8(ascii: " ") ? 0 : nil
        case UInt8(ascii: "~"):
            let run = bytes.prefix(3)
            return run.count == 3 && run.allSatisfy({ $0 == UInt8(ascii: "~") }) ? 0 : nil
        case UInt8(ascii: "#"):
            let hashes = bytes.prefix { $0 == UInt8(ascii: "#") }.count
            guard (1...6).contains(hashes) else { return nil }
            return bytes.dropFirst(hashes).first == UInt8(ascii: " ") ? 0 : nil
        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            let digits = bytes.prefix { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }.count
            let rest = bytes.dropFirst(digits).prefix(2)
            return Array(rest) == [UInt8(ascii: "."), UInt8(ascii: " ")] ? digits : nil
        default:
            return nil
        }
    }

    /// `Number(string) + offset` of ECMAScript, printed as ECMAScript prints a number. Used for `ol[start]`.
    /// Numbers are doubles, so a start above 2^53 loses its last digits as it does in JavaScript.
    static func numberString(_ text: String, adding offset: Int) -> String {
        let trimmed = trim(text)
        let parsed = trimmed.isEmpty ? 0 : parseNumber(trimmed)
        guard let parsed else { return "NaN" }
        let value = parsed + Double(offset)
        if value.isNaN { return "NaN" }
        if value.isInfinite { return value < 0 ? "-Infinity" : "Infinity" }
        if value == value.rounded(), abs(value) < 1e21 { return integralString(value) }
        return "\(value)"
    }

    /// The decimal digits of an integral double below 1e21, as ECMAScript prints them: the shortest digits that
    /// identify the number, then zeros.
    private static func integralString(_ value: Double) -> String {
        if abs(value) < 9e15 { return String(Int64(value)) }
        let description = "\(abs(value))"
        var mantissa = Substring(description)
        var exponent = 0
        if let marker = description.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            mantissa = description[..<marker]
            exponent = Int(description[description.index(after: marker)...]) ?? 0
        }
        let parts = mantissa.split(separator: ".", omittingEmptySubsequences: false)
        let integerLength = parts[0].count + exponent
        var digits = String(parts[0]) + (parts.count > 1 ? String(parts[1]) : "")
        if digits.count < integerLength {
            digits += String(repeating: "0", count: integerLength - digits.count)
        } else {
            digits = String(digits.prefix(integerLength))
        }
        return (value < 0 ? "-" : "") + digits
    }

    private static func parseNumber(_ text: String) -> Double? {
        let lower = asciiLowercased(text)
        let radixes: [(prefix: String, radix: Int)] = [("0x", 16), ("0o", 8), ("0b", 2)]
        for (prefix, radix) in radixes where lower.utf8.starts(with: prefix.utf8) {
            let digits = String(lower.unicodeScalars.dropFirst(2))
            // `Int(_:radix:)` accepts a sign, which a prefixed number of `Number()` does not.
            return digits.first == "+" || digits.first == "-" ? nil : Int(digits, radix: radix).map(Double.init)
        }
        switch text {
        case "Infinity", "+Infinity": return .infinity
        case "-Infinity": return -.infinity
        default: break
        }
        // Double(_:) accepts "nan", "inf", and hexadecimal floats, which `Number()` does not.
        let allowed = text.utf8.allSatisfy {
            ($0 >= 0x30 && $0 <= 0x39) || [0x2B, 0x2D, 0x2E, 0x45, 0x65].contains($0)
        }
        return allowed ? Double(text) : nil
    }
}
