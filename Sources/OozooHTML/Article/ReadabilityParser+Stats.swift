// This file is part of the Swift port of Mozilla Readability 0.6.0 (https://github.com/mozilla/readability,
// tag 0.6.0, commit 04fd32f72b448c12b02ba6c40928b67e510bac49), plan N5 and ADR-0004.
// Changes: `_getInnerText(e).length`, `_getLinkDensity`, `_getTextDensity`, `_getCharCount`, and the
// `getElementsByTagName(...).length` counts of `_cleanConditionally` in `Readability.js` walk the subtree of
// every candidate again. This file computes them once per node, bottom-up, from the results of the children,
// and drops the results of the ancestors of a node that the parser changes. Every value is an integer sum,
// or a combination that is exact for the text lengths, so the values equal what the walks give.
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

/// The length of `_getInnerText(node)` for a text, kept in a form that two texts can be joined without
/// reading them again.
struct TextSummary {
    /// The text has a character that is not white space.
    var hasContent = false
    /// The UTF-16 length of the text after trim and after each run of white space became one space.
    var core = 0
    /// The text starts with white space.
    var leading = false
    /// The text ends with white space.
    var trailing = false

    /// The text is empty.
    var isEmpty: Bool { !hasContent && !leading }

    /// The summary of one string.
    init(_ text: String) {
        var counter = ReadabilityText.LengthCounter(collapse: true)
        counter.add(text)
        hasContent = counter.units > 0
        core = counter.units
        var first: UInt32?
        var last: UInt32 = 0
        for scalar in text.unicodeScalars {
            if first == nil { first = scalar.value }
            last = scalar.value
        }
        leading = first.map { JSText.isSpace($0) } ?? false
        trailing = first != nil && JSText.isSpace(last)
    }

    init() {}

    /// The summary of this text followed by the other.
    func joined(with next: TextSummary) -> TextSummary {
        if isEmpty { return next }
        if next.isEmpty { return self }
        var result = TextSummary()
        switch (hasContent, next.hasContent) {
        case (false, false):
            result.leading = true
            result.trailing = true
        case (false, true):
            result = next
            result.leading = true
        case (true, false):
            result = self
            result.trailing = true
        case (true, true):
            result.hasContent = true
            result.core = core + next.core + (trailing || next.leading ? 1 : 0)
            result.leading = leading
            result.trailing = next.trailing
        }
        return result
    }
}

/// The values that `_cleanConditionally` and the density functions read from the subtree of a node. Counts
/// and sums are about the descendants of the node, not the node itself; `text` is about the node.
struct SubtreeStats {
    var text = TextSummary()
    /// The ASCII commas of the text.
    var commas = 0
    /// The commas of the text in any script: `commas` of `Readability.js`.
    var commaLikes = 0
    /// The sum of the normalized text lengths of the descendant `a` elements without a `#` link.
    var linkLength = 0
    /// The number of descendant `a` elements with a `#` link.
    var hashLinks = 0
    var paragraphs = 0
    var images = 0
    var listItems = 0
    var inputs = 0
    var embeds = 0
    /// Whether an embed has an attribute with an allowed video host.
    var hasAllowedVideo = false
    var dataTables = 0
    /// The sum of the normalized text lengths of the descendant `h1` to `h6`.
    var headingLength = 0
    /// The sum for `span`, `li`, `td`, and the elements of `DIV_TO_P_ELEMS`.
    var textishLength = 0
    /// The sum for `ul` and `ol`.
    var listLength = 0
}

/// The values of a subtree, with the node that they belong to.
struct CachedStats {
    let node: HTMLNode
    let stats: SubtreeStats
}

