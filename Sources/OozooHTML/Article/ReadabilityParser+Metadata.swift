// This file is part of the Swift port of Mozilla Readability 0.6.0 (https://github.com/mozilla/readability,
// tag 0.6.0, commit 04fd32f72b448c12b02ba6c40928b67e510bac49), plan N5 and ADR-0004.
// Changes: `_getJSONLD`, `_getArticleMetadata`, `_unescapeHtmlEntities`, and `_isUrl` of `Readability.js`
// use `JSONParser` and hand-written matchers instead of `JSON.parse` and regular expressions. Where the
// original throws a `TypeError` inside `try`, the port throws `JavaScriptError` and ignores the script
// element in the same way.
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

// MARK: JSON-LD

extension ReadabilityParser {
    private static let articleTypeWords = [
        "AdvertiserContentArticle", "NewsArticle", "AnalysisNewsArticle", "AskPublicNewsArticle",
        "BackgroundNewsArticle", "OpinionNewsArticle", "ReportageNewsArticle", "ReviewNewsArticle", "Report",
        "SatiricalArticle", "ScholarlyArticle", "MedicalScholarlyArticle", "SocialMediaPosting", "BlogPosting",
        "LiveBlogPosting", "DiscussionForumPosting", "TechArticle"
    ]

    /// `jsonLdArticleTypes`: `^Article|<words>|APIReference$`, without the `i` flag.
    private func isArticleType(_ type: String) -> Bool {
        type.hasPrefix("Article") || type.hasSuffix("APIReference")
            || Self.articleTypeWords.contains { type.contains($0) }
    }

    /// `value["@type"] && value["@type"].match(jsonLdArticleTypes)`: a type that is not a string throws.
    private func matchesArticleType(_ type: JSONValue?) throws(JavaScriptError) -> Bool {
        guard let type, type.isTruthy else { return false }
        guard let text = type.stringValue else { throw JavaScriptError() }
        return isArticleType(text)
    }

    /// `/^https?\:\/\/schema\.org\/?$/`.
    private func isSchemaOrg(_ text: String) -> Bool {
        text == "http://schema.org" || text == "http://schema.org/" || text == "https://schema.org"
            || text == "https://schema.org/"
    }

    /// `_getJSONLD(doc)`: the metadata of the first `application/ld+json` script that describes an article.
    func getJSONLD() -> Metadata {
        var result: Metadata?
        for script in descendants(of: document, named: "script") {
            guard result == nil, script.attribute("type") == "application/ld+json" else { continue }
            if let metadata = try? jsonLDMetadata(of: script) { result = metadata }
        }
        return result ?? Metadata()
    }

    private func jsonLDMetadata(of script: HTMLNode) throws(JavaScriptError) -> Metadata? {
        let parsed = try JSONParser.parse(Self.strippedCDATA(ReadabilityText.textContent(script)))
        var candidate: JSONValue? = parsed
        if case .array(let items) = parsed { candidate = try firstArticle(in: items) }
        guard let article = candidate, try isSchemaContext(article.property("@context")) else { return nil }
        var node: JSONValue? = article
        let hasType = try article.property("@type")?.isTruthy ?? false
        if !hasType, case .array(let graph)? = try article.property("@graph") { node = try firstArticle(in: graph) }
        guard let node, try matchesArticleType(node.property("@type")) else { return nil }
        return try articleMetadata(of: node)
    }

    /// `(it["@type"] || "").match(jsonLdArticleTypes)` for each item: the first article.
    private func firstArticle(in items: [JSONValue]) throws(JavaScriptError) -> JSONValue? {
        for item in items {
            guard let type = try item.property("@type"), type.isTruthy else { continue }
            guard let text = type.stringValue else { throw JavaScriptError() }
            if isArticleType(text) { return item }
        }
        return nil
    }

    /// Whether `@context` is the schema.org URL, or an object with that `@vocab`. A null context throws.
    private func isSchemaContext(_ context: JSONValue?) throws(JavaScriptError) -> Bool {
        switch context {
        case .string(let text)?: return isSchemaOrg(text)
        case .null?: throw JavaScriptError()
        case .object?:
            guard let vocab = try context?.property("@vocab")?.stringValue else { return false }
            return isSchemaOrg(vocab)
        default: return false
        }
    }

