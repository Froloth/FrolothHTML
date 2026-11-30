// Part of the Swift port of Mozilla Readability 0.6.0 (https://github.com/mozilla/readability,
// tag 0.6.0, commit 04fd32f72b448c12b02ba6c40928b67e510bac49), plan N5 and ADR-0004.
// Changes: `_isProbablyVisible` and `isNodeVisible` read `node.style.display` and `node.style.visibility`
// from a DOM that has a CSS object model. This file reads the `style` attribute directly: it splits the
// declarations as the CSS syntax does, keeps the winning declaration of `display` and `visibility`, and
// drops a value that is not valid for the property, as the CSS object model does.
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

/// The values of `display` and `visibility` of an inline style.
struct ReadabilityInlineStyle {
    /// The lowercase value of the winning `display` declaration, or nil.
    private(set) var display: String?
    /// The lowercase value of the winning `visibility` declaration, or nil.
    private(set) var visibility: String?
    private var displayImportant = false
    private var visibilityImportant = false

    private static let globalKeywords: Set<String> = ["inherit", "initial", "unset", "revert", "revert-layer"]
    private static let displayKeywords: Set<String> = [
        "none", "contents", "block", "flow", "flow-root", "inline", "inline-block", "inline-flex", "inline-grid",
        "inline-table", "flex", "grid", "table", "table-row-group", "table-header-group", "table-footer-group",
        "table-row", "table-cell", "table-column-group", "table-column", "table-caption", "list-item", "run-in",
        "ruby", "ruby-base", "ruby-text", "ruby-base-container", "ruby-text-container", "math", "-webkit-box",
        "-webkit-inline-box", "-webkit-flex", "-webkit-inline-flex", "-moz-box", "-moz-inline-box", "masonry"
    ]
    private static let visibilityKeywords: Set<String> = ["visible", "hidden", "collapse"]

    /// Reads the declarations of a `style` attribute. A declaration of another property is skipped.
    init(_ source: String) {
        let lowered = source.lowercased()
        guard lowered.contains("display") || lowered.contains("visibility") else { return }
        for declaration in Self.declarations(source) {
            guard let colon = declaration.firstIndex(of: ":") else { continue }
            let name = String(declaration[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard name == "display" || name == "visibility" else { continue }
            var value = String(declaration[declaration.index(after: colon)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var important = false
            if let bang = value.lastIndex(of: "!") {
                let tail = value[value.index(after: bang)...].trimmingCharacters(in: .whitespacesAndNewlines)
                if tail.lowercased() == "important" {
                    important = true
                    value = String(value[..<bang]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            let keyword = value.lowercased()
            if name == "display" {
                guard Self.isValidDisplay(keyword), important || !displayImportant else { continue }
                display = keyword
                displayImportant = important
            } else {
                guard Self.isValidVisibility(keyword), important || !visibilityImportant else { continue }
                visibility = keyword
                visibilityImportant = important
            }
        }
    }

    private static func isValidDisplay(_ keyword: String) -> Bool {
        guard !keyword.isEmpty else { return false }
        if globalKeywords.contains(keyword) { return true }
        return keyword.split(separator: " ").allSatisfy { displayKeywords.contains(String($0)) }
    }

    private static func isValidVisibility(_ keyword: String) -> Bool {
        visibilityKeywords.contains(keyword) || globalKeywords.contains(keyword)
    }

    /// The declarations of a declaration list: the text between semicolons that are outside comments, strings,
    /// and brackets.
    private static func declarations(_ source: String) -> [String] {
        var result: [String] = []
        var current = String.UnicodeScalarView()
        var depth = 0
        let scalars = Array(source.unicodeScalars)
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "/", index + 1 < scalars.count, scalars[index + 1] == "*" {
                index = commentEnd(scalars, from: index + 2)
            } else if scalar == "\"" || scalar == "'" {
                let end = stringEnd(scalars, from: index)
                current.append(contentsOf: scalars[index..<end])
                index = end
            } else if scalar == ";", depth == 0 {
                result.append(String(current))
                current = String.UnicodeScalarView()
                index += 1
            } else {
                if "([{".unicodeScalars.contains(scalar) { depth += 1 }
                if ")]}".unicodeScalars.contains(scalar) { depth = max(0, depth - 1) }
                current.append(scalar)
                index += 1
            }
        }
        result.append(String(current))
        return result
    }

    /// The index after the `*/` that closes a comment whose text starts at `from`, or the end.
    private static func commentEnd(_ scalars: [Unicode.Scalar], from: Int) -> Int {
        var index = from
        while index + 1 < scalars.count, !(scalars[index] == "*" && scalars[index + 1] == "/") { index += 1 }
        return min(index + 2, scalars.count)
    }

    /// The index after the closing quote of the string that starts at `from`, or the end.
    private static func stringEnd(_ scalars: [Unicode.Scalar], from: Int) -> Int {
        let quote = scalars[from]
        var index = from + 1
        while index < scalars.count {
            if scalars[index] == "\\" { index += 1 } else if scalars[index] == quote { return index + 1 }
            index += 1
        }
        return scalars.count
    }
}
