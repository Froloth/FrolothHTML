// This file is part of the Swift port of Mozilla Readability 0.6.0 (https://github.com/mozilla/readability,
// tag 0.6.0, commit 04fd32f72b448c12b02ba6c40928b67e510bac49), plan N5 and ADR-0004.
// Changes: the node tests of `Readability.js` (`_isProbablyVisible`, `_isPhrasingContent`, `_isWhitespace`,
// `_hasSingleTagInsideElement`, `_isElementWithoutContent`, `_hasChildBlockElement`, `_getLinkDensity`,
// `_getClassWeight`, `_initializeNode`, `_isValidByline`, `_headerDuplicatesTitle`) work on `HTMLNode`
// and walk subtrees with an explicit stack.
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
    static let divToPElements = TagMatcher(["blockquote", "dl", "div", "img", "ol", "p", "pre", "table", "ul"])
    private static let headings12 = TagMatcher(["h1", "h2"])
    private static let linkLike = TagMatcher(["a", "del", "ins"])

    /// `PHRASING_ELEMS` without `MATH`: a `math` element is in the MathML namespace, so its `tagName` is
    /// lowercase and never equals `MATH`.
    private static let phrasingElements = TagMatcher([
        "abbr", "audio", "b", "bdo", "br", "button", "cite", "code", "data", "datalist", "dfn", "em", "embed", "i",
        "img", "input", "kbd", "label", "mark", "meter", "noscript", "object", "output", "progress", "q", "ruby",
        "samp", "script", "select", "small", "span", "strong", "sub", "sup", "textarea", "time", "var", "wbr"
    ])

    // MARK: Visibility

    /// `_isProbablyVisible(node)`.
    func isProbablyVisible(_ node: HTMLNode) -> Bool {
        guard !node.attributes.isEmpty else { return true }
        if node.namespace != .mathML, let source = node.attribute("style") {
            let style = ReadabilityInlineStyle(source)
            if style.display == "none" || style.visibility == "hidden" { return false }
        }
        if hasAttribute(node, "hidden") { return false }
        guard let ariaHidden = node.attribute("aria-hidden"), ariaHidden == "true" else { return true }
        return classNameString(node).map { JSText.contains($0, "fallback-image") } ?? false
    }

    // MARK: Phrasing content

    /// `_isPhrasingContent(node)`.
    func isPhrasingContent(_ node: HTMLNode) -> Bool {
        var stack = [node]
        while let current = stack.popLast() {
            if current.kind == .text { continue }
            guard current.isElement, current.namespace == .html else { return false }
            if Self.phrasingElements.matches(current) { continue }
            guard Self.linkLike.matches(current) else { return false }
            stack.append(contentsOf: current.children)
        }
        return true
    }

    /// `_isWhitespace(node)`.
    func isWhitespace(_ node: HTMLNode) -> Bool {
        if node.kind == .text { return JSText.isBlank(node.data) }
        return node.isHTML(.br)
    }

    /// `_nextNode(node)`: the node, or the next sibling that is an element or has text that is not white space.
    func nextNode(_ start: HTMLNode?) -> HTMLNode? {
        var next = start
        while let current = next, !current.isElement, JSText.isBlank(current.data) { next = nextSibling(current) }
        return next
    }

    // MARK: Structure

    /// `_hasSingleTagInsideElement(element, tag)`.
    func hasSingleTagInsideElement(_ element: HTMLNode, _ tag: String) -> Bool {
        var count = 0
        for child in element.children {
            if child.isElement {
                count += 1
                if count > 1 || !isHTMLElement(child, tag) { return false }
            } else if child.kind == .text, let last = child.data.unicodeScalars.last, !JSText.isSpace(last.value) {
                return false
            }
        }
        return count == 1
    }

    /// `_isElementWithoutContent(node)`.
    func isElementWithoutContent(_ node: HTMLNode) -> Bool {
        guard node.isElement, ReadabilityText.isBlank(node) else { return false }
        let childCount = node.children.reduce(0) { $0 + ($1.isElement ? 1 : 0) }
        if childCount == 0 { return true }
        return childCount == countDescendants(of: node, named: "br") + countDescendants(of: node, named: "hr")
    }

    /// `_hasChildBlockElement(element)`: whether a descendant is a block element of `DIV_TO_P_ELEMS`.
    func hasChildBlockElement(_ element: HTMLNode) -> Bool {
        var found = false
        walkElements(element) { child in
            found = child.namespace == .html && Self.divToPElements.matches(child)
            return !found
        }
        return found
    }

    // MARK: Text

    /// `_getLinkDensity(element)`: the share of the text that is inside links.
    func getLinkDensity(_ element: HTMLNode) -> Double {
        let values = stats(of: element)
        let textLength = values.text.core
        if textLength == 0 { return 0 }
        if values.hashLinks == 0 { return Double(values.linkLength) / Double(textLength) }
        // A `#` link counts 0.3 of its text. The sum of these products depends on the order of the
        // additions, so add them in tree order, as the original does.
        var linkLength = 0.0
        for link in descendants(of: element, named: "a") {
            let href = link.attribute("href")
            let coefficient = href.map { ReadabilityPatterns.isHashURL($0) } == true ? 0.3 : 1.0
            linkLength += Double(stats(of: link).text.core) * coefficient
        }
        return linkLength / Double(textLength)
    }

    /// `_getTextDensity(e, tags)` for the tag names of a cached sum: the share of the text of the descendants.
    func getTextDensity(_ element: HTMLNode, sum: (SubtreeStats) -> Int) -> Double {
        let values = stats(of: element)
        if values.text.core == 0 { return 0 }
        return Double(sum(values)) / Double(values.text.core)
    }

    // MARK: Scores

    /// `_getClassWeight(e)`.
    func getClassWeight(_ element: HTMLNode) -> Double {
        guard flagIsActive(Self.flagWeightClasses) else { return 0 }
        var weight = 0.0
        if let name = classNameString(element), !name.isEmpty {
            let bytes = ReadabilityPatterns.lowered(name)
            if ReadabilityPatterns.isNegative(bytes) { weight -= 25 }
            if ReadabilityPatterns.isPositive(bytes) { weight += 25 }
        }
        if let id = element.attribute("id"), !id.isEmpty {
            let bytes = ReadabilityPatterns.lowered(id)
            if ReadabilityPatterns.isNegative(bytes) { weight -= 25 }
            if ReadabilityPatterns.isPositive(bytes) { weight += 25 }
        }
        return weight
    }

    /// `_initializeNode(node)`.
    func initializeNode(_ node: HTMLNode) {
        var score = 0.0
        if node.namespace == .html {
            switch node.localName {
            case "div": score += 5
            case "pre", "td", "blockquote": score += 3
            case "address", "ol", "ul", "dl", "dd", "dt", "li", "form": score -= 3
            case "h1", "h2", "h3", "h4", "h5", "h6", "th": score -= 5
            default: break
            }
        }
        score += getClassWeight(node)
        scores[ObjectIdentifier(node)] = Score(node: node, value: score)
    }

    // MARK: Byline and title

    /// `_isValidByline(node, matchString)`.
    func isValidByline(_ node: HTMLNode, matchBytes: [UInt8]) -> Bool {
        let itemprop = node.attribute("itemprop") ?? ""
        guard node.attribute("rel") == "author" || JSText.contains(itemprop, "author")
                || ReadabilityPatterns.isByline(matchBytes) else { return false }
        let length = ReadabilityText.innerTextLength(node, normalize: false)
        return length > 0 && length < 100
    }

    /// `_headerDuplicatesTitle(node)`.
    func headerDuplicatesTitle(_ node: HTMLNode) -> Bool {
        guard isHTMLElement(node, in: Self.headings12) else { return false }
        return textSimilarity(articleTitle, ReadabilityText.innerText(node, normalize: false)) > 0.75
    }
}
