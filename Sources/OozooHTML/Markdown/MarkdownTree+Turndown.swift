// This file is a Swift port of the core of Turndown 7.2.5 (https://github.com/mixmark-io/turndown) and of the
// rule order that `Tools/ribbonpage-bundle/entry.cjs` builds on it. It is changed to work on the converter's
// working tree (`MarkdownTree`): `process`, `join`, `replacementForNode`, `postProcess`, and the rule lookup.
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

/// The rules of the production converter, in the order in which it finds them.
enum MRule {
    case blank
    case preserveTable
    case tableCellBreak
    case tableCell
    case semanticNotation
    case preserveCode
    case imageDestination
    case emphasizedLink
    case taskListItem
    case tableSection
    case tableRow
    case strikethrough
    case highlightedCodeBlock
    case paragraph
    case lineBreak
    case heading
    case blockquote
    case list
    case listItem
    case horizontalRule
    case inlineLink
    case emphasis
    case strong
    case code
    case remove
    case defaultRule
}

extension MarkdownTree {
    private struct ConversionFrame {
        let parent: Int
        let rule: MRule?
        var nextChild: Int
        var elementIndex = 0
        var output: [UInt8] = []
    }

    /// `turndown(input)` for a tree whose root is `root`.
    mutating func convertToMarkdown(root: Int) -> String {
        collapseWhitespace(root: root)
        annotateBlankness(root: root)
        return Self.postProcess(processChildren(of: root))
    }

    /// `postProcess`: strips leading tabs and line breaks, and trailing whitespace.
    private static func postProcess(_ output: [UInt8]) -> String {
        var start = 0
        while start < output.count, output[start] == 0x09 || output[start] == 0x0A || output[start] == 0x0D {
            start += 1
        }
        let text = String(utf8Bytes: output[start...])
        let scalars = text.unicodeScalars
        var end = scalars.endIndex
        while end > scalars.startIndex {
            let before = scalars.index(before: end)
            guard JSText.isSpace(scalars[before].value) else { break }
            end = before
        }
        return end == scalars.endIndex ? text : String(scalars[scalars.startIndex..<end])
    }

    /// Reduces children before their parent rule runs. Use an explicit stack to support deep HTML on worker threads.
    private mutating func processChildren(of root: Int) -> [UInt8] {
        var frames = [ConversionFrame(parent: root, rule: nil, nextChild: nodes[root].first)]
        while let index = frames.indices.last {
            let parent = frames[index].parent
            let child = frames[index].nextChild
            if child == -1 {
                let frame = frames.removeLast()
                guard let rule = frame.rule else { return frame.output }
                let replacement = replacementForNode(parent, rule: rule, content: String(utf8Bytes: frame.output))
                Self.join(&frames[frames.count - 1].output, replacement)
                continue
            }
            frames[index].nextChild = nodes[child].next
            let replacement: String
            switch nodes[child].kind {
            case .text:
                nodes[child].isCode = nodes[parent].isCode
                replacement = nodes[child].isCode ? nodes[child].data : JSText.escapeMarkdown(nodes[child].data)
            case .element:
                nodes[child].elementIndex = frames[index].elementIndex
                frames[index].elementIndex += 1
                nodes[child].isCode = upperTag(child) == .code || nodes[parent].isCode
                let rule = rule(for: child)
                let first = nodes[child].first
                // A blank node has no image, so skipping its children preserves image numbering.
                if rule != .blank, first != -1 {
                    frames.append(ConversionFrame(parent: child, rule: rule, nextChild: first))
                    continue
                }
                replacement = replacementForNode(child, rule: rule, content: "")
            case .comment:
                replacement = ""
            }
            Self.join(&frames[index].output, replacement)
        }
        return []
    }

    /// `join`: appends a replacement with the number of line breaks that its edges ask for, at most two.
    /// Turndown keeps the pieces in an array and examines the last one; the last piece ends with all
    /// the line breaks at the end of the output, so the byte buffer gives the same result.
    private static func join(_ output: inout [UInt8], _ replacement: String) {
        var trailing = 0
        while trailing < output.count, output[output.count - 1 - trailing] == 0x0A { trailing += 1 }
        let bytes = replacement.utf8
        var leading = 0
        for byte in bytes {
            guard byte == 0x0A else { break }
            leading += 1
        }
        output.removeLast(trailing)
        for _ in 0..<min(max(trailing, leading), 2) { output.append(0x0A) }
        output.append(contentsOf: bytes.dropFirst(leading))
    }

    /// `replacementForNode`.
    private mutating func replacementForNode(_ node: Int, rule: MRule, content: String) -> String {
        let whitespace = flankingWhitespace(node)
        let needsTrim = !whitespace.leading.isEmpty || !whitespace.trailing.isEmpty
        return whitespace.leading + replacement(rule, content: needsTrim ? JSText.trim(content) : content, node)
            + whitespace.trailing
    }

    // MARK: Rule lookup

