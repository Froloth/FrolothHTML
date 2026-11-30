import Foundation

extension WebURL {
    // MARK: Hosts

    /// The host parser for an HTTP or HTTPS URL.
    static func parseHost(_ text: String) -> String? {
        if text.hasPrefix("[") { return parseIPv6(text) }
        guard let decoded = percentDecoded(text),
              !decoded.unicodeScalars.contains(where: isForbiddenHostCodePoint) else { return nil }
        let domain: String
        if decoded.unicodeScalars.allSatisfy(\.isASCII) {
            domain = decoded.lowercased()
        } else {
            var components = URLComponents()
            components.scheme = "https"
            components.host = decoded
            guard let encoded = components.encodedHost else { return nil }
            domain = encoded.lowercased()
        }
        guard !domain.isEmpty, !domain.unicodeScalars.contains(where: isForbiddenHostCodePoint) else { return nil }
        guard endsInNumber(domain) else { return domain }
        return parseIPv4(domain)
    }

    /// Validates the address and compresses the first longest run of at least two zero pieces.
    private static func parseIPv6(_ text: String) -> String? {
        guard text.hasSuffix("]") else { return nil }
        let literal = String(text.dropFirst().dropLast())
        var address = in6_addr()
        guard !literal.utf8.contains(0), literal.withCString({ inet_pton(AF_INET6, $0, &address) == 1 }) else {
            return nil
        }
        let pieces = withUnsafeBytes(of: &address) { bytes in
            stride(from: 0, to: bytes.count, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }
        }
        var longest = 0..<0
        var index = 0
        while index < pieces.count {
            let start = index
            while index < pieces.count, pieces[index] == 0 { index += 1 }
            if index - start > max(1, longest.count) { longest = start..<index }
            index += 1
        }
        let hex = pieces.map { String($0, radix: 16) }
        if longest.isEmpty { return "[" + hex.joined(separator: ":") + "]" }
        let left = hex[..<longest.lowerBound].joined(separator: ":")
        let right = hex[longest.upperBound...].joined(separator: ":")
        return "[" + left + "::" + right + "]"
    }

    static func isForbiddenHostCodePoint(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value <= 0x20 || scalar.value == 0x7F || "#/:<>?@[\\]^|%".unicodeScalars.contains(scalar)
    }

    /// `percent-decode` followed by UTF-8 decode without BOM; nil for text that is not UTF-8.
    static func percentDecoded(_ text: String) -> String? {
        var bytes: [UInt8] = []
        let source = Array(text.utf8)
        var index = 0
        while index < source.count {
            if source[index] == 0x25, index + 2 < source.count, let high = hexValue(source[index + 1]),
               let low = hexValue(source[index + 2]) {
                bytes.append(UInt8(high * 16 + low))
                index += 3
            } else {
                bytes.append(source[index])
                index += 1
            }
        }
        return String(bytes: bytes, encoding: .utf8)
    }

    static func endsInNumber(_ domain: String) -> Bool {
        var parts = domain.split(separator: ".", omittingEmptySubsequences: false)
        if parts.last?.isEmpty == true {
            if parts.count == 1 { return false }
            parts.removeLast()
        }
        guard let last = parts.last, !last.isEmpty else { return false }
        if last.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) { return true }
        return parseIPv4Number(String(last)) != nil
    }

    /// The IPv4 parser: up to four numbers, in decimal, octal, or hexadecimal.
    static func parseIPv4(_ domain: String) -> String? {
        var parts = domain.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if parts.last?.isEmpty == true { parts.removeLast() }
        guard parts.count <= 4 else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard let number = parseIPv4Number(part) else { return nil }
            numbers.append(number)
        }
        for number in numbers.dropLast() where number > 255 { return nil }
        guard let last = numbers.last, last < Int(pow(256.0, Double(5 - numbers.count))) else { return nil }
        var address = last
        for (index, number) in numbers.dropLast().enumerated() {
            address += number * Int(pow(256.0, Double(3 - index)))
        }
        return [24, 16, 8, 0].map { String((address >> $0) & 255) }.joined(separator: ".")
    }

    static func parseIPv4Number(_ text: String) -> Int? {
        guard !text.isEmpty else { return nil }
        var digits = Substring(text)
        var radix = 10
        if digits.hasPrefix("0x") || digits.hasPrefix("0X") {
            digits = digits.dropFirst(2)
            radix = 16
        } else if digits.count >= 2, digits.hasPrefix("0") {
            digits = digits.dropFirst()
            radix = 8
        }
        var value = 0
        for byte in digits.utf8 {
            guard let digit = hexValue(byte), digit < radix else { return nil }
            // Larger values still signal an IPv4 address, which parseIPv4 rejects as out of range.
            value = min(value * radix + digit, 0x1_0000_0000)
        }
        return value
    }
}
