// This file is part of the Swift port of Mozilla Readability 0.6.0 (https://github.com/mozilla/readability,
// tag 0.6.0, commit 04fd32f72b448c12b02ba6c40928b67e510bac49), plan N5 and ADR-0004.
// Changes: `_fixRelativeUris` of `Readability.js` resolves URLs with `WebURL`, the WHATWG URL parser of
// `FrolothHTML` that the Markdown converter uses, instead of `new URL(uri, baseURI)`. The `srcset` rewrite
// is a hand-written matcher for `srcsetUrl`, with the backtracking order of the regular expression.
//
// Readability is
//
//   Copyright (c) 2010 Arc90 Inc
//
//   Licensed under the Apache License, Version 2.0 (the "License");
//   you may not use this file except in compliance with the License.
//   You may obtain a copy of the License at
//
//       http://www.apache.org/licenses/LICENSE-2.0
//
//   Unless required by applicable law or agreed to in writing, software
//   distributed under the License is distributed on an "AS IS" BASIS,
//   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//   See the License for the specific language governing permissions and
//   limitations under the License.

import Foundation

extension ReadabilityParser {
    /// `document.baseURI`: the `href` of the first `base` element that has one, resolved against the
    /// document URL, or the document URL.
    private var baseURL: WebURL? {
        var base: HTMLNode?
        walkElements(document) { element in
            if element.localName == "base", element.attribute("href") != nil { base = element }
            return base == nil
        }
        guard let href = base?.attribute("href") else { return documentURL }
        return WebURL.parse(href, base: documentURL) ?? documentURL
    }

    /// `_fixRelativeUris(articleContent)`: absolute `href`, `src`, `poster`, and `srcset` URLs.
    func fixRelativeURIs(_ articleContent: HTMLNode) {
        let base = baseURL
        let keepsHashLinks = base?.href == documentURL?.href
        var resolved: [String: String] = [:]
        func toAbsoluteURI(_ uri: String) -> String {
            if keepsHashLinks, uri.utf8.first == UInt8(ascii: "#") { return uri }
            if let known = resolved[uri] { return known }
            let result = Self.resolve(uri, base: base) ?? uri
            resolved[uri] = result
            return result
        }

        for link in descendants(of: articleContent, named: "a") {
            guard let href = link.attribute("href"), !href.isEmpty else { continue }
            guard href.utf8.starts(with: "javascript:".utf8) else {
                setAttribute(link, "href", toAbsoluteURI(href))
                continue
            }
            // A link with a `javascript:` URL does not work without scripts. Keep its content.
            if link.children.count == 1, link.children[0].kind == .text {
                replaceChild(createTextNode(ReadabilityText.textContent(link)), with: link)
            } else {
                let container = createElement("span")
                moveChildren(from: link, to: container)
                replaceChild(container, with: link)
            }
        }

        for media in descendants(of: articleContent, named: ["img", "picture", "figure", "video", "audio", "source"]) {
            if let src = media.attribute("src"), !src.isEmpty { setAttribute(media, "src", toAbsoluteURI(src)) }
            if let poster = media.attribute("poster"), !poster.isEmpty {
                setAttribute(media, "poster", toAbsoluteURI(poster))
            }
            if let srcset = media.attribute("srcset"), !srcset.isEmpty {
                setAttribute(media, "srcset", ReadabilityPatterns.replaceSrcsetURLs(srcset, toAbsoluteURI))
            }
        }
    }

    /// `new URL(uri, base).href`, or nil when the constructor throws. An absolute URL of another scheme is
    /// kept as it is, apart from the scheme in lower case and the characters that the URL parser removes.
    static func resolve(_ uri: String, base: WebURL?) -> String? {
        if let url = WebURL.parse(uri, base: base) { return url.href }
        var scalars = Array(uri.unicodeScalars.drop { $0.value <= 0x20 })
        while let last = scalars.last, last.value <= 0x20 { scalars.removeLast() }
        scalars.removeAll { $0 == "\t" || $0 == "\n" || $0 == "\r" }
        guard let colon = scalars.firstIndex(of: ":"), colon > 0 else { return nil }
        let scheme = scalars[0..<colon]
        func isLetter(_ scalar: Unicode.Scalar) -> Bool {
            (scalar.value >= 0x41 && scalar.value <= 0x5A) || (scalar.value >= 0x61 && scalar.value <= 0x7A)
        }
        guard let first = scheme.first, isLetter(first), scheme.allSatisfy({
            isLetter($0) || ($0.value >= 0x30 && $0.value <= 0x39) || $0 == "+" || $0 == "-" || $0 == "."
        }) else { return nil }
        let name = String(String.UnicodeScalarView(scheme)).lowercased()
        guard name != "http", name != "https" else { return nil }
        if name == "file" { scalars = Self.normalizedDriveLetter(scalars, schemeEnd: colon) }
        return name + String(String.UnicodeScalarView(scalars[colon...]))
    }

