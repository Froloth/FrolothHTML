import Foundation

// The template, select, after body, and frameset insertion modes.
extension HTMLTreeBuilder {
    // MARK: Template

    private func switchTemplateMode(to newMode: HTMLInsertionMode, then start: HTMLStartTag) {
        templateModes.removeLast()
        templateModes.append(newMode)
        mode = newMode
        processStart(start)
    }

    func templateStart(_ start: HTMLStartTag) {
        switch start.tag {
        case .base, .basefont, .bgsound, .link, .meta, .noframes, .script, .style, .template, .title:
            inHeadStart(start)
        case .caption, .colgroup, .tbody, .tfoot, .thead: switchTemplateMode(to: .inTable, then: start)
        case .col: switchTemplateMode(to: .inColumnGroup, then: start)
        case .tr: switchTemplateMode(to: .inTableBody, then: start)
        case .td, .th: switchTemplateMode(to: .inRow, then: start)
        default: switchTemplateMode(to: .inBody, then: start)
        }
    }

    func templateEnd(_ end: HTMLEndTag) {
        if end.tag == .template { inHeadEnd(end) }
    }

    func templateEOF() {
        guard stackHas(.template) else {
            stopped = true
            return
        }
        popUntil(.template)
        clearFormattingToMarker()
        templateModes.removeLast()
        resetInsertionMode()
    }

    // MARK: After body

    func afterBodyStart(_ start: HTMLStartTag) {
        if start.tag == .html {
            bodyStart(start)
        } else {
            mode = .inBody
            processStart(start)
        }
    }

    func afterBodyEnd(_ end: HTMLEndTag) {
        if end.tag == .html {
            if contextElement == nil { mode = .afterAfterBody }
        } else {
            mode = .inBody
            processEnd(end)
        }
    }

    func afterAfterBodyStart(_ start: HTMLStartTag) {
        if start.tag == .html {
            bodyStart(start)
        } else {
            mode = .inBody
            processStart(start)
        }
    }

    func afterAfterBodyEnd(_ end: HTMLEndTag) {
        mode = .inBody
        processEnd(end)
    }

    // MARK: Frameset

    func framesetStart(_ start: HTMLStartTag) {
        switch start.tag {
        case .html: bodyStart(start)
        case .frameset: insertHTMLElement(start)
        case .frame: insertVoidElement(start)
        case .noframes: inHeadStart(start)
        default: break
        }
    }

    func afterFramesetStart(_ start: HTMLStartTag) {
        switch start.tag {
        case .html: bodyStart(start)
        case .noframes: inHeadStart(start)
        default: break
        }
    }

    func afterAfterFramesetStart(_ start: HTMLStartTag) {
        afterFramesetStart(start)
    }

    func framesetEnd(_ end: HTMLEndTag) {
        switch mode {
        case .inFrameset:
            guard end.tag == .frameset, stack.count > 1 else { return }
            stack.removeLast()
            if contextElement == nil, !currentNode.isHTML(.frameset) { mode = .afterFrameset }
        case .afterFrameset:
            if end.tag == .html { mode = .afterAfterFrameset }
        default: break
        }
    }

    // MARK: Select

    private func closeSelect() -> Bool {
        guard has(.select) else { return false }
        popUntil(.select)
        resetInsertionMode()
        return true
    }

    // swiftlint:disable:next cyclomatic_complexity
    func selectStart(_ start: HTMLStartTag) {
        switch start.tag {
        case .html: bodyStart(start)
        case .option:
            if currentNode.isHTML(.option) { stack.removeLast() }
            reconstructFormatting()
            insertHTMLElement(start)
        case .optgroup:
            if currentNode.isHTML(.option) { stack.removeLast() }
            if currentNode.isHTML(.optgroup) { stack.removeLast() }
            reconstructFormatting()
            insertHTMLElement(start)
        case .hr:
            if currentNode.isHTML(.option) { stack.removeLast() }
            if currentNode.isHTML(.optgroup) { stack.removeLast() }
            insertVoidElement(start)
        case .select: _ = closeSelect()
        case .input:
            if closeSelect() { processStart(start) }
        case .script, .template: inHeadStart(start)
        default: bodyStart(start)
        }
    }

    func selectEnd(_ end: HTMLEndTag) {
        switch end.tag {
        case .optgroup:
            if currentNode.isHTML(.option), stack.count > 1, stack[stack.count - 2].isHTML(.optgroup) {
                stack.removeLast()
            }
            if currentNode.isHTML(.optgroup) { stack.removeLast() }
        case .option:
            if currentNode.isHTML(.option) { stack.removeLast() }
        case .select: _ = closeSelect()
        case .template: inHeadEnd(end)
        default: bodyEnd(end)
        }
    }

    func selectInTableStart(_ start: HTMLStartTag) {
        switch start.tag {
        case .caption, .table, .tbody, .tfoot, .thead, .tr, .td, .th:
            if closeSelect() { processStart(start) }
        default: selectStart(start)
        }
    }

    func selectInTableEnd(_ end: HTMLEndTag) {
        switch end.tag {
        case .caption, .table, .tbody, .tfoot, .thead, .tr, .td, .th:
            guard has(end.tag, in: .table), closeSelect() else { return }
            processEnd(end)
        default: selectEnd(end)
        }
    }

    // MARK: Selected content

    /// Copies the children of the selected `option` into the `selectedcontent` element of its `select`.
    static func fillSelectedContent(_ content: HTMLNode) {
        var ancestor = content.parent
        while let node = ancestor, !node.isHTML(.select) { ancestor = node.parent }
        guard let select = ancestor, select.attribute("multiple") == nil else { return }
        let options = select.descendants.filter { $0.isHTML(.option) }
        guard let option = options.last(where: { $0.attribute("selected") != nil }) ?? options.first else { return }
        content.children = []
        for child in option.children { content.appendNew(deepCopy(child)) }
    }

    private static func deepCopy(_ node: HTMLNode) -> HTMLNode {
        let copy = HTMLNode(
            kind: node.kind, namespace: node.namespace, localName: node.localName, tag: node.tag,
            attributes: node.attributes, data: node.data
        )
        for child in node.children { copy.appendNew(deepCopy(child)) }
        return copy
    }
}
