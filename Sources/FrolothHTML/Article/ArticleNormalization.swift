import Foundation

// Normalize article content before extraction. The converter applies equivalent rules to its own copy.
extension HTMLNode {
    /// HTML attribute shared by math and footnote normalization and Markdown conversion.
    public static let defaultNotationAttribute = "data-froloth-math-notation"

    // MARK: Math

    /// Matches `.katex-display, .katex, mjx-container, math, script[type^="math/tex"]`.
    private func isMathRoot() -> Bool {
        if localName == "mjx-container" || localName == "math" { return true }
        if hasAttribute("class"), hasClass("katex-display") || hasClass("katex") { return true }
        guard localName == "script", let type = attribute("type") else { return false }
        return JSText.asciiLowercased(type).utf8.starts(with: "math/tex".utf8)
    }

    /// `normalizeMath(doc)`: replaces each outermost math element below this node with a `span` that holds
    /// the TeX source and the notation (`inline` or `display`) in the configured attribute.
    public func normalizeMath(notationAttribute: String = HTMLNode.defaultNotationAttribute) {
        normalizeMath(in: descendantElements(), notationAttribute: notationAttribute)
    }

    /// `normalizeMath` for the elements of a tree that the caller listed before.
    public func normalizeMath(in elements: [HTMLNode], notationAttribute: String = HTMLNode.defaultNotationAttribute) {
        for node in elements where node.isMathRoot() {
            var ancestor = node.parent
            var nested = false
            while let current = ancestor, current.isElement {
                if current.isMathRoot() {
                    nested = true
                    break
                }
                ancestor = current.parent
            }
            if nested { continue }
            let math = node.localName == "math" ? node : node.descendantElements().first { $0.isNamed("math") }
            let annotation = math?.descendantElements().first {
                $0.isNamed("annotation") && $0.attribute("encoding") == "application/x-tex"
            }
            var tex = annotation.map { JSText.trim($0.textContent) } ?? ""
            if tex.isEmpty, let alternative = math?.attribute("alttext") { tex = JSText.trim(alternative) }
            if tex.isEmpty, let math { tex = JSText.trim(math.textWithoutAnnotations()) }
            if tex.isEmpty { tex = JSText.trim(node.textContent) }
            if tex.isEmpty { continue }
            let scriptType = node.localName == "script" ? node.attribute("type") : nil
            let isScriptDisplay = scriptType.map {
                JSText.contains(JSText.asciiLowercased($0), "mode=display")
            } ?? false
            let display = node.hasClass("katex-display") || node.attribute("display") == "true" || isScriptDisplay
                || math?.attribute("display") == "block"
            let span = HTMLNode.makeElement(
                "span", attributes: [HTMLAttribute(name: notationAttribute, value: display ? "display" : "inline")]
            )
            span.append(HTMLNode.makeText(tex))
            node.replaceWith(span)
        }
    }

    /// The text of an element without its `annotation` and `annotation-xml` descendants.
    private func textWithoutAnnotations() -> String {
        var result = ""
        var stack = Array(children.reversed())
        while let node = stack.popLast() {
            if node.kind == .text {
                result += node.data
            } else if node.kind == .element, node.localName != "annotation", node.localName != "annotation-xml" {
                stack.append(contentsOf: node.children.reversed())
            }
        }
        return result
    }

    // MARK: Images

    /// `normalizeImages(root, source)`: gives each image below this node one absolute `src` from `data-src`,
    /// `src`, or `srcset`, and removes the lazy-loading attributes.
    public func normalizeImageSources(base: WebURL?) {
        normalizeImageSources(in: descendantElements(), base: base)
    }

    /// `normalizeImages` for the elements of a tree that the caller listed before.
    public func normalizeImageSources(in elements: [HTMLNode], base: WebURL?) {
        for image in elements where image.localName == "img" {
            var candidates: [String?] = [image.attribute("data-src"), image.attribute("src")]
            let sources = JSText.split(image.attribute("srcset") ?? "", on: ",").map {
                JSText.firstToken(JSText.trim($0))
            }
            candidates += sources.reversed().map { Optional($0) }
            let url = candidates.lazy.compactMap { WebURL.absolute($0, base: base) }.first
            if let url { image.setAttribute("src", url) } else { image.removeAttribute("src") }
            for name in ["data-src", "srcset", "data-srcset"] { image.removeAttribute(name) }
        }
    }

    // MARK: Footnotes

    /// `sup a[href], a[role="doc-noteref"]`.
    private func isNoteLink() -> Bool {
        guard isNamed("a") else { return false }
        if attribute("role") == "doc-noteref" { return true }
        guard hasAttribute("href") else { return false }
        var ancestor = parent
        while let current = ancestor, current.isElement {
            if current.localName == "sup" { return true }
            ancestor = current.parent
        }
        return false
    }