    /// `rules.forNode`: the blank rule, then the rules in the order that `entry.cjs` and the GFM plugin
    /// leave them (the last rule added comes first), then Turndown's own rules, then the removed elements.
    /// Turndown's `keep` rule for tables and its fenced code and reference link rules never apply here:
    /// `preserveTable` and `preserveCode` come first, and the link style is `inlined`.
    func rule(for node: Int) -> MRule {
        if nodes[node].isBlank { return .blank }
        return ribbonpageRule(for: node) ?? gfmRule(for: node) ?? turndownRule(for: node)
    }

    /// The rules of `entry.cjs`, the tables, notation, code blocks, and images.
    private func ribbonpageRule(for node: Int) -> MRule? {
        let tag = nodes[node].tag
        if tag == .table { return .preserveTable }
        if upperTag(node) == .br, ancestor(of: node, where: { nodes[$0].tag == .th || nodes[$0].tag == .td }) != nil {
            return .tableCellBreak
        }
        if tag == .th || tag == .td { return .tableCell }
        if hasAttribute(node, notationAttribute) { return .semanticNotation }
        if tag == .pre { return .preserveCode }
        if tag == .img { return .imageDestination }
        return isEmphasizedLink(node) ? .emphasizedLink : nil
    }

    /// The rules of the GFM plugin that a rule of `entry.cjs` does not hide.
    private func gfmRule(for node: Int) -> MRule? {
        let tag = nodes[node].tag
        if isTaskListCheckbox(node) { return .taskListItem }
        if tag == .thead || tag == .tbody || tag == .tfoot { return .tableSection }
        if tag == .tr { return .tableRow }
        if tag == .del || tag == .s || tag == .strike { return .strikethrough }
        return isHighlightedCodeBlock(node) ? .highlightedCodeBlock : nil
    }

    private func turndownRule(for node: Int) -> MRule {
        let tag = nodes[node].tag
        if let block = Self.blockRule(tag) { return block }
        if upperTag(node) == .a, let href = attribute(node, "href"), !href.isEmpty { return .inlineLink }
        switch tag {
        case .em, .i: return .emphasis
        case .strong, .b: return .strong
        case .script, .style, .iframe: return .remove
        default: break
        }
        return upperTag(node) == .code && !isCodeBlockCode(node) ? .code : .defaultRule
    }

    private static func blockRule(_ tag: MTag) -> MRule? {
        switch tag {
        case .p: .paragraph
        case .br: .lineBreak
        case .h1, .h2, .h3, .h4, .h5, .h6: .heading
        case .blockquote: .blockquote
        case .ul, .ol: .list
        case .li: .listItem
        case .hr: .horizontalRule
        default: nil
        }
    }

    /// `node.matches('strong, b, em, i') && node.childNodes.length === 1 && ... a[href] && CJK text`.
    private func isEmphasizedLink(_ node: Int) -> Bool {
        let tag = nodes[node].tag
        guard tag == .strong || tag == .b || tag == .em || tag == .i else { return false }
        let child = nodes[node].first
        guard child != -1, nodes[node].last == child, nodes[child].kind == .element,
              nodes[child].tag == .a, hasAttribute(child, "href") else { return false }
        return Self.containsCJK(textContent(node))
    }

    /// `node.type === 'checkbox' && node.parentNode.nodeName === 'LI'`. The `type` property is the
    /// lowercased `type` attribute of an `input`, and the attribute itself on elements that reflect it.
    private func isTaskListCheckbox(_ node: Int) -> Bool {
        guard nodes[node].isHTML, let type = attribute(node, "type") else { return false }
        let parent = nodes[node].parent
        guard parent != -1, upperTag(parent) == .li else { return false }
        switch nodes[node].localName {
        case "input": return JSText.equalsIgnoringASCIICase(type, "checkbox")
        case "a", "link", "script", "style", "source", "embed", "object", "param", "ol", "ul", "li":
            return type == "checkbox"
        default: return false
        }
    }

    /// The `highlightedCodeBlock` filter of the GFM plugin.
    private func isHighlightedCodeBlock(_ node: Int) -> Bool {
        guard upperTag(node) == .div, nodes[node].first != -1, upperTag(nodes[node].first) == .pre else {
            return false
        }
        return Self.highlightLanguage(in: className(node)) != nil
    }

    /// The `code` rule applies to every `code` element that is not the only child of a `pre`.
    private func isCodeBlockCode(_ node: Int) -> Bool {
        let parent = nodes[node].parent
        let hasSiblings = nodes[node].prev != -1 || nodes[node].next != -1
        return parent != -1 && upperTag(parent) == .pre && !hasSiblings
    }

    /// `/[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]/u.test(text)`.
    /// A compiled `Regex` is immutable, so sharing it between threads is safe.
    private nonisolated(unsafe) static let cjkScripts: Regex<Substring>? = try? Regex(
        #"[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]"#
    ).matchingSemantics(.unicodeScalar)

    private static func containsCJK(_ text: String) -> Bool {
        guard let cjkScripts else { return false }
        return text.contains(cjkScripts)
    }
}
