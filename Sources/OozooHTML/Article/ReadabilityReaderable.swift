// This file is part of the Swift port of Mozilla Readability 0.6.0 (https://github.com/mozilla/readability,
// tag 0.6.0, commit 04fd32f72b448c12b02ba6c40928b67e510bac49), plan N5 and ADR-0004.
// Changes: `isProbablyReaderable` of `Readability-readerable.js` works on `HTMLNode`. It reads the tree
// and does not change it. The selectors `p, pre, article`, `div > br`, and `li p` are tree walks.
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

/// `isProbablyReaderable(doc, { minContentLength, minScore })` with the default visibility check.
enum ReadabilityReaderable {
    /// `doc.querySelectorAll("p, pre, article")`, then the parents of `div > br`, once each.
    private static func candidateNodes(_ document: HTMLNode) -> [HTMLNode] {
        var nodes: [HTMLNode] = []
        var parents: [HTMLNode] = []
        var seen: Set<ObjectIdentifier> = []
        var stack: [(node: HTMLNode, next: Int)] = [(document, 0)]
        while let top = stack.last {
            let children = top.node.children
            if top.next >= children.count {
                stack.removeLast()
                continue
            }
            stack[stack.count - 1].next = top.next + 1
            let child = children[top.next]
            guard child.isElement else { continue }
            switch child.localName {
            case "p", "pre", "article": nodes.append(child)
            case "br":
                if let parent = child.parent, parent.isElement, parent.localName == "div",
                   seen.insert(ObjectIdentifier(parent)).inserted {
                    parents.append(parent)
                }
            default: break
            }
            if !child.children.isEmpty { stack.append((child, 0)) }
        }
        return nodes + parents
    }

    static func check(_ document: HTMLNode, minContentLength: Int, minScore: Double) -> Bool {
        let nodes = candidateNodes(document)
        var score = 0.0
        for node in nodes {
            guard isVisible(node) else { continue }
            let matchText = ReadabilityPatterns.lowered(
                (node.namespace == .svg ? "[object SVGAnimatedString]" : node.attribute("class") ?? "")
                    + " " + (node.attribute("id") ?? "")
            )
            let isUnlikely = ReadabilityPatterns.isUnlikelyCandidate(matchText)
            if isUnlikely, !ReadabilityPatterns.isOkMaybeItsACandidate(matchText) { continue }
            if isInsideListItem(node) { continue }
            let length = ReadabilityText.innerTextLength(node, normalize: false)
            if length < minContentLength { continue }
            score += Double(length - minContentLength).squareRoot()
            if score > minScore { return true }
        }
        return false
    }

    /// `isNodeVisible(node)`.
    private static func isVisible(_ node: HTMLNode) -> Bool {
        guard !node.attributes.isEmpty else { return true }
        if node.namespace != .mathML, let source = node.attribute("style"),
           ReadabilityInlineStyle(source).display == "none" {
            return false
        }
        if node.attributes.contains(where: { $0.namespace == nil && $0.name == "hidden" }) { return false }
        guard node.attribute("aria-hidden") == "true" else { return true }
        return node.namespace != .svg && JSText.contains(node.attribute("class") ?? "", "fallback-image")
    }

    /// `node.matches("li p")`: the node is a `p` with an `li` ancestor.
    private static func isInsideListItem(_ node: HTMLNode) -> Bool {
        guard node.localName == "p" else { return false }
        var parent = node.parent
        while let current = parent {
            if current.isElement, current.localName == "li" { return true }
            parent = current.parent
        }
        return false
    }
}