    /// `content.replace(/^\s*<!\[CDATA\[|\]\]>\s*$/g, "")`.
    private static func strippedCDATA(_ text: String) -> String {
        let scalars = text.unicodeScalars
        let opening = "<![CDATA[".unicodeScalars
        let closing = "]]>".unicodeScalars
        let leading = scalars.drop(while: { JSText.isSpace($0.value) })
        let start = leading.starts(with: opening)
            ? leading.index(leading.startIndex, offsetBy: opening.count) : scalars.startIndex
        var end = scalars.endIndex
        while start < end {
            let previous = scalars.index(before: end)
            guard JSText.isSpace(scalars[previous].value) else { break }
            end = previous
        }
        let tail = scalars[start..<end].suffix(closing.count)
        end = tail.elementsEqual(closing) ? tail.startIndex : scalars.endIndex
        if start == scalars.startIndex, end == scalars.endIndex { return text }
        return String(scalars[start..<end])
    }

    private func articleMetadata(of node: JSONValue) throws(JavaScriptError) -> Metadata {
        var metadata = Metadata()
        let name = try node.property("name")?.stringValue
        let headline = try node.property("headline")?.stringValue
        if let name, let headline, !name.utf8.elementsEqual(headline.utf8) {
            // Some sites put their own name in "name" and the article title in "headline".
            let title = getArticleTitle()
            let nameMatches = textSimilarity(name, title) > 0.75
            let headlineMatches = textSimilarity(headline, title) > 0.75
            metadata.title = headlineMatches && !nameMatches ? headline : name
        } else if let name {
            metadata.title = JSText.trim(name)
        } else if let headline {
            metadata.title = JSText.trim(headline)
        }
        metadata.byline = try authorNames(of: node)
        if let description = try node.property("description")?.stringValue {
            metadata.excerpt = JSText.trim(description)
        }
        if let publisher = try node.property("publisher"), publisher.isTruthy,
           let publisherName = try publisher.property("name")?.stringValue {
            metadata.siteName = JSText.trim(publisherName)
        }
        if let date = try node.property("datePublished")?.stringValue { metadata.publishedTime = JSText.trim(date) }
        return metadata
    }

    /// The byline from `author`: the name of one author, or the names of a list, joined by commas.
    private func authorNames(of node: JSONValue) throws(JavaScriptError) -> String? {
        guard let author = try node.property("author"), author.isTruthy else { return nil }
        if let name = try author.property("name")?.stringValue { return JSText.trim(name) }
        guard case .array(let authors) = author, let first = authors.first, first.isTruthy,
              try first.property("name")?.stringValue != nil else { return nil }
        var names: [String] = []
        for item in authors where item.isTruthy {
            if let itemName = try item.property("name")?.stringValue { names.append(JSText.trim(itemName)) }
        }
        return names.joined(separator: ", ")
    }
}

// MARK: Metadata of the document

extension ReadabilityParser {
    private static let propertyPrefixes = ["article", "dc", "dcterm", "og", "twitter"]
    private static let propertyNames = ["author", "creator", "description", "published_time", "title", "site_name"]
    private static let namePrefixes = ["dc", "dcterm", "og", "twitter", "parsely", "weibo:article", "weibo:webpage"]
    private static let nameWords = ["author", "creator", "pub-date", "description", "title", "site_name"]

    private static func hasPrefix(_ scalars: [Unicode.Scalar], _ word: String, at index: Int) -> Bool {
        let letters = Array(word.unicodeScalars)
        guard index + letters.count <= scalars.count else { return false }
        for (offset, letter) in letters.enumerated() {
            var value = scalars[index + offset].value
            if value >= 0x41, value <= 0x5A { value += 0x20 }
            if value != letter.value { return false }
        }
        return true
    }

    private static func skipSpace(_ scalars: [Unicode.Scalar], _ index: Int) -> Int {
        var next = index
        while next < scalars.count, JSText.isSpace(scalars[next].value) { next += 1 }
        return next
    }

