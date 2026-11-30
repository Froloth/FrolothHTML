import Foundation

/// The scopes of "has an element in scope" (WHATWG HTML §13.2.4.2).
enum HTMLScope {
    case regular, listItem, button, table, select
}

// The stack of open elements, scope checks, and element insertion.
extension HTMLTreeBuilder {
    // MARK: Scope

    private func isBoundary(_ node: HTMLNode, _ scope: HTMLScope) -> Bool {
        switch node.namespace {
        case .html:
            switch scope {
            case .select: return node.tag != .optgroup && node.tag != .option
            case .table: return node.tag == .html || node.tag == .table || node.tag == .template
            default: break
            }
            switch node.tag {
            case .applet, .caption, .html, .table, .td, .th, .marquee, .object, .select, .template: return true
            case .ol, .ul: return scope == .listItem
            case .button: return scope == .button
            default: return false
            }
        case .mathML:
            return scope != .table && (scope == .select || node.tag.isMathMLTextPoint || node.tag == .annotationXML)
        case .svg:
            return scope != .table
                && (scope == .select || node.tag == .foreignObject || node.tag == .desc || node.tag == .title)
        }
    }

    func has(_ tag: HTMLTag, in scope: HTMLScope = .regular) -> Bool {
        guard stack.hasOpen(tag) else { return false }
        var index = stack.count - 1
        while index >= 0 {
            let node = stack[index]
            if node.isHTML(tag) { return true }
            if isBoundary(node, scope) { return false }
            index -= 1
        }
        return false
    }

    func hasHeading(in scope: HTMLScope = .regular) -> Bool {
        var index = stack.count - 1
        while index >= 0 {
            let node = stack[index]
            if node.namespace == .html, node.tag.isHeading { return true }
            if isBoundary(node, scope) { return false }
            index -= 1
        }
        return false
    }

    func has(node target: HTMLNode, in scope: HTMLScope = .regular) -> Bool {
        var index = stack.count - 1
        while index >= 0 {
            let node = stack[index]
            if node === target { return true }
            if isBoundary(node, scope) { return false }
            index -= 1
        }
        return false
    }

    /// Whether the stack holds an HTML element with this tag at any depth.
    func stackHas(_ tag: HTMLTag) -> Bool {
        stack.hasOpen(tag)
    }

    func stackIndex(of target: HTMLNode) -> Int? {
        var index = stack.count - 1
        while index >= 0 {
            if stack[index] === target { return index }
            index -= 1
        }
        return nil
    }

    // MARK: Popping

    /// Pops elements until an HTML element with this tag has been popped.
    func popUntil(_ tag: HTMLTag) {
        while let node = stack.popLast() {
            if node.isHTML(tag) { break }
        }
    }

    func popUntilHeading() {
        while let node = stack.popLast() {
            if node.namespace == .html, node.tag.isHeading { break }
        }
    }

    func popUntil(node target: HTMLNode) {
        while let node = stack.popLast() {
            if node === target { break }
        }
    }

    /// Generate implied end tags, optionally leaving out one tag.
    func generateImpliedEndTags(except excluded: HTMLTag = .unknown) {
        while let node = stack.last, node.namespace == .html, node.tag.isImpliedEndTag, node.tag != excluded {
            stack.removeLast()
        }
    }

    func generateAllImpliedEndTags() {
        while let node = stack.last, node.namespace == .html {
            switch node.tag {
            case .caption, .colgroup, .tbody, .td, .tfoot, .th, .thead, .tr: stack.removeLast()
            default:
                guard node.tag.isImpliedEndTag else { return }
                stack.removeLast()
            }
        }
    }

    /// Closes a `p` element: the "close a p element" algorithm.
    func closePElement() {
        generateImpliedEndTags(except: .p)
        popUntil(.p)
    }

    func closePIfInButtonScope() {
        if has(.p, in: .button) { closePElement() }
    }

    func clearStackBack(toOneOf tags: [HTMLTag]) {
        while let node = stack.last {
            if node.namespace == .html, node.tag == .html || node.tag == .template || tags.contains(node.tag) { return }
            stack.removeLast()
        }
    }

    func clearBackToTableContext() { clearStackBack(toOneOf: [.table]) }
    func clearBackToTableBodyContext() { clearStackBack(toOneOf: [.tbody, .tfoot, .thead]) }
    func clearBackToTableRowContext() { clearStackBack(toOneOf: [.tr]) }

    // MARK: Reset the insertion mode

    func resetInsertionMode() {
        var index = stack.count - 1
        while index >= 0 {
            var node = stack[index]
            let last = index == 0
            if last, let contextElement { node = contextElement }
            if node.namespace == .html,
               let newMode = Self.mode(resetBy: node, index: index, last: last, builder: self) {
                mode = newMode
                return
            }
            if last { break }
            index -= 1
        }
        mode = .inBody
    }

