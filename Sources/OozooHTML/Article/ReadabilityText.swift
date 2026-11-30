// Part of the Swift port of Mozilla Readability 0.6.0 (https://github.com/mozilla/readability,
// tag 0.6.0, commit 04fd32f72b448c12b02ba6c40928b67e510bac49), plan N5 and ADR-0004.
// Changes: `textContent`, `_getInnerText`, and the length checks of `Readability.js` work on a tree of Swift
// strings. The walks use an explicit stack, and the lengths are counted in UTF-16 code units without building
// the normalized string, because Readability calls them for nested elements many times.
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

/// Text of a subtree, as the DOM `textContent` and `_getInnerText` give it.
enum ReadabilityText {
    /// Calls `body` with the data of each text node under `root` in tree order, or with the data of `root`
    /// itself when it is a text node. The walk stops when `body` returns false. It does not enter templates.
    static func forEachText(_ root: HTMLNode, _ body: (String) -> Bool) {
        if root.kind == .text {
            _ = body(root.data)
            return
        }
        // The nodes stay alive through the tree that `root` holds, so the walk does not count references.
        var stack: [(children: [HTMLNode], next: Int)] = [(root.children, 0)]
        while let top = stack.last {
            if top.next >= top.children.count {
                stack.removeLast()
                continue
            }
            stack[stack.count - 1].next = top.next + 1
            let unretained = Unmanaged.passUnretained(top.children[top.next])
            let keepGoing = unretained._withUnsafeGuaranteedRef { child -> Bool in
                if child.kind == .text { return body(child.data) }
                if !child.children.isEmpty { stack.append((child.children, 0)) }
                return true
            }
            if !keepGoing { return }
        }
    }

    /// `node.textContent`.
    static func textContent(_ node: HTMLNode) -> String {
        switch node.kind {
        case .text, .comment: return node.data
        case .documentType: return ""
        default: break
        }
        var result = ""
        forEachText(node) { result += $0; return true }
        return result
    }

    /// `node.textContent.length`: UTF-16 code units, without trimming.
    static func rawLength(_ node: HTMLNode) -> Int {
        var count = 0
        forEachText(node) { count += $0.utf16.count; return true }
        return count
    }

    /// Whether `node.textContent.trim()` is empty.
    static func isBlank(_ node: HTMLNode) -> Bool {
        var blank = true
        forEachText(node) { text in
            blank = text.unicodeScalars.allSatisfy { JSText.isSpace($0.value) }
            return blank
        }
        return blank
    }

    /// The text of `_getInnerText(node, normalizeSpaces)`: trimmed, and with each run of white space
    /// of two or more characters replaced by one space when `normalize` is true.
    static func innerText(_ node: HTMLNode, normalize: Bool = true) -> String {
        let trimmed = JSText.trim(textContent(node))
        return normalize ? ReadabilityPatterns.collapseSpaces(trimmed) : trimmed
    }

    /// `_getInnerText(node, normalize).length`, without building the string.
    static func innerTextLength(_ node: HTMLNode, normalize: Bool = true) -> Int {
        var counter = LengthCounter(collapse: normalize)
        forEachText(node) { counter.add($0); return true }
        return counter.units
    }

    /// Counts the UTF-16 length of the trimmed text. A run of white space between two other characters
    /// counts as one unit when `collapse` is true, because Readability replaces a run of two or more with one
    /// space. All white space characters of JavaScript are in the Basic Multilingual Plane.
    struct LengthCounter {
        let collapse: Bool
        private(set) var units = 0
        private var pending = 0
        private var started = false

        init(collapse: Bool) { self.collapse = collapse }

        mutating func add(_ text: String) {
            text.utf8.withContiguousStorageIfAvailable { buffer in
                var index = 0
                while index < buffer.count {
                    let byte = buffer[index]
                    if byte < 0x80 {
                        scalar(UInt32(byte))
                        index += 1
                    } else if byte < 0xE0, index + 1 < buffer.count {
                        scalar(UInt32(byte & 0x1F) << 6 | UInt32(buffer[index + 1] & 0x3F))
                        index += 2
                    } else if byte < 0xF0, index + 2 < buffer.count {
                        scalar(UInt32(byte & 0x0F) << 12 | UInt32(buffer[index + 1] & 0x3F) << 6
                            | UInt32(buffer[index + 2] & 0x3F))
                        index += 3
                    } else if index + 3 < buffer.count {
                        scalar(UInt32(byte & 0x07) << 18 | UInt32(buffer[index + 1] & 0x3F) << 12
                            | UInt32(buffer[index + 2] & 0x3F) << 6 | UInt32(buffer[index + 3] & 0x3F))
                        index += 4
                    } else {
                        index += 1
                    }
                }
            } ?? text.unicodeScalars.forEach { scalar($0.value) }
        }

        private mutating func scalar(_ value: UInt32) {
            if JSText.isSpace(value) {
                if started { pending += 1 }
                return
            }
            if pending > 0 {
                units += collapse ? 1 : pending
                pending = 0
            }
            started = true
            units += value > 0xFFFF ? 2 : 1
        }
    }
}
