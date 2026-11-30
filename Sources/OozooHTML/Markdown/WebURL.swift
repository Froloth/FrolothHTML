import Foundation

/// An `http` or `https` URL, parsed and serialized as the WHATWG URL Standard does for `new URL(input, base)`.
/// The converter needs it for `absolute()` of `entry.cjs`: resolve a link or an image against the page URL,
/// and keep the result only when it is `http` or `https`. `Foundation.URL` follows RFC 3986, which differs
/// in the normalization of the result.
///
/// The host parser uses Foundation for internationalized domain names. Checked against WebKit `new URL`
/// on macOS 27.2 (2026-11-27).
public struct WebURL: Sendable {
    public internal(set) var scheme: String
    public internal(set) var username = ""
    public internal(set) var password = ""
    public internal(set) var host: String
    public internal(set) var port: Int?
    public internal(set) var path: [String]
    public internal(set) var query: String?
    public internal(set) var fragment: String?

    /// `url.href`.
    public var href: String { serialized(includingFragment: true) }

    /// `url.href` after `url.hash = ''`.
    public var hrefWithoutFragment: String { serialized(includingFragment: false) }

    /// `url.hash` without the leading `#`: empty when there is no fragment or the fragment is empty.
    public var hash: String { fragment ?? "" }

    private func serialized(includingFragment: Bool) -> String {
        var output = scheme + "://"
        if !username.isEmpty || !password.isEmpty {
            output += username
            if !password.isEmpty { output += ":" + password }
            output += "@"
        }
        output += host
        if let port { output += ":" + String(port) }
        output += path.isEmpty ? "/" : path.map { "/" + $0 }.joined()
        if let query { output += "?" + query }
        if includingFragment, let fragment { output += "#" + fragment }
        return output
    }

    /// `absolute(value, source)` of `entry.cjs`: the `href` of `new URL(value, source)` when its protocol
    /// is `https:` or `http:`; else nil, also when the parse fails.
    public static func absolute(_ value: String?, base: WebURL?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return parse(value, base: base)?.href
    }

    private static let defaultPorts = ["http": 80, "https": 443]

    // MARK: Parsing

    /// The basic URL parser for a special scheme. It returns nil for a failure and for any scheme but
    /// `http` and `https`, as the caller treats both the same.
    public static func parse(_ input: String, base: WebURL? = nil) -> WebURL? {
        var scalars = Array(input.unicodeScalars.drop(while: { $0.value <= 0x20 }))
        while let last = scalars.last, last.value <= 0x20 { scalars.removeLast() }
        scalars.removeAll { $0 == "\t" || $0 == "\n" || $0 == "\r" }

        guard let scheme = leadingScheme(scalars) else {
            guard let base else { return nil }
            return relative(scalars[...], base: base)
        }
        guard scheme.name == "http" || scheme.name == "https" else { return nil }
        let rest = scalars[scheme.length...]
        if let base, base.scheme == scheme.name, !(rest.first == "/" && rest.dropFirst().first == "/") {
            return relative(rest, base: base)
        }
        return withAuthority(rest.drop { $0 == "/" || $0 == "\\" }, scheme: scheme.name)
    }

    /// The scheme at the start of the input, and the number of scalars it takes with its colon.
    private static func leadingScheme(_ scalars: [Unicode.Scalar]) -> (name: String, length: Int)? {
        guard let first = scalars.first, isASCIIAlpha(first) else { return nil }
        var index = 1
        while index < scalars.count, isASCIIAlpha(scalars[index]) || isASCIIDigit(scalars[index])
                || scalars[index] == "+" || scalars[index] == "-" || scalars[index] == "." {
            index += 1
        }
        guard index < scalars.count, scalars[index] == ":" else { return nil }
        var name = String.UnicodeScalarView()
        name.append(contentsOf: scalars[0..<index])
        return (String(name).lowercased(), index + 1)
    }

    /// The relative state of the basic URL parser, for a base with a special scheme.
    private static func relative(_ input: ArraySlice<Unicode.Scalar>, base: WebURL) -> WebURL? {
        var url = base
        url.fragment = nil
        guard let first = input.first else { return url }
        switch first {
        case "/", "\\":
            if let second = input.dropFirst().first, second == "/" || second == "\\" {
                return withAuthority(input.drop { $0 == "/" || $0 == "\\" }, scheme: base.scheme)
            }
            url.path = []
            applyRest(input.dropFirst(), to: &url)
        case "?":
            applyRest(input, to: &url, keepingPath: true)
        case "#":
            applyRest(input, to: &url, keepingPath: true)
            url.query = base.query
        default:
            url.query = nil
            if !url.path.isEmpty { url.path.removeLast() }
            applyRest(input, to: &url)
        }
        return url
    }