    // swiftlint:disable:next cyclomatic_complexity
    private static func mode(
        resetBy node: HTMLNode, index: Int, last: Bool, builder: HTMLTreeBuilder
    ) -> HTMLInsertionMode? {
        switch node.tag {
        case .select: builder.selectMode(above: index, last: last)
        case .td, .th: last ? nil : .inCell
        case .tr: .inRow
        case .tbody, .thead, .tfoot: .inTableBody
        case .caption: .inCaption
        case .colgroup: .inColumnGroup
        case .table: .inTable
        case .template: builder.templateModes.last ?? .inTemplate
        case .head: last ? nil : .inHead
        case .body: .inBody
        case .frameset: .inFrameset
        case .html: builder.headElement == nil ? .beforeHead : .afterHead
        default: nil
        }
    }

    /// The mode for a `select` element found while resetting: "in select in table" when a table is
    /// an ancestor before any template.
    func selectMode(above index: Int, last: Bool) -> HTMLInsertionMode {
        if last { return .inSelect }
        var ancestor = index - 1
        while ancestor > 0 {
            if stack[ancestor].isHTML(.template) { break }
            if stack[ancestor].isHTML(.table) { return .inSelectInTable }
            ancestor -= 1
        }
        return .inSelect
    }

    // MARK: Insertion

    private func isTableStructure(_ node: HTMLNode) -> Bool {
        guard node.namespace == .html else { return false }
        switch node.tag {
        case .table, .tbody, .tfoot, .thead, .tr: return true
        default: return false
        }
    }

    /// The appropriate place for inserting a node (WHATWG HTML §13.2.6.1).
    func insertionLocation(overrideTarget: HTMLNode? = nil) -> (parent: HTMLNode, before: HTMLNode?) {
        let target = overrideTarget ?? currentNode
        if fosterParenting, isTableStructure(target) {
            var index = stack.count - 1
            while index >= 0 {
                let node = stack[index]
                if node.isHTML(.template), let content = node.templateContent { return (content, nil) }
                if node.isHTML(.table) {
                    if let parent = node.parent { return (parent, node) }
                    return (stack[index - 1], nil)
                }
                index -= 1
            }
            return (stack[0], nil)
        }
        if target.tag == .template, target.namespace == .html, let content = target.templateContent {
            return (content, nil)
        }
        return (target, nil)
    }

    /// The open element depth beyond which new elements attach to the grandparent, so that the
    /// tree stays shallow. WebKit and Blink use the same limit. It keeps recursive walks and
    /// node deallocation from overflowing the stack on a hostile document.
    private static let maximumDepth = 512

    func insert(_ node: HTMLNode, at location: (parent: HTMLNode, before: HTMLNode?)) {
        if let before = location.before {
            location.parent.insertChild(node, before: before)
        } else if stack.count > Self.maximumDepth, node.isElement, let grandparent = location.parent.parent {
            grandparent.appendNew(node)
        } else {
            location.parent.appendNew(node)
        }
    }

    func insertComment(_ data: String, in target: HTMLNode? = nil) {
        insert(HTMLNode(kind: .comment, data: data), at: insertionLocation(overrideTarget: target))
    }

    func insertText(_ text: Substring) {
        let location = insertionLocation()
        let parent = location.parent
        if case .document = parent.kind { return }
        if let before = location.before {
            if let index = parent.indexOfChild(before), index > 0,
               case .text = parent.children[index - 1].kind {
                parent.children[index - 1].data.append(contentsOf: text)
                return
            }
            parent.insertChild(HTMLNode(kind: .text, data: String(text)), before: before)
        } else if let last = parent.children.last, case .text = last.kind {
            last.data.append(contentsOf: text)
        } else {
            parent.appendNew(HTMLNode(kind: .text, data: String(text)))
        }
    }

    static func htmlAttributes(_ attributes: [HTMLTokenAttribute]) -> [HTMLAttribute] {
        attributes.map { HTMLAttribute(name: $0.name, value: $0.value) }
    }

    func createElement(_ start: HTMLStartTag) -> HTMLNode {
        HTMLNode(
            kind: .element, localName: start.name, tag: start.tag,
            attributes: Self.htmlAttributes(start.attributes)
        )
    }

    /// Inserts an HTML element for the token and pushes it onto the stack.
    @discardableResult
    func insertHTMLElement(_ start: HTMLStartTag) -> HTMLNode {
        let element = createElement(start)
        insert(element, at: insertionLocation())
        stack.append(element)
        if start.tag == .selectedcontent { selectedContents.append(element) }
        return element
    }

    /// Inserts an HTML element for the token and pops it at once (a void element).
    func insertVoidElement(_ start: HTMLStartTag) {
        insert(createElement(start), at: insertionLocation())
    }

    func insertSyntheticElement(_ tag: HTMLTag) {
        insertHTMLElement(HTMLStartTag(tag: tag, name: tag.name, attributes: [], selfClosing: false))
    }

    func insertHTMLRoot() {
        let root = HTMLNode(kind: .element, localName: "html", tag: .html)
        document.appendNew(root)
        stack.append(root)
    }

    func insertHeadElement() {
        headElement = insertHTMLElement(HTMLStartTag(tag: .head, name: "head", attributes: [], selfClosing: false))
    }

    /// Inserts the `body` element the "after head" mode creates. It resets the frameset-ok flag
    /// that a `template` in the head may have cleared.
    func insertBodyElement() {
        insertSyntheticElement(.body)
        framesetOK = true
    }
}
