import Foundation

extension HTMLSelectorParser {
    // MARK: Identifiers and strings

    /// Reads an escape after the backslash and appends its UTF-8 bytes. Returns false at the end of input.
    mutating func readEscape(into output: inout [UInt8]) -> Bool {
        guard let byte = peek else { return false }
        if HTMLSelectorSyntax.isHexDigit(byte) {
            var value: UInt32 = 0
            var count = 0
            while count < 6, let hex = peek, HTMLSelectorSyntax.isHexDigit(hex) {
                value = value * 16 + HTMLSelectorSyntax.hexValue(hex)
                position += 1
                count += 1
            }
            if let space = peek, HTMLSelectorSyntax.isWhitespace(space) { position += 1 }
            let scalar = value == 0 ? nil : Unicode.Scalar(value)
            output.append(contentsOf: Array(String(scalar ?? "\u{FFFD}").utf8))
        } else {
            output.append(byte)
            position += 1
            // A multi-byte scalar continues with continuation bytes.
            while let next = peek, next & 0xC0 == 0x80 {
                output.append(next)
                position += 1
            }
        }
        return true
    }

    /// Reads an identifier, or returns nil without consuming input when none starts here.
    mutating func parseIdentifier() throws -> String? {
        let start = position
        var output: [UInt8] = []
        var dashes = 0
        while peek == UInt8(ascii: "-") {
            output.append(0x2D)
            position += 1
            dashes += 1
        }
        if dashes < 2 {
            guard let byte = peek else { position = start; return nil }
            if byte == UInt8(ascii: "\\") {
                position += 1
                if !readEscape(into: &output) { throw invalid }
            } else if byte >= 0x80 || byte == UInt8(ascii: "_") || (byte | 0x20 >= 0x61 && byte | 0x20 <= 0x7A) {
                output.append(byte)
                position += 1
            } else {
                position = start
                return nil
            }
        }
        while let byte = peek {
            if byte == UInt8(ascii: "\\") {
                position += 1
                if !readEscape(into: &output) { throw invalid }
            } else if HTMLSelectorSyntax.isIdentifierByte(byte) {
                output.append(byte)
                position += 1
            } else {
                break
            }
        }
        return HTMLSelectorSyntax.string(output)
    }

    mutating func parseString(quote: UInt8) throws -> String {
        position += 1
        var output: [UInt8] = []
        while let byte = peek {
            position += 1
            if byte == quote { return HTMLSelectorSyntax.string(output) }
            if byte == 0x0A || byte == 0x0D || byte == 0x0C { throw invalid }
            if byte == UInt8(ascii: "\\") {
                if peek == nil { break }
                if let next = peek, next == 0x0A { position += 1; continue }
                _ = readEscape(into: &output)
            } else {
                output.append(byte)
            }
        }
        return HTMLSelectorSyntax.string(output)
    }
}
