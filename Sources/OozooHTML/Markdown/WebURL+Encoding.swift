import Foundation

extension WebURL {
    // MARK: Percent-encoding

    static func inC0ControlSet(_ scalar: Unicode.Scalar) -> Bool { scalar.value < 0x20 || scalar.value > 0x7E }

    static func inFragmentSet(_ scalar: Unicode.Scalar) -> Bool {
        inC0ControlSet(scalar) || scalar == " " || scalar == "\"" || scalar == "<" || scalar == ">" || scalar == "`"
    }

    /// The query percent-encode set of a special URL, which includes the apostrophe.
    static func inQuerySet(_ scalar: Unicode.Scalar) -> Bool {
        inC0ControlSet(scalar) || scalar == " " || scalar == "\"" || scalar == "#" || scalar == "<" || scalar == ">"
            || scalar == "'"
    }

    static func inPathSet(_ scalar: Unicode.Scalar) -> Bool {
        inC0ControlSet(scalar) || scalar == " " || scalar == "\"" || scalar == "#" || scalar == "<" || scalar == ">"
            || scalar == "?" || scalar == "^" || scalar == "`" || scalar == "{" || scalar == "}"
    }

    static func inUserinfoSet(_ scalar: Unicode.Scalar) -> Bool {
        inPathSet(scalar) || "/:;=@[\\]^|".unicodeScalars.contains(scalar)
    }

    static func percentEncode<S: Sequence>(
        _ scalars: S, isEncoded: (Unicode.Scalar) -> Bool
    ) -> String where S.Element == Unicode.Scalar {
        var output = ""
        for scalar in scalars {
            if isEncoded(scalar) {
                for byte in String(scalar).utf8 {
                    output += "%" + String(byte, radix: 16, uppercase: true).leftPadded(2)
                }
            } else {
                output.unicodeScalars.append(scalar)
            }
        }
        return output
    }

    // MARK: Small helpers

    static func isASCIIAlpha(_ scalar: Unicode.Scalar) -> Bool {
        (scalar.value >= 0x41 && scalar.value <= 0x5A) || (scalar.value >= 0x61 && scalar.value <= 0x7A)
    }

    static func isASCIIDigit(_ scalar: Unicode.Scalar) -> Bool { scalar.value >= 0x30 && scalar.value <= 0x39 }

    static func hexValue(_ byte: UInt8) -> Int? {
        switch byte {
        case 0x30...0x39: Int(byte) - 0x30
        case 0x41...0x46: Int(byte) - 0x41 + 10
        case 0x61...0x66: Int(byte) - 0x61 + 10
        default: nil
        }
    }

    /// `decodeURIComponent`: percent-decodes UTF-8, and returns nil where the JavaScript function throws.
    public static func decodeURIComponent(_ text: String) -> String? {
        var bytes: [UInt8] = []
        let source = Array(text.utf8)
        var index = 0
        while index < source.count {
            if source[index] == 0x25 {
                guard index + 2 < source.count, let high = hexValue(source[index + 1]),
                      let low = hexValue(source[index + 2]) else { return nil }
                bytes.append(UInt8(high * 16 + low))
                index += 3
            } else {
                bytes.append(source[index])
                index += 1
            }
        }
        return String(bytes: bytes, encoding: .utf8)
    }
}

private extension String {
    func leftPadded(_ width: Int) -> String {
        count >= width ? self : String(repeating: "0", count: width - count) + self
    }
}