    /// `li[id^="cite_note"], li[id^="fn"], [role="doc-footnote"], [role="doc-endnote"]`.
    private func isNoteTarget() -> Bool {
        if isNamed("li"), let id = attribute("id"),
           id.utf8.starts(with: "cite_note".utf8) || id.utf8.starts(with: "fn".utf8) {
            return true
        }
        let role = attribute("role")
        return role == "doc-footnote" || role == "doc-endnote"
    }

    /// `a[role="doc-backlink"], a[href*="#fnref"], a[href*="#cite_ref"]`.
    private func isBacklink() -> Bool {
        guard isNamed("a") else { return false }
        if attribute("role") == "doc-backlink" { return true }
        guard let href = attribute("href") else { return false }
        return JSText.contains(href, "#fnref") || JSText.contains(href, "#cite_ref")
    }

    /// `normalizeFootnotes(body, baseURL)`: replaces references to notes of the same page with `[^n]` marks, and
    /// moves each referenced note to the end of this node as a numbered `note-n` block, in the order of first
    /// reference.
    public func normalizeFootnotes(base: WebURL, notationAttribute: String = HTMLNode.defaultNotationAttribute) {
        let elements = descendantElements()
        var targets: [String: HTMLNode] = [:]
        for node in elements {
            if let id = node.attribute("id") { targets[id] = node }
        }
        var notes: [(target: HTMLNode, number: String)] = []
        // `querySelectorAll` finds the links before the loop changes the tree.
        for link in elements.filter({ $0.isNoteLink() }) {
            guard let target = link.noteTarget(base: base, targets: targets) else { continue }
            let number: String
            if let known = notes.first(where: { $0.target === target }) {
                number = known.number
            } else {
                number = String(notes.count + 1)
                notes.append((target, number))
            }
            link.replaceWithReference(number: number, notationAttribute: notationAttribute)
        }
        for (target, number) in notes { moveNote(target, number: number, notationAttribute: notationAttribute) }
    }

    /// The note that a link of the same page points to: its fragment is the id of a note element.
    private func noteTarget(base: WebURL, targets: [String: HTMLNode]) -> HTMLNode? {
        guard let href = WebURL.absolute(attribute("href"), base: base),
              let destination = WebURL.parse(href),
              let id = WebURL.decodeURIComponent(destination.hash), !id.isEmpty,
              destination.hrefWithoutFragment == base.hrefWithoutFragment,
              let target = targets[id], target.isNoteTarget() else { return nil }
        return target
    }

    /// Replaces the link, or its parent `sup` when the link is the only child, with a reference mark.
    private func replaceWithReference(number: String, notationAttribute: String) {
        let reference = HTMLNode.makeElement(
            "span", attributes: [HTMLAttribute(name: notationAttribute, value: number)]
        )
        let text = textContent
        if !text.isEmpty { reference.append(HTMLNode.makeText(text)) }
        guard let parent else { return }
        if parent.isNamed("sup"), parent.children.count == 1 {
            parent.replaceWith(reference)
        } else {
            replaceWith(reference)
        }
    }

    /// Moves the content of a note into a `note-n` block at the end of this node, without its backlinks, and
    /// removes the note, and its list when the list is empty.
    private func moveNote(_ target: HTMLNode, number: String, notationAttribute: String) {
        let note = HTMLNode.makeElement(
            "div", attributes: [HTMLAttribute(name: notationAttribute, value: "note-" + number)]
        )
        let text = target.descendantElements().first { $0.hasClass("reference-text") } ?? target
        note.append(contentsOf: text.children)
        for backlink in note.descendantElements() where backlink.isBacklink() { backlink.remove() }
        let list = target.parentElement
        target.remove()
        if let list, list.isNamed("ol") || list.isNamed("ul"), !list.children.contains(where: \.isElement) {
            list.remove()
        }
        append(note)
    }

    // MARK: Links and pictures

    /// Gives each `a[href]` below this node an absolute `href`, and removes the `href` that is not an `http`
    /// or `https` URL.
    public func normalizeLinks(base: WebURL?) {
        for link in descendantElements() where link.isNamed("a") && link.hasAttribute("href") {
            if let href = WebURL.absolute(link.attribute("href"), base: base) {
                link.setAttribute("href", href)
            } else {
                link.removeAttribute("href")
            }
        }
    }

    /// Replaces each `picture` below this node that has an `img` with that image.
    public func normalizePictures() {
        for picture in descendantElements() where picture.isNamed("picture") {
            if let image = picture.descendantElements().first(where: { $0.isNamed("img") }) {
                picture.replaceWith(image)
            }
        }
    }
}
