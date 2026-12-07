// This file is part of the Swift port of Mozilla Readability 0.6.0 (https://github.com/mozilla/readability,
// tag 0.6.0, commit 04fd32f72b448c12b02ba6c40928b67e510bac49), plan N5 and ADR-0004.
// Changes: `_getArticleTitle`, `_textSimilarity`, and `document.title` of `Readability.js` use hand-written
// matchers instead of regular expressions. Indexes count Unicode scalars, which cut the string at the same
// places as the UTF-16 indexes of JavaScript, because every separator is a single code unit.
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
    /// `[\|\-\\\/>»]`.
    private static let separators: Set<Unicode.Scalar> = ["|", "-", "\\", "/", ">", "»"]
    /// `[\\\/>»]`.
    private static let hierarchicalSeparators: Set<Unicode.Scalar> = ["\\", "/", ">", "»"]

    /// `document.title`; see `HTMLNode.documentTitle`.
    func documentTitle() -> String {
        document.documentTitle
    }

    /// `/ [<set>] /` found at the index.
    private func isSpacedSeparator(_ scalars: [Unicode.Scalar], at index: Int, in set: Set<Unicode.Scalar>) -> Bool {
        index + 2 < scalars.count && scalars[index] == " " && set.contains(scalars[index + 1])
            && scalars[index + 2] == " "
    }

    /// `_getArticleTitle()`.
    func getArticleTitle() -> String {
        let origTitle = JSText.trim(documentTitle())
        var curTitle = origTitle
        let original = Array(origTitle.unicodeScalars)
        var hadHierarchicalSeparators = false

        if original.indices.contains(where: { isSpacedSeparator(original, at: $0, in: Self.separators) }) {
            hadHierarchicalSeparators = original.indices.contains {
                isSpacedSeparator(original, at: $0, in: Self.hierarchicalSeparators)
            }
            var last = 0
            var index = 0
            while index < original.count {
                if isSpacedSeparator(original, at: index, in: Self.separators) {
                    last = index
                    index += 3
                } else {
                    index += 1
                }
            }
            curTitle = String(String.UnicodeScalarView(original[0..<last]))
            if ReadabilityPatterns.wordCount(curTitle) < 3 {
                if let first = original.firstIndex(where: { Self.separators.contains($0) }) {
                    curTitle = String(String.UnicodeScalarView(original[(first + 1)...]))
                }
            }
        } else if curTitle.contains(": ") {
            curTitle = titleAroundColon(curTitle, original: origTitle)
        } else if curTitle.utf16.count > 150 || curTitle.utf16.count < 15 {
            let headings = descendants(of: document, named: "h1")
            if headings.count == 1 { curTitle = ReadabilityText.innerText(headings[0]) }
        }

        curTitle = ReadabilityPatterns.collapseSpaces(JSText.trim(curTitle))
        let count = ReadabilityPatterns.wordCount(curTitle)
        if count <= 4 {
            let withoutSeparators = String(String.UnicodeScalarView(original.filter { !Self.separators.contains($0) }))
            if !hadHierarchicalSeparators || count != ReadabilityPatterns.wordCount(withoutSeparators) - 1 {
                curTitle = origTitle
            }
        }
        return curTitle
    }

    /// The branch of `_getArticleTitle` for a title with `": "` and no separator.
    private func titleAroundColon(_ title: String, original: String) -> String {
        let trimmed = JSText.trim(title)
        let headings = descendants(of: document, named: ["h1", "h2"])
        if headings.contains(where: { JSText.trim(ReadabilityText.textContent($0)) == trimmed }) { return title }
        let scalars = Array(original.unicodeScalars)
        guard let last = scalars.lastIndex(of: ":"), let first = scalars.firstIndex(of: ":") else { return title }
        var result = String(String.UnicodeScalarView(scalars[(last + 1)...]))
        if ReadabilityPatterns.wordCount(result) < 3 {
            result = String(String.UnicodeScalarView(scalars[(first + 1)...]))
        } else if ReadabilityPatterns.wordCount(String(String.UnicodeScalarView(scalars[0..<first]))) > 5 {
            result = original
        }
        return result
    }

    /// `_textSimilarity(textA, textB)`: 1 for the same words, 0 for no word in common.
    func textSimilarity(_ textA: String, _ textB: String) -> Double {
        let tokensA = Self.tokens(textA)
        let tokensB = Self.tokens(textB)
        if tokensA.isEmpty || tokensB.isEmpty { return 0 }
        let known = Set(tokensA)
        let unique = tokensB.filter { !known.contains($0) }
        let uniqueLength = unique.reduce(0) { $0 + $1.count } + max(unique.count - 1, 0)
        let totalLength = tokensB.reduce(0) { $0 + $1.count } + tokensB.count - 1
        return 1 - Double(uniqueLength) / Double(totalLength)
    }

    /// `text.toLowerCase().split(/\W+/).filter(Boolean)`. A token holds ASCII word characters only, so its
    /// scalar count is its length.
    private static func tokens(_ text: String) -> [[Unicode.Scalar]] {
        var result: [[Unicode.Scalar]] = []
        var current: [Unicode.Scalar] = []
        for scalar in text.lowercased().unicodeScalars {
            let value = scalar.value
            if (value >= 0x61 && value <= 0x7A) || (value >= 0x30 && value <= 0x39) || value == 0x5F {
                current.append(scalar)
            } else if !current.isEmpty {
                result.append(current)
                current = []
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}