    /// `property.match(propertyPattern)[0]`, lowercased and without white space; nil for no match.
    /// The pattern is `\s*(article|dc|dcterm|og|twitter)\s*:\s*(author|creator|...)\s*`, with `i` and `g`.
    static func propertyName(_ property: String) -> String? {
        let scalars = Array(property.unicodeScalars)
        for start in scalars.indices {
            let position = skipSpace(scalars, start)
            for prefix in propertyPrefixes where hasPrefix(scalars, prefix, at: position) {
                var next = skipSpace(scalars, position + prefix.unicodeScalars.count)
                guard next < scalars.count, scalars[next] == ":" else { continue }
                next = skipSpace(scalars, next + 1)
                if let word = propertyNames.first(where: { hasPrefix(scalars, $0, at: next) }) {
                    return prefix + ":" + word
                }
            }
        }
        return nil
    }

    /// `namePattern.test(name)`:
    /// `^\s*(?:(dc|dcterm|og|twitter|parsely|weibo:(article|webpage))\s*[-\.:]\s*)?(author|...)\s*$`, with `i`.
    static func matchesNamePattern(_ name: String) -> Bool {
        let scalars = Array(JSText.trim(name).unicodeScalars)
        func isWord(at index: Int) -> Bool {
            nameWords.contains { word in
                hasPrefix(scalars, word, at: index) && index + word.unicodeScalars.count == scalars.count
            }
        }
        if isWord(at: 0) { return true }
        for prefix in namePrefixes where hasPrefix(scalars, prefix, at: 0) {
            var next = skipSpace(scalars, prefix.unicodeScalars.count)
            guard next < scalars.count, ["-", ".", ":"].contains(scalars[next]) else { continue }
            next = skipSpace(scalars, next + 1)
            if isWord(at: next) { return true }
        }
        return false
    }

    /// `a || b || c`: the first non-empty value, or the last operand.
    private func firstTruthy(_ values: [String?]) -> String? {
        for value in values where !(value ?? "").isEmpty { return value }
        return values[values.count - 1]
    }

    /// `_getArticleMetadata(jsonld)`.
    func getArticleMetadata(_ jsonLD: Metadata) -> Metadata {
        var values: [String: String] = [:]
        for element in descendants(of: document, named: "meta") {
            guard let content = element.attribute("content"), !content.isEmpty else { continue }
            var matched = false
            if let property = element.attribute("property"), !property.isEmpty,
               let name = Self.propertyName(property) {
                matched = true
                values[name] = JSText.trim(content)
            }
            if !matched, let name = element.attribute("name"), !name.isEmpty, Self.matchesNamePattern(name) {
                let key = String(String.UnicodeScalarView(
                    name.lowercased().unicodeScalars.filter { !JSText.isSpace($0.value) }
                )).replacingOccurrences(of: ".", with: ":")
                values[key] = JSText.trim(content)
            }
        }
        var metadata = Metadata()
        metadata.title = firstTruthy([
            jsonLD.title, values["dc:title"], values["dcterm:title"], values["og:title"],
            values["weibo:article:title"], values["weibo:webpage:title"], values["title"],
            values["twitter:title"], values["parsely-title"]
        ])
        if (metadata.title ?? "").isEmpty { metadata.title = getArticleTitle() }
        var articleAuthor: String?
        if let author = values["article:author"], !isURL(author) { articleAuthor = author }
        metadata.byline = firstTruthy([
            jsonLD.byline, values["dc:creator"], values["dcterm:creator"], values["author"],
            values["parsely-author"], articleAuthor
        ])
        metadata.excerpt = firstTruthy([
            jsonLD.excerpt, values["dc:description"], values["dcterm:description"], values["og:description"],
            values["weibo:article:description"], values["weibo:webpage:description"], values["description"],
            values["twitter:description"]
        ])
        metadata.siteName = firstTruthy([jsonLD.siteName, values["og:site_name"]])
        metadata.publishedTime = firstTruthy([
            jsonLD.publishedTime, values["article:published_time"], values["parsely-pub-date"], nil
        ])
        metadata.title = unescapeHTMLEntities(metadata.title)
        metadata.byline = unescapeHTMLEntities(metadata.byline)
        metadata.excerpt = unescapeHTMLEntities(metadata.excerpt)
        metadata.siteName = unescapeHTMLEntities(metadata.siteName)
        metadata.publishedTime = unescapeHTMLEntities(metadata.publishedTime)
        return metadata
    }