extension ReadabilityParser {
    /// The values for the subtree of the node. A missing value is computed with the values of the children.
    /// The nodes stay alive through the tree that `root` holds, so the walk does not count references.
    func stats(of root: HTMLNode) -> SubtreeStats {
        let rootKey = ObjectIdentifier(root)
        if let cached = statsCache[rootKey] { return cached.stats }
        struct Frame {
            let node: Unmanaged<HTMLNode>
            let key: ObjectIdentifier
            let children: [HTMLNode]
            var next = 0
            var stats = SubtreeStats()
        }
        var stack = [Frame(node: .passUnretained(root), key: rootKey, children: root.children)]
        while let top = stack.last {
            if top.next < top.children.count {
                stack[stack.count - 1].next = top.next + 1
                let unretained = Unmanaged.passUnretained(top.children[top.next])
                unretained._withUnsafeGuaranteedRef { child in
                    if child.kind == .text {
                        stack[stack.count - 1].stats.addText(child.data)
                    } else if child.isElement {
                        let key = ObjectIdentifier(child)
                        if let cached = statsCache[key] {
                            addChild(child, cached.stats, to: &stack[stack.count - 1].stats)
                        } else {
                            stack.append(Frame(node: unretained, key: key, children: child.children))
                        }
                    }
                }
                continue
            }
            top.node._withUnsafeGuaranteedRef { statsCache[top.key] = CachedStats(node: $0, stats: top.stats) }
            stack.removeLast()
            guard !stack.isEmpty else { return top.stats }
            top.node._withUnsafeGuaranteedRef { addChild($0, top.stats, to: &stack[stack.count - 1].stats) }
        }
        return SubtreeStats()
    }

    /// Adds a child element, with its own values and the values of its subtree, to the values of the parent.
    private func addChild(_ child: HTMLNode, _ childStats: SubtreeStats, to parent: inout SubtreeStats) {
        parent.text = parent.text.joined(with: childStats.text)
        parent.commas += childStats.commas
        parent.commaLikes += childStats.commaLikes
        parent.linkLength += childStats.linkLength
        parent.hashLinks += childStats.hashLinks
        parent.paragraphs += childStats.paragraphs
        parent.images += childStats.images
        parent.listItems += childStats.listItems
        parent.inputs += childStats.inputs
        parent.embeds += childStats.embeds
        parent.hasAllowedVideo = parent.hasAllowedVideo || childStats.hasAllowedVideo
        parent.dataTables += childStats.dataTables
        parent.headingLength += childStats.headingLength
        parent.textishLength += childStats.textishLength
        parent.listLength += childStats.listLength
        addElement(child, length: childStats.text.core, to: &parent)
    }

    /// Adds what the child element itself contributes: a link, a counted element, or a text length.
    private func addElement(_ child: HTMLNode, length: Int, to parent: inout SubtreeStats) {
        switch child.tag {
        case .a:
            if child.attribute("href").map({ ReadabilityPatterns.isHashURL($0) }) == true {
                parent.hashLinks += 1
            } else {
                parent.linkLength += length
            }
        case .p: parent.paragraphs += 1
        case .img: parent.images += 1
        case .li: parent.listItems += 1
        case .input: parent.inputs += 1
        case .object, .embed, .iframe: addEmbed(child, to: &parent)
        case .table: if isDataTable(child) { parent.dataTables += 1 }
        default: break
        }
        addLength(child, length: length, to: &parent)
    }

    private func addEmbed(_ embed: HTMLNode, to parent: inout SubtreeStats) {
        parent.embeds += 1
        if embed.attributes.contains(where: { ReadabilityPatterns.isAllowedVideo($0.value) }) {
            parent.hasAllowedVideo = true
        }
    }

    /// Adds the text length of the child to the sums of the tags that `_getTextDensity` and the list check use.
    private func addLength(_ child: HTMLNode, length: Int, to parent: inout SubtreeStats) {
        switch child.tag {
        case .h1, .h2, .h3, .h4, .h5, .h6: parent.headingLength += length
        case .ul, .ol: parent.listLength += length
        default: break
        }
        guard child.namespace == .html else { return }
        switch child.tag {
        case .span, .li, .td, .blockquote, .dl, .div, .img, .ol, .p, .pre, .table, .ul:
            parent.textishLength += length
        default: break
        }
    }

    /// Drops the values of the node and of every ancestor that has them. A node that has a value has all its
    /// descendants with values, so the walk can stop at the first ancestor without one.
    func invalidateStats(from node: HTMLNode?) {
        guard !statsCache.isEmpty else { return }
        var current = node
        while let element = current, statsCache.removeValue(forKey: ObjectIdentifier(element)) != nil {
            current = element.parent
        }
    }
}

extension SubtreeStats {
    mutating func addText(_ data: String) {
        text = text.joined(with: TextSummary(data))
        let ascii = data.utf8.reduce(0) { $0 + ($1 == 0x2C ? 1 : 0) }
        commas += ascii
        commaLikes += data.utf8.contains { $0 >= 0x80 } ? ReadabilityPatterns.commaCount(data) : ascii
    }
}
