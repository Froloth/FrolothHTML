// This file is a Swift port of the rules of Turndown 7.2.5 (https://github.com/mixmark-io/turndown) and of the
// strikethrough, task list, and highlighted code rules of turndown-plugin-gfm 1.0.2
// (https://github.com/mixmark-io/turndown-plugin-gfm), together with the rules of
// `Tools/ribbonpage-bundle/entry.cjs`. It is changed to work on the converter's working tree (`MarkdownTree`).
//
// Turndown and turndown-plugin-gfm are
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

extension MarkdownTree {
    // The switch of `replacement` is a dispatch table: each case calls one function or builds one short string.
    // swiftlint:disable cyclomatic_complexity

    /// The `replacement` function of a rule. The options are those of the production converter:
    /// `atx` headings, `fenced` code, `*` bullets, `_` emphasis, `**` strong text, `* * *` rules.
    mutating func replacement(_ rule: MRule, content: String, _ node: Int) -> String {
        switch rule {
        case .blank: upperTag(node).isBlock ? "\n\n" : ""
        case .remove: ""
        case .defaultRule: upperTag(node).isBlock ? "\n\n" + content + "\n\n" : content
        case .paragraph: "\n\n" + content + "\n\n"
        case .lineBreak: "  \n"
        case .heading: "\n\n" + String(repeating: "#", count: nodes[node].tag.headingLevel) + " " + content + "\n\n"
        case .blockquote: "\n\n" + Self.prefixLines(JSText.trimNewlines(content), with: "> ") + "\n\n"
        case .list: listReplacement(content, node)
        case .listItem: listItemReplacement(content, node)
        case .horizontalRule: "\n\n* * *\n\n"
        case .inlineLink: linkReplacement(content, node)
        case .emphasis: JSText.trim(content).isEmpty ? "" : "_" + content + "_"
        case .strong: JSText.trim(content).isEmpty ? "" : "**" + content + "**"
        case .strikethrough: "~" + content + "~"
        case .code: Self.inlineCode(content)
        case .taskListItem: hasAttribute(node, "checked") && nodes[node].localName == "input" ? "[x] " : "[ ] "
        case .highlightedCodeBlock: highlightedCodeReplacement(node)
        case .emphasizedLink: emphasizedLinkReplacement(content, node)
        case .imageDestination: imageReplacement(node)
        case .preserveCode: codeBlockReplacement(node)
        case .semanticNotation: notationReplacement(content, node)
        case .preserveTable: tableReplacement(content, node)
        case .tableSection: content
        case .tableRow: tableRowReplacement(content, node)
        case .tableCell: tableCellReplacement(content, node)
        case .tableCellBreak: "<br>"
        }
    }

    // swiftlint:enable cyclomatic_complexity

    // MARK: Turndown rules

    /// `content.replace(/^/gm, prefix)`: the prefix goes at the start of the text and after every line terminator.
    private static func prefixLines(_ text: String, with prefix: String) -> String {
        var output = prefix
        for scalar in text.unicodeScalars {
            output.unicodeScalars.append(scalar)
            if JSText.isLineTerminator(scalar.value) { output += prefix }
        }
        return output
    }

    private func listReplacement(_ content: String, _ node: Int) -> String {
        let parent = nodes[node].parent
        if parent != -1, upperTag(parent) == .li, lastElementChild(parent) == node { return "\n" + content }
        return "\n\n" + content + "\n\n"
    }

    private func listItemReplacement(_ content: String, _ node: Int) -> String {
        var prefix = "*   "
        let parent = nodes[node].parent
        if parent != -1, upperTag(parent) == .ol {
            let index = nodes[node].elementIndex
            if let start = attribute(parent, "start"), !start.isEmpty {
                prefix = JSText.numberString(start, adding: index) + ".  "
            } else {
                prefix = String(index + 1) + ".  "
            }
        }
        let isParagraph = content.utf8.last == 0x0A
        let body = JSText.trimNewlines(content) + (isParagraph ? "\n" : "")
        // `content.replace(/\n/gm, '\n' + ' '.repeat(prefix.length))`: the prefix is ASCII.
        let indent = "\n" + String(repeating: " ", count: prefix.utf8.count)
        var output = prefix
        for scalar in body.unicodeScalars {
            if scalar == "\n" { output += indent } else { output.unicodeScalars.append(scalar) }
        }
        return output + (nodes[node].next != -1 ? "\n" : "")
    }

    private func linkReplacement(_ content: String, _ node: Int) -> String {
        let href = Self.escapeLinkDestination(attribute(node, "href") ?? "")
        var title = ""
        for scalar in Self.cleanAttribute(attribute(node, "title")).unicodeScalars {
            if scalar == "\"" { title += "\\" }
            title.unicodeScalars.append(scalar)
        }
        return "[" + content + "](" + href + (title.isEmpty ? "" : " \"" + title + "\"") + ")"
    }

