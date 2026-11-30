// This file is part of the Swift port of Mozilla Readability 0.6.0 (https://github.com/mozilla/readability,
// tag 0.6.0, commit 04fd32f72b448c12b02ba6c40928b67e510bac49), plan N5 and ADR-0004.
// Changes: `_prepDocument`, `_replaceBrs`, `_prepArticle`, `_cleanStyles`, `_clean`, `_cleanMatchedNodes`,
// `_cleanHeaders`, `_removeScripts`, and `_postProcessContent` of `Readability.js` work on `HTMLNode`.
// A walk over a subtree uses an explicit stack. The original recurses.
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
    private static let presentationalAttributes: Set<String> = [
        "align", "background", "bgcolor", "border", "cellpadding", "cellspacing", "frame", "hspace", "rules",
        "style", "valign", "vspace"
    ]
    private static let deprecatedSizeElements = TagMatcher(["table", "th", "td", "hr", "pre"])
    private static let divSection = TagMatcher(["div", "section"])

    // MARK: Document

    /// `_removeScripts(doc)`.
    func removeScripts() {
        for node in descendants(of: document, named: ["script", "noscript"]).reversed() where node.parent != nil {
            removeFromParent(node)
        }
    }

    /// `_prepDocument()`.
    func prepDocument() {
        for node in descendants(of: document, named: "style").reversed() where node.parent != nil {
            removeFromParent(node)
        }
        if let body { replaceBrs(body) }
        for font in descendants(of: document, named: "font") { setNodeTag(font, "SPAN") }
    }

    /// `_replaceBrs(elem)`: replaces two or more successive `br` elements with one `p`.
    func replaceBrs(_ root: HTMLNode) {
        for lineBreak in descendants(of: root, named: "br") {
            var next = nextSibling(lineBreak)
            var replaced = false
            while true {
                next = nextNode(next)
                guard let candidate = next, candidate.isHTML(.br) else { break }
                replaced = true
                let brSibling = nextSibling(candidate)
                removeFromParent(candidate)
                next = brSibling
            }
            guard replaced else { continue }
            let paragraph = createElement("p")
            replaceChild(paragraph, with: lineBreak)
            next = nextSibling(paragraph)
            while let current = next {
                if current.isHTML(.br), let following = nextNode(nextSibling(current)),
                   following.isHTML(.br) {
                    break
                }
                if !isPhrasingContent(current) { break }
                let sibling = nextSibling(current)
                appendChild(paragraph, current)
                next = sibling
            }
            trimTrailingWhitespace(of: paragraph)
            if let parent = paragraph.parent, parent.isHTML(.p) { setNodeTag(parent, "DIV") }
        }
    }

    // MARK: Article

    /// `_prepArticle(articleContent)`.
    func prepArticle(_ articleContent: HTMLNode) {
        cleanStyles(articleContent)
        markDataTables(articleContent)
        fixLazyImages(articleContent)
        cleanConditionally(articleContent, "form")
        cleanConditionally(articleContent, "fieldset")
        for tag in ["object", "embed", "footer", "link", "aside"] { clean(articleContent, tag) }

        // Clean out elements with little content that have "share" in their id or class from the top candidates.
        for topCandidate in articleContent.children where topCandidate.isElement {
            cleanMatchedNodes(topCandidate) { [self] node in
                // A node without attributes has the match string " ", which has no word.
                guard !node.attributes.isEmpty || node.namespace == .svg else { return false }
                return ReadabilityPatterns.isShareElement(matchString(node)) && ReadabilityText.rawLength(node) < 500
            }
        }
        for tag in ["iframe", "input", "textarea", "select", "button"] { clean(articleContent, tag) }
        cleanHeaders(articleContent)

        // These are last: the cleaning above may have removed junk that affects them.
        cleanConditionally(articleContent, "table")
        cleanConditionally(articleContent, "ul")
        cleanConditionally(articleContent, "div")

        // H1 should be the title that is displayed separately.
        for heading in descendants(of: articleContent, named: "h1") { setNodeTag(heading, "h2") }

        for paragraph in descendants(of: articleContent, named: "p").reversed() where paragraph.parent != nil {
            let embedded = descendants(of: paragraph, named: ["img", "embed", "object", "iframe"])
            if embedded.isEmpty, ReadabilityText.isBlank(paragraph) { removeFromParent(paragraph) }
        }
        for lineBreak in descendants(of: articleContent, named: "br") {
            if let next = nextNode(nextSibling(lineBreak)), next.isHTML(.p) { removeFromParent(lineBreak) }
        }
        removeSingleCellTables(articleContent)
    }

    /// Replaces a table with one cell by the cell.
    private func removeSingleCellTables(_ articleContent: HTMLNode) {
        for table in descendants(of: articleContent, named: "table") {
            let tbody = hasSingleTagInsideElement(table, "tbody") ? firstElementChild(table) ?? table : table
            guard hasSingleTagInsideElement(tbody, "tr"), let row = firstElementChild(tbody),
                  hasSingleTagInsideElement(row, "td"), let cell = firstElementChild(row) else { continue }
            let phrasing = cell.children.allSatisfy { isPhrasingContent($0) }
            let replacement = setNodeTag(cell, phrasing ? "P" : "DIV")
            replaceChild(replacement, with: table)
        }
    }

    /// `_cleanStyles(e)`: removes the style attribute and the presentational attributes, except inside `svg`.
    func cleanStyles(_ root: HTMLNode) {
        func clean(_ element: HTMLNode) -> WalkStep {
            if element.localName.lowercased() == "svg" { return .skipChildren }
            if !element.attributes.isEmpty {
                let removesSize = element.namespace == .html && Self.deprecatedSizeElements.matches(element)
                element.attributes.removeAll { attribute in
                    guard attribute.namespace == nil else { return false }
                    return Self.presentationalAttributes.contains(attribute.name)
                        || (removesSize && (attribute.name == "width" || attribute.name == "height"))
                }
            }
            return .descend
        }
        if clean(root) == .descend { walkElements(root, step: clean) }
    }

    /// `_clean(e, tag)`: removes the elements, except videos of the allowed hosts in embeds.
    func clean(_ root: HTMLNode, _ tag: String) {
        let isEmbed = ["object", "embed", "iframe"].contains(tag)
        for node in descendants(of: root, named: tag).reversed() where node.parent != nil {
            if isEmbed, node.attributes.contains(where: { ReadabilityPatterns.isAllowedVideo($0.value) }) { continue }
            removeFromParent(node)
        }
    }

    /// `_cleanMatchedNodes(e, filter)`: removes the descendants of `e` that match the filter.
    func cleanMatchedNodes(_ root: HTMLNode, _ filter: (HTMLNode) -> Bool) {
        // The walk holds the children of each parent as they were when it entered the parent, so it can remove
        // the element that it visits.
        walkElements(root, step: { node in
            guard filter(node) else { return .descend }
            removeFromParent(node)
            return .skipChildren
        })
    }

    /// `_cleanHeaders(e)`: removes `h1` and `h2` with a low class weight.
    func cleanHeaders(_ root: HTMLNode) {
        for heading in descendants(of: root, named: ["h1", "h2"]).reversed() where heading.parent != nil {
            if getClassWeight(heading) < 0 { removeFromParent(heading) }
        }
    }

    // MARK: Post-processing

    /// `_postProcessContent(articleContent)`.
    func postProcessContent(_ articleContent: HTMLNode) {
        fixRelativeURIs(articleContent)
        simplifyNestedElements(articleContent)
        if !keepClasses { cleanClasses(articleContent) }
    }

    /// `_cleanClasses(node)`: keeps the classes of `classesToPreserve` only.
    func cleanClasses(_ root: HTMLNode) {
        func clean(_ node: HTMLNode) -> Bool {
            guard let value = node.attribute("class") else { return true }
            let names = value.unicodeScalars.split { JSText.isSpace($0.value) }
            let kept = names
                .map { String(String.UnicodeScalarView($0)) }
                .filter { name in classesToPreserve.contains { $0.utf8.elementsEqual(name.utf8) } }
                .joined(separator: " ")
            if kept.isEmpty {
                removeAttribute(node, "class")
            } else {
                setAttribute(node, "class", kept)
            }
            return true
        }
        _ = clean(root)
        walkElements(root, clean)
    }

    /// `_simplifyNestedElements(articleContent)`: removes empty `div` and `section` elements, and merges one
    /// into its only child when that child is a `div` or `section` too.
    func simplifyNestedElements(_ articleContent: HTMLNode) {
        walkMutating(articleContent) { start in
            var current = start
            while current.parent != nil, isHTMLElement(current, in: Self.divSection),
                  !(current.attribute("id")?.hasPrefix("readability") ?? false) {
                if isElementWithoutContent(current) {
                    removeFromParent(current)
                    return nil
                }
                guard hasSingleTagInsideElement(current, "div") || hasSingleTagInsideElement(current, "section"),
                      let child = firstElementChild(current) else { break }
                for attribute in current.attributes {
                    if let index = child.attributes.firstIndex(where: {
                        $0.namespace == attribute.namespace && $0.name == attribute.name
                    }) {
                        child.attributes[index] = attribute
                    } else {
                        child.attributes.append(attribute)
                    }
                }
                replaceChild(child, with: current)
                current = child
            }
            return current
        }
    }
}