    /// The URL parser writes the first path segment of a `file:` URL with a Windows drive letter as `C:`, also
    /// when the input has `C|`.
    private static func normalizedDriveLetter(_ scalars: [Unicode.Scalar], schemeEnd: Int) -> [Unicode.Scalar] {
        var result = scalars
        var index = schemeEnd + 1
        guard index + 1 < result.count, result[index] == "/", result[index + 1] == "/" else { return result }
        index += 2
        while index < result.count, result[index] != "/", result[index] != "?", result[index] != "#" { index += 1 }
        guard index + 2 < result.count, result[index] == "/" else { return result }
        let letter = result[index + 1]
        let isLetter = (letter.value >= 0x41 && letter.value <= 0x5A) || (letter.value >= 0x61 && letter.value <= 0x7A)
        let ends = index + 3 == result.count || ["/", "?", "#", "\\"].contains(result[index + 3])
        if isLetter, result[index + 2] == "|", ends { result[index + 2] = ":" }
        return result
    }
}

extension ReadabilityPatterns {
    /// `srcset.replace(/(\S+)(\s+[\d.]+[xw])?(\s*(?:,|$))/g, (_, p1, p2, p3) => transform(p1) + (p2 || "") + p3)`.
    static func replaceSrcsetURLs(_ text: String, _ transform: (String) -> String) -> String {
        let scalars = Array(text.unicodeScalars)
        var output = String.UnicodeScalarView()
        func string(_ range: Range<Int>) -> String { String(String.UnicodeScalarView(scalars[range])) }
        var index = 0
        while index < scalars.count {
            guard let match = srcsetMatch(scalars, at: index) else {
                output.append(scalars[index])
                index += 1
                continue
            }
            output.append(contentsOf: transform(string(index..<match.urlEnd)).unicodeScalars)
            output.append(contentsOf: scalars[match.urlEnd..<match.end])
            index = match.end
        }
        return String(output)
    }

    /// The match of the expression at `start`: the URL ends at `urlEnd` and the whole match at `end`. The
    /// descriptor and the separator are the scalars between the two.
    private static func srcsetMatch(_ scalars: [Unicode.Scalar], at start: Int) -> (urlEnd: Int, end: Int)? {
        let count = scalars.count
        guard !JSText.isSpace(scalars[start].value) else { return nil }
        var urlEnd = start
        while urlEnd < count, !JSText.isSpace(scalars[urlEnd].value) { urlEnd += 1 }

        // `\S+` as long as possible, with a descriptor.
        var next = urlEnd
        while next < count, JSText.isSpace(scalars[next].value) { next += 1 }
        if next > urlEnd {
            var digits = next
            while digits < count, isNumberScalar(scalars[digits]) { digits += 1 }
            if digits > next, digits < count, scalars[digits] == "x" || scalars[digits] == "w",
               let end = separatorEnd(scalars, from: digits + 1) {
                return (urlEnd, end)
            }
        }
        // Without a descriptor.
        if let end = separatorEnd(scalars, from: urlEnd) { return (urlEnd, end) }
        // A shorter URL that ends before a comma.
        var shorter = urlEnd - 1
        while shorter > start {
            if scalars[shorter] == "," { return (shorter, shorter + 1) }
            shorter -= 1
        }
        return nil
    }

    private static func isNumberScalar(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "." || (scalar.value >= 0x30 && scalar.value <= 0x39)
    }

    /// `\s*(?:,|$)`: the index after the comma, or the end of the text.
    private static func separatorEnd(_ scalars: [Unicode.Scalar], from start: Int) -> Int? {
        var index = start
        while index < scalars.count, JSText.isSpace(scalars[index].value) { index += 1 }
        if index == scalars.count { return index }
        return scalars[index] == "," ? index + 1 : nil
    }
}