    /// `escapeLinkDestination`: escapes `<`, `>`, `(`, and `)`, and wraps a destination with a space in `<>`.
    private static func escapeLinkDestination(_ destination: String) -> String {
        var escaped = ""
        for scalar in destination.unicodeScalars {
            if scalar == "<" || scalar == ">" || scalar == "(" || scalar == ")" { escaped += "\\" }
            escaped.unicodeScalars.append(scalar)
        }
        return escaped.unicodeScalars.contains(" ") ? "<" + escaped + ">" : escaped
    }

    /// `cleanAttribute`: `attribute.replace(/(\n+\s*)+/g, '\n')`. Each run that starts with a line feed
    /// and continues with whitespace becomes one line feed.
    private static func cleanAttribute(_ attribute: String?) -> String {
        guard let attribute, !attribute.isEmpty else { return "" }
        var output = ""
        var skipping = false
        for scalar in attribute.unicodeScalars {
            if scalar == "\n" {
                if !skipping { output += "\n" }
                skipping = true
            } else if skipping, JSText.isSpace(scalar.value) {
                continue
            } else {
                skipping = false
                output.unicodeScalars.append(scalar)
            }
        }
        return output
    }

    /// The `code` rule: spaces replace line breaks, and the delimiter is longer than any run of backticks inside.
    private static func inlineCode(_ content: String) -> String {
        content.isEmpty ? "" : codeSpan(replacingLineBreaks(in: content))
    }

    /// `content.replace(/\r?\n|\r/g, ' ')`: a CR LF pair is one line break.
    private static func replacingLineBreaks(in content: String) -> String {
        var output = ""
        var previousWasCR = false
        for scalar in content.unicodeScalars {
            if scalar == "\n" {
                if !previousWasCR { output += " " }
                previousWasCR = false
            } else if scalar == "\r" {
                output += " "
                previousWasCR = true
            } else {
                output.unicodeScalars.append(scalar)
                previousWasCR = false
            }
        }
        return output
    }

    private static func codeSpan(_ content: String) -> String {
        let scalars = Array(content.unicodeScalars)
        let extraSpace = needsCodeSpacing(scalars) ? " " : ""
        var runs = Set<Int>()
        var run = 0
        for scalar in scalars {
            if scalar == "`" {
                run += 1
            } else {
                if run > 0 { runs.insert(run) }
                run = 0
            }
        }
        if run > 0 { runs.insert(run) }
        var length = 1
        while runs.contains(length) { length += 1 }
        let delimiter = String(repeating: "`", count: length)
        return delimiter + extraSpace + content + extraSpace + delimiter
    }

    /// `/^`|^ .*?[^ ].* $|`$/.test(content)`. The dot does not match a line terminator.
    private static func needsCodeSpacing(_ scalars: [Unicode.Scalar]) -> Bool {
        guard let first = scalars.first, let last = scalars.last else { return false }
        if first == "`" || last == "`" { return true }
        guard scalars.count >= 3, first == " ", last == " " else { return false }
        let interior = scalars[1..<(scalars.count - 1)]
        let terminators = interior.filter { JSText.isLineTerminator($0.value) }.count
        if terminators >= 2 { return false }
        if terminators == 1 { return true }
        return interior.contains { $0 != " " }
    }

    // MARK: GFM plugin rules

    private func highlightedCodeReplacement(_ node: Int) -> String {
        let language = Self.highlightLanguage(in: className(node)) ?? ""
        return "\n\n```" + language + "\n" + textContent(nodes[node].first) + "\n```\n\n"
    }

    /// The first match of `/highlight-(?:text|source)-([a-z0-9]+)/` in a class name: the language.
    static func highlightLanguage(in className: String) -> String? {
        let bytes = Array(className.utf8)
        let marker = Array("highlight-".utf8)
        let kinds = [Array("text-".utf8), Array("source-".utf8)]
        var index = 0
        while index + marker.count <= bytes.count {
            defer { index += 1 }
            guard bytes[index..<(index + marker.count)].elementsEqual(marker) else { continue }
            let afterMarker = index + marker.count
            for kind in kinds where bytes[afterMarker...].starts(with: kind) {
                let start = afterMarker + kind.count
                var end = start
                while end < bytes.count, (bytes[end] >= 0x61 && bytes[end] <= 0x7A)
                    || (bytes[end] >= 0x30 && bytes[end] <= 0x39) {
                    end += 1
                }
                if end > start { return String(utf8Bytes: bytes[start..<end]) }
            }
        }
        return nil
    }

    // MARK: Rules of entry.cjs

