import Foundation

/// The input normalization of the extractor (`Tools/ribbonpage-bundle/entry.cjs`), for a conversion with a base URL:
/// raw math, lazy images, footnotes, links, and `picture`. The extractor does the first two before Readability
/// and the others after it; Readability is not part of this step, so the order here is the order of the
/// extractor. Site rules are not part of it either (plan N6): the `ar5iv` equation tables, the MDN code
/// examples, and the `data-language` of MDN `brush:` classes stay out.
extension MarkdownTree {
    mutating func normalizeForExtraction(root: Int, baseURL: String) {
        let base = WebURL.parse(baseURL)
        normalizeMath(root)
        normalizeImages(root, base: base)
        if let base { normalizeFootnotes(root, base: base) }
        normalizeLinks(root, base: base)
        normalizePictures(root)
    }

    // MARK: Math

    /// Matches `.katex-display, .katex, mjx-container, math, script[type^="math/tex"]`.
    private func isMathRoot(_ node: Int) -> Bool {
        let name = nodes[node].localName
        if name == "mjx-container" || name == "math" { return true }
        if hasClass(node, "katex-display") || hasClass(node, "katex") { return true }
        guard name == "script", let type = attribute(node, "type") else { return false }
        return JSText.asciiLowercased(type).utf8.starts(with: "math/tex".utf8)
    }

    /// `normalizeMath`: replaces each outermost math element with a `span` that holds the TeX source.
    private mutating func normalizeMath(_ root: Int) {
        for node in descendantElements(of: root) {
            guard isMathRoot(node), ancestor(of: node, where: { isMathRoot($0) }) == nil else { continue }
            let math = nodes[node].localName == "math" ? node : firstDescendant(of: node) { isNamed($0, "math") }
            let annotation = math.flatMap { math in
                firstDescendant(of: math) {
                    isNamed($0, "annotation") && attribute($0, "encoding") == "application/x-tex"
                }
            }
            var tex = annotation.map { JSText.trim(textContent($0)) } ?? ""
            if tex.isEmpty, let math, let alternative = attribute(math, "alttext") { tex = JSText.trim(alternative) }
            if tex.isEmpty, let math { tex = JSText.trim(textWithoutAnnotations(math)) }
            if tex.isEmpty { tex = JSText.trim(textContent(node)) }
            if tex.isEmpty { continue }
            let scriptType = nodes[node].localName == "script" ? attribute(node, "type") : nil
            let isScriptDisplay = scriptType.map { JSText.contains(JSText.asciiLowercased($0), "mode=display") }
                ?? false
            let display = hasClass(node, "katex-display") || attribute(node, "display") == "true" || isScriptDisplay
                || math.flatMap { attribute($0, "display") } == "block"
            let span = makeElement(
                "span", attributes: [HTMLAttribute(name: notationAttribute, value: display ? "display" : "inline")]
            )
            append(makeText(tex), to: span)
            replace(node, with: [span])
        }
    }

    /// The text of a math element without its `annotation` and `annotation-xml` descendants.
    private func textWithoutAnnotations(_ math: Int) -> String {
        var result = ""
        var stack = children(of: math).reversed().map { $0 }
        while let node = stack.popLast() {
            if nodes[node].kind == .text {
                result += nodes[node].data
            } else if nodes[node].kind == .element,
                      nodes[node].localName != "annotation", nodes[node].localName != "annotation-xml" {
                stack.append(contentsOf: children(of: node).reversed())
            }
        }
        return result
    }

    // MARK: Images

    /// `normalizeImages`: gives each image one absolute `src` from `data-src`, `src`, or `srcset`.
    private mutating func normalizeImages(_ root: Int, base: WebURL?) {
        for image in descendantElements(of: root) where nodes[image].tag == .img {
            var candidates: [String?] = [attribute(image, "data-src"), attribute(image, "src")]
            let sources = JSText.split(attribute(image, "srcset") ?? "", on: ",").map {
                JSText.firstToken(JSText.trim($0))
            }
            candidates += sources.reversed().map { Optional($0) }
            let url = candidates.lazy.compactMap { WebURL.absolute($0, base: base) }.first
            if let url { setAttribute(image, "src", url) } else { removeAttribute(image, "src") }
            for name in ["data-src", "srcset", "data-srcset"] { removeAttribute(image, name) }
        }
    }

    // MARK: Footnotes

    /// `sup a[href], a[role="doc-noteref"]`.
    private func isNoteLink(_ node: Int) -> Bool {
        guard nodes[node].tag == .a else { return false }
        if attribute(node, "role") == "doc-noteref" { return true }
        return hasAttribute(node, "href") && ancestor(of: node, where: { nodes[$0].tag == .sup }) != nil
    }