    /// The authority, then the path, query, and fragment.
    private static func withAuthority(_ input: ArraySlice<Unicode.Scalar>, scheme: String) -> WebURL? {
        let end = input.firstIndex { $0 == "/" || $0 == "\\" || $0 == "?" || $0 == "#" } ?? input.endIndex
        let authority = Array(input[input.startIndex..<end])
        guard !authority.isEmpty else { return nil }
        var userinfo: [Unicode.Scalar] = []
        var hostPart = authority[...]
        if let atSign = authority.lastIndex(of: "@") {
            userinfo = Array(authority[0..<atSign])
            hostPart = authority[(atSign + 1)...]
        }
        guard let (host, port) = hostAndPort(Array(hostPart), scheme: scheme) else { return nil }
        var url = WebURL(scheme: scheme, host: host, port: port, path: [])
        if !userinfo.isEmpty {
            let colon = userinfo.firstIndex(of: ":") ?? userinfo.endIndex
            url.username = percentEncode(userinfo[0..<colon], isEncoded: inUserinfoSet)
            if colon < userinfo.endIndex {
                url.password = percentEncode(userinfo[(colon + 1)...], isEncoded: inUserinfoSet)
            }
        }
        var remainder = input[end...]
        // Path start state: the first slash only starts the path.
        if let first = remainder.first, first == "/" || first == "\\" { remainder = remainder.dropFirst() }
        applyRest(remainder, to: &url)
        return url
    }

    /// Host and port of an authority. A port is digits, at most 65535; the default port is dropped.
    private static func hostAndPort(_ text: [Unicode.Scalar], scheme: String) -> (String, Int?)? {
        var hostText = text[...]
        var portText: ArraySlice<Unicode.Scalar> = []
        if text.first == "[" {
            guard let close = text.firstIndex(of: "]") else { return nil }
            hostText = text[0...close]
            if close + 1 < text.count {
                guard text[close + 1] == ":" else { return nil }
                portText = text[(close + 2)...]
            }
        } else if let colon = text.firstIndex(of: ":") {
            hostText = text[0..<colon]
            portText = text[(colon + 1)...]
        }
        guard let host = parseHost(String(String.UnicodeScalarView(hostText))) else { return nil }
        guard !portText.isEmpty else { return (host, nil) }
        guard portText.allSatisfy(isASCIIDigit) else { return nil }
        let significantDigits = portText.drop(while: { $0 == "0" })
        let number = significantDigits.isEmpty ? 0 : Int(String(String.UnicodeScalarView(significantDigits)))
        guard let port = number, port <= 65535 else { return nil }
        return (host, port == defaultPorts[scheme] ? nil : port)
    }

    /// Path state, query state, and fragment state for the text that follows the authority.
    private static func applyRest(
        _ rest: ArraySlice<Unicode.Scalar>, to url: inout WebURL, keepingPath: Bool = false
    ) {
        var index = rest.startIndex
        if !keepingPath {
            index = parsePath(rest, into: &url)
            url.query = nil
        }
        if index < rest.endIndex, rest[index] == "?" {
            let end = rest[index...].firstIndex(of: "#") ?? rest.endIndex
            url.query = percentEncode(rest[(index + 1)..<end], isEncoded: inQuerySet)
            index = end
        }
        if index < rest.endIndex, rest[index] == "#" {
            url.fragment = percentEncode(rest[(index + 1)...], isEncoded: inFragmentSet)
        }
    }

    /// Path state: appends the segments up to the first `?` or `#`, and returns the index of that character,
    /// or the end of the text.
    private static func parsePath(_ rest: ArraySlice<Unicode.Scalar>, into url: inout WebURL) -> Int {
        var index = rest.startIndex
        var segment = ""
        while index < rest.endIndex, rest[index] != "?", rest[index] != "#" {
            let scalar = rest[index]
            index += 1
            guard scalar == "/" || scalar == "\\" else {
                segment += percentEncode([scalar], isEncoded: inPathSet)
                continue
            }
            appendSegment(segment, endsAtSlash: true, to: &url)
            segment = ""
        }
        appendSegment(segment, endsAtSlash: false, to: &url)
        return index
    }

    /// The end of a path segment: `..` removes the last segment, `.` adds none, and the segment before the
    /// end of the path leaves an empty segment behind a dot segment.
    private static func appendSegment(_ segment: String, endsAtSlash: Bool, to url: inout WebURL) {
        if isDoubleDot(segment) {
            if !url.path.isEmpty { url.path.removeLast() }
            if !endsAtSlash { url.path.append("") }
        } else if isSingleDot(segment) {
            if !endsAtSlash { url.path.append("") }
        } else {
            url.path.append(segment)
        }
    }

    private static func isSingleDot(_ segment: String) -> Bool {
        segment == "." || segment.lowercased() == "%2e"
    }

    private static func isDoubleDot(_ segment: String) -> Bool {
        ["..", ".%2e", "%2e.", "%2e%2e"].contains(segment.lowercased())
    }
}
