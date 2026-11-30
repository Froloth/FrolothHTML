import Foundation

// The table insertion modes (WHATWG HTML §13.2.6.4.9 through §13.2.6.4.15).
extension HTMLTreeBuilder {
    func tableCharacters(_ text: Substring) {
        if let node = stack.last, node.namespace == .html {
            switch node.tag {
            case .table, .tbody, .template, .tfoot, .thead, .tr:
                pendingTableText = String(text.filter { $0 != "\u{0}" })
                originalMode = mode
                mode = .inTableText
                return
            default: break
            }
        }
        fosterParenting = true
        bodyCharacters(text)
        fosterParenting = false
    }

    /// Ends the "in table text" mode: the pending characters go into the table or out of it.
    func flushTableText() {
        mode = originalMode
        let text = pendingTableText
        pendingTableText = ""
        guard !text.isEmpty else { return }
        if text.utf8.contains(where: { $0 != 0x20 && $0 != 0x0A && $0 != 0x09 && $0 != 0x0C }) {
            fosterParenting = true
            bodyCharacters(text[...])
            fosterParenting = false
        } else {
            insertText(text[...])
        }
    }

    private func tableAnythingElseStart(_ start: HTMLStartTag) {
        fosterParenting = true
        bodyStart(start)
        fosterParenting = false
    }

    // swiftlint:disable:next cyclomatic_complexity
    func tableStart(_ start: HTMLStartTag) {
        switch start.tag {
        case .caption:
            clearBackToTableContext()
            pushMarker()
            insertHTMLElement(start)
            mode = .inCaption
        case .colgroup:
            clearBackToTableContext()
            insertHTMLElement(start)
            mode = .inColumnGroup
        case .col:
            clearBackToTableContext()
            insertSyntheticElement(.colgroup)
            mode = .inColumnGroup
            processStart(start)
        case .tbody, .tfoot, .thead:
            clearBackToTableContext()
            insertHTMLElement(start)
            mode = .inTableBody
        case .td, .th, .tr:
            clearBackToTableContext()
            insertSyntheticElement(.tbody)
            mode = .inTableBody
            processStart(start)
        case .table:
            guard has(.table, in: .table) else { return }
            popUntil(.table)
            resetInsertionMode()
            processStart(start)
        case .style, .script, .template: inHeadStart(start)
        case .input:
            if Self.isHidden(start) { insertVoidElement(start) } else { tableAnythingElseStart(start) }
        case .form:
            guard formElement == nil else { return }
            let form = insertHTMLElement(start)
            stack.removeLast()
            if templateModes.isEmpty { formElement = form }
        default: tableAnythingElseStart(start)
        }
    }

    func tableEnd(_ end: HTMLEndTag) {
        switch end.tag {
        case .table:
            guard has(.table, in: .table) else { return }
            popUntil(.table)
            resetInsertionMode()
        case .body, .caption, .col, .colgroup, .html, .tbody, .td, .tfoot, .th, .thead, .tr: break
        case .template: inHeadEnd(end)
        default:
            fosterParenting = true
            bodyEnd(end)
            fosterParenting = false
        }
    }

    // MARK: Caption

    private func closeCaption() -> Bool {
        guard has(.caption, in: .table) else { return false }
        generateImpliedEndTags()
        popUntil(.caption)
        clearFormattingToMarker()
        mode = .inTable
        return true
    }

    func captionStart(_ start: HTMLStartTag) {
        switch start.tag {
        case .caption, .col, .colgroup, .tbody, .td, .tfoot, .th, .thead, .tr:
            if closeCaption() { processStart(start) }
        default: bodyStart(start)
        }
    }

    func captionEnd(_ end: HTMLEndTag) {
        switch end.tag {
        case .caption: _ = closeCaption()
        case .table:
            if closeCaption() { processEnd(end) }
        case .body, .col, .colgroup, .html, .tbody, .td, .tfoot, .th, .thead, .tr: break
        default: bodyEnd(end)
        }
    }

    // MARK: Column group

    func columnGroupStart(_ start: HTMLStartTag) {
        switch start.tag {
        case .html: bodyStart(start)
        case .col: insertVoidElement(start)
        case .template: inHeadStart(start)
        default:
            guard currentNode.isHTML(.colgroup) else { return }
            stack.removeLast()
            mode = .inTable
            processStart(start)
        }
    }