    /// `emphasizedLink`: moves the emphasis marker inside the link label, so `**[label](url)**` becomes
    /// `[**label**](url)`. `content` is `[label](destination)`; the label ends at the last `](`.
    private func emphasizedLinkReplacement(_ content: String, _ node: Int) -> String {
        let tag = nodes[node].tag
        let marker = tag == .strong || tag == .b ? "**" : "_"
        let scalars = Array(content.unicodeScalars)
        // `/^\[(.+)\]\(/s`: the label is at least one scalar, and `.+` is greedy.
        guard scalars.first == "[", scalars.count >= 4 else { return content }
        var closing = scalars.count - 2
        while closing >= 2 {
            if scalars[closing] == "]", scalars[closing + 1] == "(" { break }
            closing -= 1
        }
        guard closing >= 2 else { return content }
        var output = "["
        output += marker
        output.unicodeScalars.append(contentsOf: scalars[1..<closing])
        output += marker
        output.unicodeScalars.append(contentsOf: scalars[closing...])
        return output
    }

    /// `imageDestination`: `![alt](destination)`, where the destination is `<url>` or, with an image marker,
    /// `<marker><n>-end` for the n-th image of the conversion.
    private mutating func imageReplacement(_ node: Int) -> String {
        guard let url = attribute(node, "src"), !url.isEmpty else { return "" }
        let destination: String
        if let marker = imageMarker, !marker.isEmpty {
            imageURLs.append(url)
            destination = marker + String(imageURLs.count) + "-end"
        } else {
            destination = "<" + url + ">"
        }
        var alt = ""
        var inWhitespace = false
        for scalar in (attribute(node, "alt") ?? "").unicodeScalars {
            if JSText.isSpace(scalar.value) {
                if !inWhitespace { alt += " " }
                inWhitespace = true
                continue
            }
            inWhitespace = false
            if scalar == "\\" || scalar == "[" || scalar == "]" { alt += "\\" }
            alt.unicodeScalars.append(scalar)
        }
        return "![" + alt + "](" + destination + ")"
    }

    /// `preserveCode`: a fenced block of the text of the `pre`, with a fence longer than any run of backticks.
    private func codeBlockReplacement(_ node: Int) -> String {
        let language = codeLanguage(node) ?? ""
        let source = textContent(node)
        var longest = 2
        var run = 0
        for scalar in source.unicodeScalars {
            if scalar == "`" {
                run += 1
                longest = max(longest, run)
            } else {
                run = 0
            }
        }
        let fence = String(repeating: "`", count: longest + 1)
        return "\n\n" + fence + language + "\n" + source + "\n" + fence + "\n\n"
    }

    /// `codeLanguage`: the language of the first child `code`, else of the `pre`.
    private func codeLanguage(_ pre: Int) -> String? {
        var child = nodes[pre].first
        while child != -1 {
            if nodes[child].kind == .element {
                if nodes[child].tag == .code, let language = markedCodeLanguage(child) { return language }
                // `:scope > code` matches the first direct child `code`; only that child counts.
                if nodes[child].tag == .code { break }
            }
            child = nodes[child].next
        }
        return markedCodeLanguage(pre)
    }

    /// `markedCodeLanguage`: the `data-language` attribute, else a `language-` or `lang-` class.
    private func markedCodeLanguage(_ node: Int) -> String? {
        if let value = attribute(node, "data-language") {
            let language = JSText.trim(value)
            if !language.isEmpty, language.unicodeScalars.allSatisfy({ !JSText.isSpace($0.value) && $0 != "`" }) {
                return language
            }
        }
        return Self.classLanguage(className(node))
    }

    /// `className.match(/(?:^|\s)(?:language|lang)-([^\s`]+)(?=\s|$)/)?.[1]`.
    private static func classLanguage(_ className: String) -> String? {
        var tokens: [String] = []
        var current = String.UnicodeScalarView()
        for scalar in className.unicodeScalars {
            if JSText.isSpace(scalar.value) {
                if !current.isEmpty { tokens.append(String(current)) }
                current = String.UnicodeScalarView()
            } else {
                current.append(scalar)
            }
        }
        if !current.isEmpty { tokens.append(String(current)) }
        for token in tokens {
            for prefix in ["language-", "lang-"] where token.utf8.starts(with: prefix.utf8) {
                let rest = String(token.unicodeScalars.dropFirst(prefix.count))
                if !rest.isEmpty, !rest.unicodeScalars.contains("`") { return rest }
            }
        }
        return nil
    }

    /// `semanticNotation`: inline and display math, and the footnote reference and text that the
    /// normalization wrote as elements with a notation attribute.
    private func notationReplacement(_ content: String, _ node: Int) -> String {
        let notation = attribute(node, notationAttribute) ?? ""
        if notation == "inline" { return "$" + textContent(node) + "$" }
        if notation == "display" { return "\n\n$$\n" + textContent(node) + "\n$$\n\n" }
        if notation.utf8.starts(with: "note-".utf8) {
            let lines = JSText.splitLines(JSText.trim(content))
            return "\n\n[^" + String(notation.unicodeScalars.dropFirst(5)) + "]: "
                + lines.joined(separator: "\n    ") + "\n\n"
        }
        return "[^" + notation + "]"
    }
}
