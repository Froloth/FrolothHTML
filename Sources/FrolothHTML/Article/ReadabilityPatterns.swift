// Part of the Swift port of Mozilla Readability 0.6.0 (https://github.com/mozilla/readability,
// tag 0.6.0, commit 04fd32f72b448c12b02ba6c40928b67e510bac49), plan N5 and ADR-0004.
// Changes: the regular expressions of `REGEXPS` in `Readability.js` and `Readability-readerable.js` became
// hand-written matchers over ASCII-lowercased UTF-8 bytes and Unicode scalars. Each matcher keeps the
// semantics of the original expression, including the non-Unicode, case-insensitive matching of JavaScript.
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

/// The class and id patterns of Readability. A pattern with the `i` flag and an ASCII-only source matches
/// ASCII letters in either case, and no other character, so the text is lowercased byte by byte.
enum ReadabilityPatterns {
    /// The ASCII-lowercased UTF-8 bytes of the text.
    static func lowered(_ text: String) -> [UInt8] {
        var bytes = Array(text.utf8)
        for index in bytes.indices where bytes[index] >= 0x41 && bytes[index] <= 0x5A { bytes[index] += 0x20 }
        return bytes
    }

    private static func bytes(_ words: [String]) -> [[UInt8]] { words.map { Array($0.utf8) } }

    private static let unlikelyCandidates = bytes([
        "-ad-", "ai2html", "banner", "breadcrumbs", "combx", "comment", "community", "cover-wrap", "disqus",
        "extra", "footer", "gdpr", "header", "legends", "menu", "related", "remark", "replies", "rss",
        "shoutbox", "sidebar", "skyscraper", "social", "sponsor", "supplemental", "ad-break", "agegate",
        "pagination", "pager", "popup", "yom-remote"
    ])
    private static let okMaybeItsACandidate = bytes(["and", "article", "body", "column", "content", "main", "shadow"])
    private static let positive = bytes([
        "article", "body", "content", "entry", "hentry", "h-entry", "main", "page", "pagination", "post", "text",
        "blog", "story"
    ])
    private static let negative = bytes([
        "-ad-", "hidden", "banner", "combx", "comment", "com-", "contact", "footer", "gdpr", "masthead", "media",
        "meta", "outbrain", "promo", "related", "scroll", "share", "shoutbox", "sidebar", "skyscraper", "sponsor",
        "shopping", "tags", "widget"
    ])
    private static let byline = bytes(["byline", "author", "dateline", "writtenby", "p-author"])
    private static let videoHosts = bytes([
        "dailymotion.com", "youtube.com", "youtube-nocookie.com", "player.vimeo.com", "v.qq.com", "archive.org",
        "upload.wikimedia.org", "player.twitch.tv"
    ])

    static func contains(_ haystack: [UInt8], any needles: [[UInt8]]) -> Bool {
        needles.contains { contains(haystack, $0) }
    }