    func columnGroupEnd(_ end: HTMLEndTag) {
        switch end.tag {
        case .colgroup:
            guard currentNode.isHTML(.colgroup) else { return }
            stack.removeLast()
            mode = .inTable
        case .col: break
        case .template: inHeadEnd(end)
        default:
            guard currentNode.isHTML(.colgroup) else { return }
            stack.removeLast()
            mode = .inTable
            processEnd(end)
        }
    }

    // MARK: Table body and row

    private var hasTableBodyInTableScope: Bool {
        has(.tbody, in: .table) || has(.thead, in: .table) || has(.tfoot, in: .table)
    }

    func tableBodyStart(_ start: HTMLStartTag) {
        switch start.tag {
        case .tr:
            clearBackToTableBodyContext()
            insertHTMLElement(start)
            mode = .inRow
        case .th, .td:
            clearBackToTableBodyContext()
            insertSyntheticElement(.tr)
            mode = .inRow
            processStart(start)
        case .caption, .col, .colgroup, .tbody, .tfoot, .thead:
            guard hasTableBodyInTableScope else { return }
            clearBackToTableBodyContext()
            stack.removeLast()
            mode = .inTable
            processStart(start)
        default: tableStart(start)
        }
    }

    func tableBodyEnd(_ end: HTMLEndTag) {
        switch end.tag {
        case .tbody, .tfoot, .thead:
            guard has(end.tag, in: .table) else { return }
            clearBackToTableBodyContext()
            stack.removeLast()
            mode = .inTable
        case .table:
            guard hasTableBodyInTableScope else { return }
            clearBackToTableBodyContext()
            stack.removeLast()
            mode = .inTable
            processEnd(end)
        case .body, .caption, .col, .colgroup, .html, .td, .th, .tr: break
        default: tableEnd(end)
        }
    }

    func rowStart(_ start: HTMLStartTag) {
        switch start.tag {
        case .th, .td:
            clearBackToTableRowContext()
            insertHTMLElement(start)
            mode = .inCell
            pushMarker()
        case .caption, .col, .colgroup, .tbody, .tfoot, .thead, .tr:
            guard has(.tr, in: .table) else { return }
            clearBackToTableRowContext()
            stack.removeLast()
            mode = .inTableBody
            processStart(start)
        default: tableStart(start)
        }
    }

    func rowEnd(_ end: HTMLEndTag) {
        switch end.tag {
        case .tr:
            guard has(.tr, in: .table) else { return }
            clearBackToTableRowContext()
            stack.removeLast()
            mode = .inTableBody
        case .table, .tbody, .tfoot, .thead:
            if end.tag != .table { guard has(end.tag, in: .table) else { return } }
            guard has(.tr, in: .table) else { return }
            clearBackToTableRowContext()
            stack.removeLast()
            mode = .inTableBody
            processEnd(end)
        case .body, .caption, .col, .colgroup, .html, .td, .th: break
        default: tableEnd(end)
        }
    }

    // MARK: Cell

    private func closeCell() {
        generateImpliedEndTags()
        while let node = stack.popLast() {
            if node.isHTML(.td) || node.isHTML(.th) { break }
        }
        clearFormattingToMarker()
        mode = .inRow
    }

    func cellStart(_ start: HTMLStartTag) {
        switch start.tag {
        case .caption, .col, .colgroup, .tbody, .td, .tfoot, .th, .thead, .tr:
            guard has(.td, in: .table) || has(.th, in: .table) else { return }
            closeCell()
            processStart(start)
        default: bodyStart(start)
        }
    }

    func cellEnd(_ end: HTMLEndTag) {
        switch end.tag {
        case .td, .th:
            guard has(end.tag, in: .table) else { return }
            generateImpliedEndTags()
            popUntil(end.tag)
            clearFormattingToMarker()
            mode = .inRow
        case .body, .caption, .col, .colgroup, .html: break
        case .table, .tbody, .tfoot, .thead, .tr:
            guard has(end.tag, in: .table) else { return }
            closeCell()
            processEnd(end)
        default: bodyEnd(end)
        }
    }
}