    /// `li[id^="cite_note"], li[id^="fn"], [role="doc-footnote"], [role="doc-endnote"]`.
    private func isNoteTarget(_ node: Int) -> Bool {
        if nodes[node].tag == .li, let id = attribute(node, "id"),
           id.utf8.starts(with: "cite_note".utf8) || id.utf8.starts(with: "fn".utf8) {
            return true
        }
        let role = attribute(node, "role")
        return role == "doc-footnote" || role == "doc-endnote"
    }

    /// `a[role="doc-backlink"], a[href*="#fnref"], a[href*="#cite_ref"]`.
    private func isBacklink(_ node: Int) -> Bool {
        guard nodes[node].tag == .a else { return false }
        if attribute(node, "role") == "doc-backlink" { return true }
        guard let href = attribute(node, "href") else { return false }
        return JSText.contains(href, "#fnref") || JSText.contains(href, "#cite_ref")
    }

    /// `normalizeFootnotes`: replaces references to notes of the same page with `[^n]` marks, and moves each
    /// referenced note to the end of the body as a numbered `note-n` block, in the order of first reference.
    private mutating func normalizeFootnotes(_ body: Int, base: WebURL) {
        var targets: [String: Int] = [:]
        for node in descendantElements(of: body) {
            if let id = attribute(node, "id") { targets[id] = node }
        }
        var notes: [(target: Int, number: String)] = []
        for link in descendantElements(of: body) where isNoteLink(link) {
            guard let target = noteTarget(of: link, base: base, targets: targets) else { continue }
            let number: String
            if let known = notes.first(where: { $0.target == target }) {
                number = known.number
            } else {
                number = String(notes.count + 1)
                notes.append((target, number))
            }
            replaceWithReference(link, number: number)
        }
        for (target, number) in notes { moveNote(target, number: number, to: body) }
    }

    /// The note that a link of the same page points to: its fragment is the id of a note element.
    private func noteTarget(of link: Int, base: WebURL, targets: [String: Int]) -> Int? {
        guard let href = WebURL.absolute(attribute(link, "href"), base: base),
              let destination = WebURL.parse(href),
              let id = WebURL.decodeURIComponent(destination.hash), !id.isEmpty,
              destination.hrefWithoutFragment == base.hrefWithoutFragment,
              let target = targets[id], isNoteTarget(target) else { return nil }
        return target
    }

    /// Replaces the link, or its parent `sup` when the link is the only child, with a reference mark.
    private mutating func replaceWithReference(_ link: Int, number: String) {
        let reference = makeElement("span", attributes: [HTMLAttribute(name: notationAttribute, value: number)])
        let text = textContent(link)
        if !text.isEmpty { append(makeText(text), to: reference) }
        let parent = nodes[link].parent
        guard parent != -1 else { return }
        if nodes[parent].tag == .sup, nodes[parent].first == link, nodes[parent].last == link {
            replace(parent, with: [reference])
        } else {
            replace(link, with: [reference])
        }
    }

    /// Moves the content of a note into a `note-n` block at the end of the body, without its backlinks,
    /// and removes the note, and its list when the list is empty.
    private mutating func moveNote(_ target: Int, number: String, to body: Int) {
        let note = makeElement("div", attributes: [HTMLAttribute(name: notationAttribute, value: "note-" + number)])
        let text = firstDescendant(of: target) { hasClass($0, "reference-text") } ?? target
        for child in children(of: text) { append(child, to: note) }
        for backlink in descendantElements(of: note) where isBacklink(backlink) { detach(backlink) }
        let list = nodes[target].parent
        detach(target)
        if list != -1, nodes[list].tag == .ol || nodes[list].tag == .ul, elementChildren(list).isEmpty {
            detach(list)
        }
        append(note, to: body)
    }

    // MARK: Links and pictures

    /// Gives each `a[href]` an absolute `href`, and removes the `href` that is not an `http` or `https` URL.
    private mutating func normalizeLinks(_ body: Int, base: WebURL?) {
        for link in descendantElements(of: body) where nodes[link].tag == .a && hasAttribute(link, "href") {
            if let href = WebURL.absolute(attribute(link, "href"), base: base) {
                setAttribute(link, "href", href)
            } else {
                removeAttribute(link, "href")
            }
        }
    }

    /// Replaces each `picture` that has an `img` with that image.
    private mutating func normalizePictures(_ body: Int) {
        for picture in descendantElements(of: body) where nodes[picture].localName == "picture" {
            if let image = firstDescendant(of: picture, where: { nodes[$0].tag == .img }) {
                replace(picture, with: [image])
            }
        }
    }
}