    /// Whether the needle occurs in the haystack.
    static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard let first = needle.first else { return true }
        let count = haystack.count - needle.count
        guard count >= 0 else { return false }
        var index = 0
        while index <= count {
            if haystack[index] == first {
                var offset = 1
                while offset < needle.count, haystack[index + offset] == needle[offset] { offset += 1 }
                if offset == needle.count { return true }
            }
            index += 1
        }
        return false
    }

    static func isUnlikelyCandidate(_ text: [UInt8]) -> Bool { contains(text, any: unlikelyCandidates) }
    static func isOkMaybeItsACandidate(_ text: [UInt8]) -> Bool { contains(text, any: okMaybeItsACandidate) }
    static func isPositive(_ text: [UInt8]) -> Bool { contains(text, any: positive) }
    static func isByline(_ text: [UInt8]) -> Bool { contains(text, any: byline) }

    /// `negative`: the words, and `hid` as a word of its own: `^hid$| hid$| hid |^hid `.
    static func isNegative(_ text: [UInt8]) -> Bool {
        if contains(text, any: negative) { return true }
        let hid = Array("hid".utf8)
        let spaced = Array(" hid".utf8)
        if text == hid || text.starts(with: hid + [0x20]) { return true }
        return text.count >= 4 && (text.suffix(4).elementsEqual(spaced) || contains(text, spaced + [0x20]))
    }

    /// `videos`: `//` then an optional `www.`, then one of the video hosts, in either case.
    static func isAllowedVideo(_ value: String) -> Bool {
        let text = lowered(value)
        guard text.count >= 2 else { return false }
        let www = Array("www.".utf8)
        for index in 0..<(text.count - 1) where text[index] == 0x2F && text[index + 1] == 0x2F {
            let start = index + 2
            if videoHosts.contains(where: { startsWith(text, $0, at: start) }) { return true }
            if startsWith(text, www, at: start), videoHosts.contains(where: { startsWith(text, $0, at: start + 4) }) {
                return true
            }
        }
        return false
    }

    private static func startsWith(_ text: [UInt8], _ prefix: [UInt8], at start: Int) -> Bool {
        start + prefix.count <= text.count && text[start..<(start + prefix.count)].elementsEqual(prefix)
    }

    /// `shareElements`: `(\b|_)(share|sharedaddy)(\b|_)`.
    static func isShareElement(_ matchString: String) -> Bool {
        let text = lowered(matchString)
        func isWord(_ byte: UInt8) -> Bool {
            (byte >= 0x61 && byte <= 0x7A) || (byte >= 0x30 && byte <= 0x39) || byte == 0x5F
        }
        func isBoundary(_ index: Int) -> Bool {
            let before = index > 0 && isWord(text[index - 1])
            let after = index < text.count && isWord(text[index])
            return before != after
        }
        for word in [Array("share".utf8), Array("sharedaddy".utf8)] {
            guard text.count >= word.count else { continue }
            for index in 0...(text.count - word.count) where startsWith(text, word, at: index) {
                let end = index + word.count
                let leading = isBoundary(index) || (index > 0 && text[index - 1] == 0x5F)
                let trailing = isBoundary(end) || (end < text.count && text[end] == 0x5F)
                if leading && trailing { return true }
            }
        }
        return false
    }

    /// `hashUrl`: `^#.+`.
    static func isHashURL(_ value: String) -> Bool {
        var scalars = value.unicodeScalars.makeIterator()
        guard scalars.next() == "#", let second = scalars.next() else { return false }
        return !JSText.isLineTerminator(second.value)
    }

    /// `/\.(jpg|jpeg|png|webp)/` with or without the `i` flag.
    static func containsImageExtension(_ value: String, ignoringCase: Bool) -> Bool {
        imageExtensionRange(Array(value.utf8), ignoringCase: ignoringCase, from: 0) != nil
    }

    private static let imageExtensions = bytes(["jpg", "jpeg", "png", "webp"])

    /// The index after the first `.` + extension at or after `from`, in the UTF-8 bytes.
    static func imageExtensionRange(_ text: [UInt8], ignoringCase: Bool, from: Int) -> (start: Int, end: Int)? {
        let source = ignoringCase ? lowered(String(utf8Bytes: text)) : text
        guard source.count > from else { return nil }
        for index in from..<source.count where source[index] == 0x2E {
            for ext in imageExtensions where startsWith(source, ext, at: index + 1) {
                return (index, index + 1 + ext.count)
            }
        }
        return nil
    }

    /// `/\.(jpg|jpeg|png|webp)\s+\d/`: an extension, then white space, then an ASCII digit.
    static func hasImageExtensionBeforeDigit(_ value: String) -> Bool {
        let scalars = Array(value.unicodeScalars)
        var index = 0
        while index < scalars.count {
            if scalars[index] == "." {
                for ext in ["jpg", "jpeg", "png", "webp"] {
                    let word = Array(ext.unicodeScalars)
                    guard index + 1 + word.count <= scalars.count,
                          Array(scalars[(index + 1)..<(index + 1 + word.count)]) == word else { continue }
                    var next = index + 1 + word.count
                    let spaceStart = next
                    while next < scalars.count, JSText.isSpace(scalars[next].value) { next += 1 }
                    if next > spaceStart, next < scalars.count, (0x30...0x39).contains(scalars[next].value) {
                        return true
                    }
                }
            }
            index += 1
        }
        return false
    }

    /// `/^\s*\S+\.(jpg|jpeg|png|webp)\S*\s*$/`: one token with an image extension after its first character.
    static func isImageFileToken(_ value: String) -> Bool {
        let token = JSText.trim(value)
        guard !token.isEmpty, !token.unicodeScalars.contains(where: { JSText.isSpace($0.value) }) else { return false }
        let bytes = Array(token.utf8)
        var from = 0
        while let found = imageExtensionRange(bytes, ignoringCase: false, from: from) {
            if found.start >= 1 { return true }
            from = found.start + 1
        }
        return false
    }

    /// The UTF-16 length of a string, as `String.length` of JavaScript.
    static func length(_ text: String) -> Int { text.utf16.count }

    /// `string.split(/\s+/).length`: one more than the number of white space runs.
    static func wordCount(_ text: String) -> Int {
        var runs = 0
        var inRun = false
        for scalar in text.unicodeScalars {
            if JSText.isSpace(scalar.value) {
                if !inRun { runs += 1 }
                inRun = true
            } else {
                inRun = false
            }
        }
        return runs + 1
    }

    /// `string.replace(/\s{2,}/g, " ")`.
    static func collapseSpaces(_ text: String) -> String {
        var output = String.UnicodeScalarView()
        var run: [Unicode.Scalar] = []
        func flush() {
            if run.count == 1 { output.append(run[0]) } else if run.count > 1 { output.append(" ") }
            run.removeAll(keepingCapacity: true)
        }
        for scalar in text.unicodeScalars {
            if JSText.isSpace(scalar.value) { run.append(scalar) } else {
                flush()
                output.append(scalar)
            }
        }
        flush()
        return String(output)
    }

    /// The number of commas of `commas`: `,` and its variants of other scripts.
    static func commaCount(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { count, scalar in
            switch scalar.value {
            case 0x2C, 0x60C, 0xFE50, 0xFE10, 0xFE11, 0x2E41, 0x2E34, 0x2E32, 0xFF0C: count + 1
            default: count
            }
        }
    }

    /// `text.search(/\.( |$)/) !== -1`: a period followed by a space or the end of the text.
    static func hasSentenceEnd(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        for index in scalars.indices where scalars[index] == "." {
            if index + 1 == scalars.count || scalars[index + 1] == " " { return true }
        }
        return false
    }

    /// `adWords` and `loadingWords` against the whole text, with the `iu` flags.
    static func isAdOrLoadingWord(_ text: String) -> Bool {
        let lower = text.lowercased()
        if adWords.contains(lower) { return true }
        if loadingWords.contains(lower) { return true }
        for word in loadingWords where lower.hasPrefix(word) {
            let rest = lower.dropFirst(word.count)
            if rest == "…" || rest == "..." { return true }
        }
        return false
    }

    private static let adWords: Set<String> = [
        "ad", "advertising", "advertisement", "pub", "publicité", "werb", "werbung", "广告", "реклама", "anuncio"
    ]
    private static let loadingWords: Set<String> = ["loading", "正在加载", "загрузка", "chargement", "cargando"]
}

extension ReadabilityPatterns {
    /// `parseInt(text, 10)`: leading white space, an optional sign, and the decimal digits that follow.
    /// It returns nil for NaN.
    static func parseInt(_ text: String) -> Double? {
        var scalars = Substring(JSText.trim(text)).unicodeScalars[...]
        var sign = 1.0
        if let first = scalars.first, first == "+" || first == "-" {
            sign = first == "-" ? -1 : 1
            scalars = scalars.dropFirst()
        }
        var value = 0.0
        var digits = 0
        for scalar in scalars {
            guard scalar.value >= 0x30, scalar.value <= 0x39 else { break }
            value = value * 10 + Double(scalar.value - 0x30)
            digits += 1
        }
        return digits == 0 ? nil : sign * value
    }
}
