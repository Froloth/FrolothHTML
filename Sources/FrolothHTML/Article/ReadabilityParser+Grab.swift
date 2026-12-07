// This file is part of the Swift port of Mozilla Readability 0.6.0 (https://github.com/mozilla/readability,
// tag 0.6.0, commit 04fd32f72b448c12b02ba6c40928b67e510bac49), plan N5 and ADR-0004.
// Changes: `_grabArticle` of `Readability.js` is split into node preparation, scoring, top candidate
// selection, sibling merging, and the retry decision. Resetting the page for a retry clones the saved child
// nodes of the body instead of parsing `pageCacheHtml` again with `innerHTML`.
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
    private static let tagsToScore = TagMatcher(["section", "h2", "h3", "h4", "h5", "h6", "p", "td", "pre"])
    private static let unlikelyRoles: Set<String> = [
        "menu", "menubar", "complementary", "navigation", "alert", "alertdialog", "dialog"
    ]
    private static let emptyRemovable = TagMatcher(["div", "section", "header", "h1", "h2", "h3", "h4", "h5", "h6"])
    private static let alterToDivExceptions = TagMatcher(["div", "article", "section", "p", "ol", "ul"])

    /// `_grabArticle(page)`: the element that holds the article, or nil.
    func grabArticle() -> HTMLNode? {
        guard let page = body else { return nil }
        let pageCache = page.children.map { deepClone($0) }
        while true {
            scores.removeAll()
            statsCache.removeAll()
            let toScore = prepareNodes()
            let candidates = scoreCandidates(toScore)
            let (topCandidate, neededToCreate) = selectTopCandidate(candidates, page: page)
            // The merge moves the top candidate: keep the parent for the text direction.
            let parentOfTopCandidate = topCandidate.parent
            var articleContent = buildArticleContent(topCandidate, neededToCreate: neededToCreate)
            let textLength = ReadabilityText.innerTextLength(articleContent)
            var parseSuccessful = textLength >= charThreshold
            if !parseSuccessful {
                // Too little text: restore the page and run again with fewer filters.
                resetPage(page, to: pageCache)
                attempts.append(Attempt(content: articleContent, textLength: textLength))
                if !removeNextFlag() {
                    // No luck after removing flags: use the longest text of the attempts.
                    guard let best = bestAttempt() else { return nil }
                    articleContent = best
                    parseSuccessful = true
                }
            }
            if parseSuccessful {
                findDirection(parentOfTopCandidate: parentOfTopCandidate, topCandidate: topCandidate)
                return articleContent
            }
        }
    }

    /// Merges the siblings of the top candidate, prepares the article, and gives it the page element.
    private func buildArticleContent(_ topCandidate: HTMLNode, neededToCreate: Bool) -> HTMLNode {
        let articleContent = createElement("DIV")
        if let parent = topCandidate.parent { mergeSiblings(of: topCandidate, in: parent, into: articleContent) }
        prepArticle(articleContent)
        if neededToCreate {
            setAttribute(topCandidate, "id", "readability-page-1")
            setAttribute(topCandidate, "class", "page")
        } else {
            let div = createElement("DIV")
            setAttribute(div, "id", "readability-page-1")
            setAttribute(div, "class", "page")
            moveChildren(from: articleContent, to: div)
            appendChild(articleContent, div)
        }
        return articleContent
    }

    /// Removes the next filter flag. It returns false when none is left.
    private func removeNextFlag() -> Bool {
        for flag in [Self.flagStripUnlikelys, Self.flagWeightClasses, Self.flagCleanConditionally]
        where flagIsActive(flag) {
            removeFlag(flag)
            return true
        }
        return false
    }

    /// The content of the attempt with the longest text, or nil when no attempt has text.
    private func bestAttempt() -> HTMLNode? {
        let ranked = attempts.enumerated().sorted {
            $0.element.textLength != $1.element.textLength
                ? $0.element.textLength > $1.element.textLength : $0.offset < $1.offset
        }
        guard let best = ranked.first?.element, best.textLength != 0 else { return nil }
        return best.content
    }

    /// `page.innerHTML = pageCacheHtml`.
    private func resetPage(_ page: HTMLNode, to cache: [HTMLNode]) {
        statsCache.removeAll()
        for child in page.children { child.parent = nil }
        page.children = cache.map { deepClone($0) }
        for child in page.children { child.parent = page }
        indexHints.removeAll()
    }

    /// The text direction from the parent of the top candidate, the top candidate, and their ancestors.
    private func findDirection(parentOfTopCandidate: HTMLNode?, topCandidate: HTMLNode) {
        var chain: [HTMLNode] = []
        if let parent = parentOfTopCandidate {
            chain = [parent, topCandidate] + ancestors(of: parent)
        } else {
            chain = [topCandidate]
        }
        for node in chain where node.isElement {
            if let direction = node.attribute("dir"), !direction.isEmpty {
                articleDir = direction
                return
            }
        }
    }

    // MARK: Node preparation

    /// The first loop of `_grabArticle`: removes hidden, unlikely, and empty nodes, finds the byline, and turns
    /// `div` elements into `p` elements. It returns the elements to score.
    private func prepareNodes() -> [HTMLNode] {
        guard let root = document.documentElement else { return [] }
        let stripUnlikelyCandidates = flagIsActive(Self.flagStripUnlikelys)
        var elementsToScore: [HTMLNode] = []
        var shouldRemoveTitleHeader = true
        walkMutating(root) { current in
            if current.isHTML(.html) { articleLang = current.attribute("lang") }
            let hasClassOrID = current.namespace == .svg || !current.attributes.isEmpty
            let matchBytes = hasClassOrID ? ReadabilityPatterns.lowered(matchString(current)) : [0x20]
            if shouldRemoveNode(
                current, matchBytes: matchBytes, stripUnlikelyCandidates: stripUnlikelyCandidates,
                shouldRemoveTitleHeader: &shouldRemoveTitleHeader
            ) {
                removeFromParent(current)
                return nil
            }
            if isHTMLElement(current, in: Self.tagsToScore) { elementsToScore.append(current) }
            if current.isHTML(.div) { return convertDiv(current, elementsToScore: &elementsToScore) }
            return current
        }
        return elementsToScore
    }

    /// Whether the first loop of `_grabArticle` removes the node. A byline is stored as it is removed.
    private func shouldRemoveNode(
        _ node: HTMLNode, matchBytes: [UInt8], stripUnlikelyCandidates: Bool, shouldRemoveTitleHeader: inout Bool
    ) -> Bool {
        if !isProbablyVisible(node) { return true }
        if node.attribute("aria-modal") == "true", node.attribute("role") == "dialog" { return true }
        if (articleByline ?? "").isEmpty, (metadata.byline ?? "").isEmpty,
           isValidByline(node, matchBytes: matchBytes) {
            articleByline = JSText.trim(ReadabilityText.textContent(findNameNode(in: node) ?? node))
            return true
        }
        if shouldRemoveTitleHeader, headerDuplicatesTitle(node) {
            shouldRemoveTitleHeader = false
            return true
        }
        if stripUnlikelyCandidates, shouldStripUnlikely(node, matchBytes: matchBytes) { return true }
        return isHTMLElement(node, in: Self.emptyRemovable) && isElementWithoutContent(node)
    }

    /// Turns a `div` into paragraphs. It returns the node that takes the place of the `div`.
    private func convertDiv(_ div: HTMLNode, elementsToScore: inout [HTMLNode]) -> HTMLNode {
        wrapPhrasingContent(in: div)
        // A `div` with only a `p` inside and no text is a paragraph; a `div` without block children is too.
        if hasSingleTagInsideElement(div, "p"), getLinkDensity(div) < 0.25, let child = firstElementChild(div) {
            replaceChild(child, with: div)
            elementsToScore.append(child)
            return child
        }
        if !hasChildBlockElement(div) {
            let paragraph = setNodeTag(div, "P")
            elementsToScore.append(paragraph)
            return paragraph
        }
        return div
    }

    /// The first descendant with an `itemprop` that has `name`, inside the node: a better byline source.
    private func findNameNode(in node: HTMLNode) -> HTMLNode? {
        let end = getNextNode(node, ignoreSelfAndKids: true)
        var next = getNextNode(node)
        while let current = next, current !== end {
            if let itemprop = current.attribute("itemprop"), JSText.contains(itemprop, "name") { return current }
            next = getNextNode(current)
        }
        return nil
    }

    private func shouldStripUnlikely(_ node: HTMLNode, matchBytes: [UInt8]) -> Bool {
        if ReadabilityPatterns.isUnlikelyCandidate(matchBytes), !ReadabilityPatterns.isOkMaybeItsACandidate(matchBytes),
           !hasAncestorTag(node, "table"), !hasAncestorTag(node, "code"),
           !node.isHTML(.body), !node.isHTML(.a) {
            return true
        }
        if let role = node.attribute("role"), Self.unlikelyRoles.contains(role) { return true }
        return false
    }

    /// Puts phrasing content of a `div` into paragraphs.
    private func wrapPhrasingContent(in div: HTMLNode) {
        var paragraph: HTMLNode?
        var index = 0
        while index < div.children.count {
            let child = div.children[index]
            if isPhrasingContent(child) {
                if let open = paragraph {
                    appendChild(open, child)
                    continue
                }
                if !isWhitespace(child) {
                    let created = createElement("p")
                    replaceChild(created, with: child)
                    appendChild(created, child)
                    paragraph = created
                }
            } else if let open = paragraph {
                trimTrailingWhitespace(of: open)
                paragraph = nil
            }
            index += 1
        }
    }

    /// `while (p.lastChild && this._isWhitespace(p.lastChild)) p.lastChild.remove()`.
    func trimTrailingWhitespace(of node: HTMLNode) {
        while let last = node.children.last, isWhitespace(last) { removeFromParent(last) }
    }

    // MARK: Scoring

    /// The second loop of `_grabArticle`: scores the elements and adds the score to their ancestors.
    private func scoreCandidates(_ elementsToScore: [HTMLNode]) -> [HTMLNode] {
        var candidates: [HTMLNode] = []
        for element in elementsToScore {
            guard let parent = element.parent, parent.isElement else { continue }
            let values = stats(of: element)
            let length = values.text.core
            if length < 25 { continue }
            let nearest = ancestors(of: element, maxDepth: 5)
            if nearest.isEmpty { continue }
            // One point for the paragraph, one for each comma and one more, and one for each 100 characters.
            let contentScore = 1.0 + Double(values.commaLikes + 1) + Double(min(length / 100, 3))
            for (level, ancestor) in nearest.enumerated() {
                guard ancestor.isElement, let grandParent = ancestor.parent, grandParent.isElement else { continue }
                let key = ObjectIdentifier(ancestor)
                if scores[key] == nil {
                    initializeNode(ancestor)
                    candidates.append(ancestor)
                }
                let divider = level == 0 ? 1.0 : (level == 1 ? 2.0 : Double(level) * 3.0)
                scores[key]?.value += contentScore / divider
            }
        }
        return candidates
    }

    func score(of node: HTMLNode) -> Double? { scores[ObjectIdentifier(node)]?.value }

    /// The top candidates: the best `nbTopCandidates` scores after the link density, best first.
    private func topCandidates(of candidates: [HTMLNode]) -> [HTMLNode] {
        var top: [HTMLNode] = []
        for candidate in candidates {
            let key = ObjectIdentifier(candidate)
            let candidateScore = (scores[key]?.value ?? 0) * (1 - getLinkDensity(candidate))
            scores[key]?.value = candidateScore
            for index in 0..<max(nbTopCandidates, 0) {
                if index >= top.count || candidateScore > (score(of: top[index]) ?? 0) {
                    top.insert(candidate, at: min(index, top.count))
                    if top.count > nbTopCandidates { top.removeLast() }
                    break
                }
            }
        }
        return top
    }

    /// The top candidate and whether the parser had to create it from the body.
    private func selectTopCandidate(_ candidates: [HTMLNode], page: HTMLNode) -> (HTMLNode, Bool) {
        let top = topCandidates(of: candidates)
        guard let first = top.first, !first.isHTML(.body) else {
            // No candidate: use the body as a last resort, with its children moved into a new `div`.
            let created = createElement("DIV")
            moveChildren(from: page, to: created)
            appendChild(page, created)
            initializeNode(created)
            return (created, true)
        }
        var topCandidate = commonAncestorOfCloseCandidates(top) ?? first
        if scores[ObjectIdentifier(topCandidate)] == nil { initializeNode(topCandidate) }
        topCandidate = parentWithHigherScore(of: topCandidate)
        topCandidate = outermostSingleChildAncestor(of: topCandidate)
        if scores[ObjectIdentifier(topCandidate)] == nil { initializeNode(topCandidate) }
        return (topCandidate, false)
    }

    /// A better top candidate: an ancestor of at least three of the close top candidates.
    private func commonAncestorOfCloseCandidates(_ top: [HTMLNode]) -> HTMLNode? {
        let topScore = score(of: top[0]) ?? 0
        var alternativeAncestors: [[HTMLNode]] = []
        for candidate in top.dropFirst() where (score(of: candidate) ?? 0) / topScore >= 0.75 {
            alternativeAncestors.append(ancestors(of: candidate))
        }
        let minimumTopCandidates = 3
        guard alternativeAncestors.count >= minimumTopCandidates else { return nil }
        var parent = top[0].parent
        while let current = parent, !current.isHTML(.body) {
            var lists = 0
            for list in alternativeAncestors where lists < minimumTopCandidates {
                if list.contains(where: { $0 === current }) { lists += 1 }
            }
            if lists >= minimumTopCandidates { return current }
            parent = current.parent
        }
        return nil
    }

    /// Parents of candidates have scores of their own. If the score rises in the first steps up the tree, the
    /// content may be in other places that this parent unifies, so use it.
    private func parentWithHigherScore(of candidate: HTMLNode) -> HTMLNode {
        var parent = candidate.parent
        var lastScore = score(of: candidate) ?? 0
        let scoreThreshold = lastScore / 3
        while let current = parent, !current.isHTML(.body) {
            if let parentScore = score(of: current) {
                if parentScore < scoreThreshold { break }
                if parentScore > lastScore { return current }
                lastScore = parentScore
            }
            parent = current.parent
        }
        return candidate
    }

    /// With a single child, use the parent: the siblings of the parent may hold the rest of the article.
    private func outermostSingleChildAncestor(of candidate: HTMLNode) -> HTMLNode {
        var topCandidate = candidate
        while let parent = topCandidate.parent, !parent.isHTML(.body),
              parent.children.reduce(0, { $0 + ($1.isElement ? 1 : 0) }) == 1 {
            topCandidate = parent
        }
        return topCandidate
    }

    // MARK: Siblings

    /// Moves the top candidate and the related siblings into the article content.
    private func mergeSiblings(of topCandidate: HTMLNode, in parent: HTMLNode, into articleContent: HTMLNode) {
        let topScore = score(of: topCandidate) ?? 0
        let threshold = max(10, topScore * 0.2)
        for sibling in parent.children where sibling.isElement {
            var append = false
            if sibling === topCandidate {
                append = true
            } else {
                var bonus = 0.0
                if let siblingClass = classNameString(sibling), let topClass = classNameString(topCandidate),
                   siblingClass.utf8.elementsEqual(topClass.utf8), !topClass.isEmpty {
                    bonus += topScore * 0.2
                }
                if let siblingScore = score(of: sibling), siblingScore + bonus >= threshold {
                    append = true
                } else if sibling.isHTML(.p) {
                    let linkDensity = getLinkDensity(sibling)
                    let content = ReadabilityText.innerText(sibling)
                    let length = content.utf16.count
                    if length > 80, linkDensity < 0.25 {
                        append = true
                    } else if length < 80, length > 0, linkDensity == 0, ReadabilityPatterns.hasSentenceEnd(content) {
                        append = true
                    }
                }
            }
            if append {
                var moved = sibling
                if !isHTMLElement(sibling, in: Self.alterToDivExceptions) { moved = setNodeTag(sibling, "DIV") }
                appendChild(articleContent, moved)
            }
        }
    }
}
