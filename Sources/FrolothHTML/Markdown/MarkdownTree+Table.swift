// This file is a Swift port of the table rules of turndown-plugin-gfm 1.0.2
// (https://github.com/mixmark-io/turndown-plugin-gfm) and of the table rules and the table sanitizer of
// `Tools/ribbonpage-bundle/entry.cjs`. It is changed to work on the converter's working tree (`MarkdownTree`).
//
// turndown-plugin-gfm is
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
    // MARK: Pipe tables

    /// The `tableCell` rule of `entry.cjs`: a pipe cell without the line breaks around its content.
    func tableCellReplacement(_ content: String, _ node: Int) -> String {
        let parent = nodes[node].parent
        let prefix = parent != -1 && nodes[parent].first == node ? "| " : " "
        // `content.replace(/^\n+|\n+$/g, '')`.
        return prefix + JSText.trimNewlines(content) + " |"
    }

    /// The `tableRow` rule of the GFM plugin: the row, and the delimiter row after a heading row.
    func tableRowReplacement(_ content: String, _ node: Int) -> String {
        var borderCells = ""
        if isHeadingRow(node) {
            let alignments = ["left": ":--", "right": "--:", "center": ":-:"]
            for child in children(of: node) {
                var border = "---"
                let align = (attribute(child, "align") ?? "").lowercased()
                if !align.isEmpty {
                    if let known = alignments[align] {
                        border = known
                    } else if align == "constructor" || align == "__proto__" {
                        // `alignMap[align]` finds a property of Object.prototype in JavaScript. The text of that
                        // property is not a delimiter, so the table cannot be a pipe table.
                        border = "function Object() { [native code] }"
                    }
                }
                borderCells += cell(border, child)
            }
        }
        return "\n" + content + (borderCells.isEmpty ? "" : "\n" + borderCells)
    }

    private func cell(_ content: String, _ node: Int) -> String {
        let parent = nodes[node].parent
        return (parent != -1 && nodes[parent].first == node ? "| " : " ") + content + " |"
    }

    /// `isHeadingRow`: the row is in a `thead`, or it is the first row of the table or of its first `tbody`
    /// and has `th` cells only.
    private func isHeadingRow(_ row: Int) -> Bool {
        let parent = nodes[row].parent
        guard parent != -1 else { return false }
        if upperTag(parent) == .thead { return true }
        guard nodes[parent].first == row, upperTag(parent) == .table || isFirstTableBody(parent) else { return false }
        return children(of: row).allSatisfy { upperTag($0) == .th }
    }

    private func isFirstTableBody(_ element: Int) -> Bool {
        guard upperTag(element) == .tbody else { return false }
        let previous = nodes[element].prev
        return previous == -1 || (upperTag(previous) == .thead && JSText.isBlank(textContent(previous)))
    }

    // MARK: Table rule

    /// `preserveTable`: a pipe table when the table is simple, else the sanitized HTML of the table.
    mutating func tableReplacement(_ content: String, _ node: Int) -> String {
        let markdown = JSText.trim(content)
        // A pipe table needs one physical line per row, plus the header delimiter.
        let lines = JSText.splitLines(markdown)
        let rows = tableRows(node)
        var canUsePipes = !tableRequiresHTML(node, rows: rows) && tableCaption(node) == nil
            && lines.count == rows.count + 1 && Self.isDelimiterRow(lines[1], allowsCenter: centersTableColumns)
        if canUsePipes {
            canUsePipes = !descendantElements(of: node).contains {
                (nodes[$0].tag == .th || nodes[$0].tag == .td) && JSText.contains(textContent($0), "|")
            }
        }
        return "\n\n" + (canUsePipes ? markdown : cleanTable(node)) + "\n\n"
    }

    /// `table.rows`: the rows of `thead` children, then the rows of the table and of `tbody` children,
    /// then the rows of `tfoot` children.
    private func tableRows(_ table: Int) -> [Int] {
        var head: [Int] = []
        var body: [Int] = []
        var foot: [Int] = []
        for child in elementChildren(table) {
            switch upperTag(child) {
            case .thead: head += rowChildren(child)
            case .tbody: body += rowChildren(child)
            case .tfoot: foot += rowChildren(child)
            case .tr: body.append(child)
            default: break
            }
        }
        return head + body + foot
    }

    private func rowChildren(_ section: Int) -> [Int] {
        elementChildren(section).filter { upperTag($0) == .tr }
    }

    /// `table.caption`: the first `caption` child.
    private func tableCaption(_ table: Int) -> Int? {
        elementChildren(table).first { upperTag($0) == .caption }
    }

    /// `tableRequiresHTML`: no header row, a header cell that is not `th`, a merged cell,
    /// or a list in a cell.
    private func tableRequiresHTML(_ table: Int, rows: [Int]) -> Bool {
        guard let header = rows.first else { return true }
        if elementChildren(header).contains(where: { upperTag($0) == .td }) { return true }
        return descendantElements(of: table).contains { element in
            let tag = nodes[element].tag
            if tag == .td || tag == .th {
                return hasAttribute(element, "colspan") || hasAttribute(element, "rowspan")
            }
            if tag == .ul || tag == .ol {
                return ancestor(of: element, where: { nodes[$0].tag == .td || nodes[$0].tag == .th }) != nil
            }
            return false
        }
    }

    /// `/^\|(?: :?-{2,}:? \|)+$/.test(line)`.
    /// The regular expression leaves out the delimiter `:-:` that the row rule writes for a centered column,
    /// so a table with a centered column is always HTML. `allowsCenter` accepts that delimiter.
    private static func isDelimiterRow(_ line: String, allowsCenter: Bool) -> Bool {
        let bytes = Array(line.utf8)
        guard bytes.first == UInt8(ascii: "|") else { return false }
        var index = 1
        var groups = 0
        while index < bytes.count {
            guard bytes[index] == UInt8(ascii: " ") else { return false }
            index += 1
            var isCentered = false
            if index < bytes.count, bytes[index] == UInt8(ascii: ":") {
                index += 1
                isCentered = true
            }
            var dashes = 0
            while index < bytes.count, bytes[index] == UInt8(ascii: "-") {
                dashes += 1
                index += 1
            }
            var closesCentered = false
            if index < bytes.count, bytes[index] == UInt8(ascii: ":") {
                index += 1
                closesCentered = true
            }
            guard dashes >= 2 || (allowsCenter && dashes == 1 && isCentered && closesCentered) else { return false }
            guard index + 1 < bytes.count, bytes[index] == UInt8(ascii: " "), bytes[index + 1] == UInt8(ascii: "|")
            else { return false }
            index += 2
            groups += 1
        }
        return groups >= 1
    }

    // MARK: HTML tables

    private func isTrustedTableElement(_ node: Int) -> Bool {
        switch upperTag(node) {
        case .table, .caption, .thead, .tbody, .tfoot, .tr, .th, .td, .colgroup, .col, .br, .code, .pre, .em,
             .strong, .sup, .sub:
            true
        default: false
        }
    }

    /// `cleanTable`: the HTML of a copy of the table, in which only trusted elements stay. Paragraphs and list
    /// items become lines separated by `br`, other elements give way to their content or their text, and
    /// only `rowspan` and `colspan` of a cell stay, if they are numbers.
    mutating func cleanTable(_ table: Int) -> String {
        let clone = cloneSubtree(table)
        var cellBreaks: [Int] = []
        for node in [clone] + descendantElements(of: clone) {
            guard isTrustedTableElement(node) else {
                let tag = nodes[node].tag
                if tag == .p || tag == .li {
                    let before = makeElement("br")
                    let after = makeElement("br")
                    replace(node, with: [before] + children(of: node) + [after])
                    cellBreaks += [before, after]
                } else if firstDescendant(of: node, where: { nodes[$0].tag == .p || nodes[$0].tag == .li }) != nil {
                    replace(node, with: children(of: node))
                } else {
                    replace(node, with: [makeText(textContent(node))])
                }
                continue
            }
            let isCell = nodes[node].tag == .td || nodes[node].tag == .th
            nodes[node].attributes.removeAll { attribute in
                !(isCell && attribute.namespace == nil && (attribute.name == "rowspan" || attribute.name == "colspan")
                    && !attribute.value.isEmpty && attribute.value.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 })
            }
        }
        for lineBreak in cellBreaks {
            let previous = adjacentTableContent(lineBreak, previous: true)
            let next = adjacentTableContent(lineBreak, previous: false)
            if previous == -1 || next == -1 || upperTag(previous) == .br || upperTag(next) == .br {
                detach(lineBreak)
            }
        }
        return outerHTML(clone)
    }

    /// `adjacentTableContent`: the sibling, without the text nodes that are only whitespace.
    private func adjacentTableContent(_ node: Int, previous: Bool) -> Int {
        var sibling = previous ? nodes[node].prev : nodes[node].next
        while sibling != -1, nodes[sibling].kind == .text, JSText.isBlank(nodes[sibling].data) {
            sibling = previous ? nodes[sibling].prev : nodes[sibling].next
        }
        return sibling
    }
}
