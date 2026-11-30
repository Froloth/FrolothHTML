// This file is a Swift port of parts of Turndown 7.2.5 (https://github.com/mixmark-io/turndown), changed
// to work on the converter's working tree (`MarkdownTree`). The port covers `collapseWhitespace`, `remove`,
// `next`, and the node flags `isBlank` and `flankingWhitespace`.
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
//
// The `collapseWhitespace` function of Turndown is adapted from collapse-whitespace by Luc Thevenard.
// Turndown carries this notice for it:
//
//   The MIT License (MIT)
//
//   Copyright (c) 2014 Luc Thevenard <lucthevenard@gmail.com>
//
//   Permission is hereby granted, free of charge, to any person obtaining a copy
//   of this software and associated documentation files (the "Software"), to deal
//   in the Software without restriction, including without limitation the rights
//   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
//   copies of the Software, and to permit persons to whom the Software is
//   furnished to do so, subject to the following conditions:
//
//   The above copyright notice and this permission notice shall be included in
//   all copies or substantial portions of the Software.
//
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//   FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//   LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
//   OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
//   THE SOFTWARE.

import Foundation

extension MarkdownTree {
    // MARK: collapseWhitespace

    /// `collapseWhitespace` of Turndown: runs of ASCII whitespace become one space, spaces at the edges of
    /// blocks go away, and nodes that are neither text nor element are removed. `pre` is left as it is.
    mutating func collapseWhitespace(root: Int) {
        if nodes[root].first == -1 || upperTag(root) == .pre { return }
        var previousText = -1
        var keepLeadingWhitespace = false
        var previous = -1
        var node = nextNode(after: previous, current: root)
        while node != root {
            switch nodes[node].kind {
            case .text:
                if collapseText(node, previousText: previousText, keepLeadingWhitespace: keepLeadingWhitespace) {
                    node = removeNode(node)
                    continue
                }
                previousText = node
            case .element:
                collapseElement(node, previousText: &previousText, keepLeadingWhitespace: &keepLeadingWhitespace)
            case .comment:
                node = removeNode(node)
                continue
            }
            let following = nextNode(after: previous, current: node)
            previous = node
            node = following
        }
        if previousText != -1 {
            dropTrailingSpace(previousText)
            if nodes[previousText].data.isEmpty { _ = removeNode(previousText) }
        }
    }

    /// The effect of an element on the text that follows it: a block or `br` ends the text before it, and a void
    /// element protects the space after it.
    private mutating func collapseElement(_ node: Int, previousText: inout Int, keepLeadingWhitespace: inout Bool) {
        let tag = upperTag(node)
        if tag.isBlock || tag == .br {
            if previousText != -1 { dropTrailingSpace(previousText) }
            previousText = -1
            keepLeadingWhitespace = false
        } else if tag.isVoid {
            // Avoid trimming space around non-block, non-BR void elements.
            previousText = -1
            keepLeadingWhitespace = true
        } else if previousText != -1 {
            // Drop protection if set previously.
            keepLeadingWhitespace = false
        }
    }

    /// Collapses the spaces of a text node, and drops a leading space after a space or after a block.
    /// Returns true when nothing is left of the text and the node is to be removed.
    private mutating func collapseText(_ node: Int, previousText: Int, keepLeadingWhitespace: Bool) -> Bool {
        var text = Self.collapsedSpaces(nodes[node].data)
        let followsSpace = previousText == -1 || nodes[previousText].data.utf8.last == 0x20
        if followsSpace, !keepLeadingWhitespace, text.utf8.first == 0x20 {
            text = String(text.unicodeScalars.dropFirst())
        }
        // `text` might be empty at this point.
        if text.isEmpty { return true }
        nodes[node].data = text
        return false
    }

    /// `data.replace(/ $/, '')`.
    private mutating func dropTrailingSpace(_ node: Int) {
        if nodes[node].data.utf8.last == 0x20 { nodes[node].data.unicodeScalars.removeLast() }
    }

    /// `remove(node)` of Turndown: removes the node and returns the next node in the sequence.
    private mutating func removeNode(_ node: Int) -> Int {
        let following = nodes[node].next != -1 ? nodes[node].next : nodes[node].parent
        detach(node)
        return following
    }

    /// `next(prev, current, isPre)` of Turndown.
    private func nextNode(after previous: Int, current: Int) -> Int {
        if previous != -1 && nodes[previous].parent == current || upperTag(current) == .pre {
            return nodes[current].next != -1 ? nodes[current].next : nodes[current].parent
        }
        if nodes[current].first != -1 { return nodes[current].first }
        return nodes[current].next != -1 ? nodes[current].next : nodes[current].parent
    }

    /// `text.replace(/[ \r\n\t]+/g, ' ')`.
    static func collapsedSpaces(_ text: String) -> String {
        var needsChange = false
        var previousSpace = false
        for byte in text.utf8 {
            if byte == 0x0A || byte == 0x0D || byte == 0x09 || (byte == 0x20 && previousSpace) {
                needsChange = true
                break
            }
            previousSpace = byte == 0x20
        }
        guard needsChange else { return text }
        var output: [UInt8] = []
        output.reserveCapacity(text.utf8.count)
        var inRun = false
        for byte in text.utf8 {
            if byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 {
                if !inRun { output.append(0x20) }
                inRun = true
            } else {
                output.append(byte)
                inRun = false
            }
        }
        return String(utf8Bytes: output)
    }