    /// `_isUrl(str)`: whether `new URL(str)` succeeds.
    func isURL(_ text: String) -> Bool {
        var scalars = Array(text.unicodeScalars.drop { $0.value <= 0x20 })
        while let last = scalars.last, last.value <= 0x20 { scalars.removeLast() }
        scalars.removeAll { $0 == "\t" || $0 == "\n" || $0 == "\r" }
        guard let first = scalars.first,
              (first.value >= 0x41 && first.value <= 0x5A) || (first.value >= 0x61 && first.value <= 0x7A) else {
            return false
        }
        var index = 1
        while index < scalars.count {
            let value = scalars[index].value
            let allowed = (value >= 0x41 && value <= 0x5A) || (value >= 0x61 && value <= 0x7A)
                || (value >= 0x30 && value <= 0x39) || scalars[index] == "+" || scalars[index] == "-"
                || scalars[index] == "."
            if !allowed { break }
            index += 1
        }
        guard index < scalars.count, scalars[index] == ":" else { return false }
        let scheme = String(String.UnicodeScalarView(scalars[0..<index])).lowercased()
        switch scheme {
        case "http", "https":
            return WebURL.parse(String(String.UnicodeScalarView(scalars))) != nil
        case "ftp", "ws", "wss":
            let rest = scalars[(index + 1)...].drop { $0 == "/" || $0 == "\\" }
            let authority = rest.prefix { $0 != "/" && $0 != "\\" && $0 != "?" && $0 != "#" }
            let host = authority.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first ?? []
            let name = host.split(separator: "@").last ?? []
            return !name.isEmpty && WebURL.parseHost(String(String.UnicodeScalarView(name))) != nil
        default:
            return true
        }
    }
}

// MARK: Entities

extension ReadabilityParser {
    /// `_unescapeHtmlEntities(str)`: five named references, then numeric references, in two passes.
    func unescapeHTMLEntities(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return text }
        return replaceNumericReferences(replaceNamedReferences(text))
    }

    private func replaceNamedReferences(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let table = ["quot": "\"", "amp": "&", "apos": "'", "lt": "<", "gt": ">"]
        var output = String.UnicodeScalarView()
        let scalars = Array(text.unicodeScalars)
        var index = 0
        while index < scalars.count {
            if scalars[index] == "&", let end = scalars[index...].prefix(7).firstIndex(of: ";") {
                let name = String(String.UnicodeScalarView(scalars[(index + 1)..<end]))
                if let replacement = table[name] {
                    output.append(contentsOf: replacement.unicodeScalars)
                    index = end + 1
                    continue
                }
            }
            output.append(scalars[index])
            index += 1
        }
        return String(output)
    }

    /// `/&#(?:x([0-9a-f]+)|([0-9]+));/gi`.
    private func replaceNumericReferences(_ text: String) -> String {
        guard text.contains("&#") else { return text }
        var output = String.UnicodeScalarView()
        let scalars = Array(text.unicodeScalars)
        var index = 0
        while index < scalars.count {
            if scalars[index] == "&", index + 1 < scalars.count, scalars[index + 1] == "#",
               let (value, end) = numericReference(scalars, from: index + 2) {
                output.append(Unicode.Scalar(value) ?? "\u{FFFD}")
                index = end
                continue
            }
            output.append(scalars[index])
            index += 1
        }
        return String(output)
    }

    /// The code point and the index after the `;` of a numeric reference that starts at `from`.
    private func numericReference(_ scalars: [Unicode.Scalar], from: Int) -> (UInt32, Int)? {
        var index = from
        var radix = 10.0
        if index < scalars.count, scalars[index] == "x" || scalars[index] == "X" {
            radix = 16
            index += 1
        }
        var number = 0.0
        var digits = 0
        while index < scalars.count {
            let value = scalars[index].value
            var digit: Double
            switch value {
            case 0x30...0x39: digit = Double(value - 0x30)
            case 0x41...0x46 where radix == 16: digit = Double(value - 0x41 + 10)
            case 0x61...0x66 where radix == 16: digit = Double(value - 0x61 + 10)
            default: digit = -1
            }
            if digit < 0 { break }
            number = number * radix + digit
            digits += 1
            index += 1
        }
        guard digits > 0, index < scalars.count, scalars[index] == ";" else { return nil }
        if number == 0 || number > 0x10FFFF || (number >= 0xD800 && number <= 0xDFFF) { number = 0xFFFD }
        return (UInt32(number), index + 1)
    }
}
