import Foundation

extension HTMLTokenizer {
    /// The longest legacy name (one that is valid without `;`) has six characters.
    private static let longestLegacyName = 6
    /// The longest reference name, `CounterClockwiseContourIntegral;`, has 32 characters.
    private static let longestName = 32

    /// Windows-1252 replacements for the numeric references 0x80 through 0x9F.
    private static let windows1252: [UInt32: UInt32] = [
        0x80: 0x20AC, 0x82: 0x201A, 0x83: 0x0192, 0x84: 0x201E, 0x85: 0x2026, 0x86: 0x2020, 0x87: 0x2021,
        0x88: 0x02C6, 0x89: 0x2030, 0x8A: 0x0160, 0x8B: 0x2039, 0x8C: 0x0152, 0x8E: 0x017D, 0x91: 0x2018,
        0x92: 0x2019, 0x93: 0x201C, 0x94: 0x201D, 0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014, 0x98: 0x02DC,
        0x99: 0x2122, 0x9A: 0x0161, 0x9B: 0x203A, 0x9C: 0x0153, 0x9E: 0x017E, 0x9F: 0x0178
    ]

    /// Decodes the character reference that follows an `&` that was just consumed.
    /// Returns its text and moves past it, or returns `nil` and leaves the position unchanged
    /// so that the caller keeps the `&` as plain text.
    mutating func decodeCharacterReference(inAttribute: Bool) -> String? {
        guard pos < bytes.count else { return nil }
        if bytes[pos] == UInt8(ASCII.hash) { return decodeNumericReference() }
        return decodeNamedReference(inAttribute: inAttribute)
    }

    private mutating func decodeNumericReference() -> String? {
        var index = pos + 1
        var radix: UInt32 = 10
        if index < bytes.count, bytes[index] == 0x78 || bytes[index] == 0x58 {
            radix = 16
            index += 1
        }
        let digitsStart = index
        var value: UInt32 = 0
        while index < bytes.count, let digit = Self.digitValue(bytes[index], radix: radix) {
            value = min(value * radix + digit, 0x110000)
            index += 1
        }
        guard index > digitsStart else { return nil }
        if index < bytes.count, bytes[index] == UInt8(ASCII.semicolon) { index += 1 }
        pos = index
        if let mapped = Self.windows1252[value] { value = mapped }
        guard value != 0, let scalar = Unicode.Scalar(value) else { return "\u{FFFD}" }
        return String(Character(scalar))
    }

    private static func digitValue(_ byte: UInt8, radix: UInt32) -> UInt32? {
        let value: UInt32
        switch byte {
        case 0x30...0x39: value = UInt32(byte) - 0x30
        case 0x41...0x46: value = UInt32(byte) - 0x41 + 10
        case 0x61...0x66: value = UInt32(byte) - 0x61 + 10
        default: return nil
        }
        return value < radix ? value : nil
    }

    private mutating func decodeNamedReference(inAttribute: Bool) -> String? {
        var end = pos
        while end < bytes.count, end - pos < Self.longestName, ASCII.isAlphanumeric(Int(bytes[end])) { end += 1 }
        guard end > pos else { return nil }
        if end < bytes.count, bytes[end] == UInt8(ASCII.semicolon),
           let text = HTMLEntities.table[ASCII.string(bytes[pos...end])] {
            pos = end + 1
            return text
        }
        var length = min(end - pos, Self.longestLegacyName)
        while length >= 2 {
            if let text = HTMLEntities.table[ASCII.string(bytes[pos..<(pos + length)])] {
                if inAttribute, pos + length < bytes.count {
                    let following = Int(bytes[pos + length])
                    if following == ASCII.equals || ASCII.isAlphanumeric(following) { return nil }
                }
                pos += length
                return text
            }
            length -= 1
        }
        return nil
    }
}