    // MARK: Node flags

    /// Sets `isBlank` and the flags it needs for every node below `root`, from the leaves up.
    /// Turndown computes `isBlank` per node with `getElementsByTagName` scans; the tree stops changing
    /// after `collapseWhitespace`, so one pass gives the same values.
    mutating func annotateBlankness(root: Int) {
        for node in Array(descendants(of: root).reversed()) + [root] {
            if nodes[node].kind == .text {
                nodes[node].onlyWhitespace = JSText.isBlank(nodes[node].data)
                continue
            }
            if nodes[node].kind == .comment {
                nodes[node].onlyWhitespace = true
                continue
            }
            var onlyWhitespace = true
            var hasVoid = false
            var hasMeaningful = false
            var child = nodes[node].first
            while child != -1 {
                onlyWhitespace = onlyWhitespace && nodes[child].onlyWhitespace
                if nodes[child].kind == .element {
                    // `getElementsByTagName('IMG')` finds HTML elements by their lowercase name only.
                    let tag = upperTag(child)
                    hasVoid = hasVoid || tag.isVoid || nodes[child].hasVoidDescendant
                    hasMeaningful = hasMeaningful || tag.isMeaningfulWhenBlank || nodes[child].hasMeaningfulDescendant
                }
                child = nodes[child].next
            }
            nodes[node].onlyWhitespace = onlyWhitespace
            nodes[node].hasVoidDescendant = hasVoid
            nodes[node].hasMeaningfulDescendant = hasMeaningful
            let tag = upperTag(node)
            nodes[node].isBlank = !tag.isVoid && !tag.isMeaningfulWhenBlank && onlyWhitespace
                && !hasVoid && !hasMeaningful
        }
    }

    // MARK: Flanking whitespace

    /// The whitespace that Turndown moves out of an inline element: `node.flankingWhitespace`.
    mutating func flankingWhitespace(_ node: Int) -> (leading: String, trailing: String) {
        if upperTag(node).isBlock { return ("", "") }
        let edges = WhitespaceEdges(cachedTextContent(node))
        var leading = edges.leading
        var trailing = edges.trailing
        // Abandon leading ASCII whitespace if left-flanked by ASCII whitespace.
        if !edges.leadingASCII.isEmpty, isFlankedBySpace(left: true, node) { leading = edges.leadingNonASCII }
        // Abandon trailing ASCII whitespace if right-flanked by ASCII whitespace.
        if !edges.trailingASCII.isEmpty, isFlankedBySpace(left: false, node) { trailing = edges.trailingNonASCII }
        return (leading, trailing)
    }

    /// `isFlankedByWhitespace`: the sibling text ends (left) or starts (right) with a space.
    private mutating func isFlankedBySpace(left: Bool, _ node: Int) -> Bool {
        let sibling = left ? nodes[node].prev : nodes[node].next
        guard sibling != -1 else { return false }
        let text: String
        switch nodes[sibling].kind {
        case .text: text = nodes[sibling].data
        case .element:
            if upperTag(sibling).isBlock { return false }
            text = cachedTextContent(sibling)
        case .comment: return false
        }
        return (left ? text.utf8.last : text.utf8.first) == 0x20
    }
}

/// The result of `edgeWhitespace` of Turndown for one string.
struct WhitespaceEdges {
    var leading = ""
    var leadingASCII = ""
    var leadingNonASCII = ""
    var trailing = ""
    var trailingASCII = ""
    var trailingNonASCII = ""

    /// Splits the leading and the trailing whitespace of `text`. Whitespace is `\s` of ECMAScript.
    /// The ASCII part of the leading run is its prefix of `[ \t\r\n]`. The ASCII part of the trailing run is its
    /// suffix of `[ \t\r\n]`. A string of whitespace only is all leading.
    init(_ text: String) {
        let scalars = text.unicodeScalars
        var start = scalars.startIndex
        while start < scalars.endIndex, JSText.isSpace(scalars[start].value) { start = scalars.index(after: start) }
        var asciiEnd = scalars.startIndex
        while asciiEnd < start, JSText.isASCIISpace(scalars[asciiEnd].value) {
            asciiEnd = scalars.index(after: asciiEnd)
        }
        leading = String(scalars[scalars.startIndex..<start])
        leadingASCII = String(scalars[scalars.startIndex..<asciiEnd])
        leadingNonASCII = String(scalars[asciiEnd..<start])
        guard start < scalars.endIndex else { return }
        var end = scalars.endIndex
        while end > start {
            let before = scalars.index(before: end)
            guard JSText.isSpace(scalars[before].value) else { break }
            end = before
        }
        var asciiStart = scalars.endIndex
        while asciiStart > end {
            let before = scalars.index(before: asciiStart)
            guard JSText.isASCIISpace(scalars[before].value) else { break }
            asciiStart = before
        }
        trailing = String(scalars[end..<scalars.endIndex])
        trailingASCII = String(scalars[asciiStart..<scalars.endIndex])
        trailingNonASCII = String(scalars[end..<asciiStart])
    }
}
