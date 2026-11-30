import Foundation

// The "in body" insertion mode (WHATWG HTML §13.2.6.4.7).
extension HTMLTreeBuilder {
    func bodyCharacters(_ text: Substring) {
        var hasNul = false
        var hasNonSpace = false
        for byte in text.utf8 {
            if byte == 0 {
                hasNul = true
            } else if byte != 0x20 && byte != 0x0A && byte != 0x09 && byte != 0x0C {
                hasNonSpace = true
            }
        }
        var content = text
        if hasNul { content = Substring(text.filter { $0 != "\u{0}" }) }
        if content.isEmpty { return }
        reconstructFormatting()
        insertText(content)
        if hasNonSpace { framesetOK = false }
    }

    static func isHidden(_ start: HTMLStartTag) -> Bool {
        start.attribute("type")?.lowercased() == "hidden"
    }

    func addMissingAttributes(to node: HTMLNode, from start: HTMLStartTag) {
        for attribute in start.attributes {
            let present = node.attributes.contains { $0.namespace == nil && $0.name == attribute.name }
            if !present { node.attributes.append(HTMLAttribute(name: attribute.name, value: attribute.value)) }
        }
    }

    // MARK: Start tags

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    func bodyStart(_ start: HTMLStartTag) {
        switch start.tag {
        case .html:
            if !stackHas(.template) { addMissingAttributes(to: stack[0], from: start) }
        case .base, .basefont, .bgsound, .link, .meta, .noframes, .script, .style, .template, .title:
            inHeadStart(start)
        case .body:
            if stack.count > 1, stack[1].isHTML(.body), !stackHas(.template) {
                framesetOK = false
                addMissingAttributes(to: stack[1], from: start)
            }
        case .frameset:
            guard stack.count > 1, stack[1].isHTML(.body), framesetOK else { return }
            stack[1].detach()
            stack.removeSubrange(1...)
            insertHTMLElement(start)
            mode = .inFrameset
        case .address, .article, .aside, .blockquote, .center, .details, .dialog, .dir, .div, .dl, .fieldset,
             .figcaption, .figure, .footer, .header, .hgroup, .main, .menu, .nav, .ol, .p, .search, .section,
             .summary, .ul:
            closePIfInButtonScope()
            insertHTMLElement(start)
        case .h1, .h2, .h3, .h4, .h5, .h6:
            closePIfInButtonScope()
            if let node = stack.last, node.namespace == .html, node.tag.isHeading { stack.removeLast() }
            insertHTMLElement(start)
        case .pre, .listing:
            closePIfInButtonScope()
            insertHTMLElement(start)
            skipNewline = true
            framesetOK = false
        case .form:
            if formElement != nil, templateModes.isEmpty { return }
            closePIfInButtonScope()
            let form = insertHTMLElement(start)
            if templateModes.isEmpty { formElement = form }
        case .li: startListItem(start)
        case .dd, .dt: startDefinition(start)
        case .plaintext:
            closePIfInButtonScope()
            insertHTMLElement(start)
            tokenizer.state = .plaintext
        case .button:
            if has(.button) {
                generateImpliedEndTags()
                popUntil(.button)
            }
            reconstructFormatting()
            insertHTMLElement(start)
            framesetOK = false
        case .a: startAnchor(start)
        case .b, .big, .code, .em, .font, .i, .s, .small, .strike, .strong, .tt, .u:
            reconstructFormatting()
            pushFormatting(insertHTMLElement(start))
        case .nobr:
            reconstructFormatting()
            if has(.nobr) {
                if !runAdoptionAgency(.nobr) { anyOtherEnd(HTMLEndTag(tag: .nobr, name: "nobr")) }
                reconstructFormatting()
            }
            pushFormatting(insertHTMLElement(start))
        case .applet, .marquee, .object:
            reconstructFormatting()
            insertHTMLElement(start)
            pushMarker()
            framesetOK = false
        case .table:
            if quirks != .quirks { closePIfInButtonScope() }
            insertHTMLElement(start)
            framesetOK = false
            mode = .inTable
        default: bodyStartOther(start)
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func bodyStartOther(_ start: HTMLStartTag) {
        switch start.tag {
        case .area, .br, .embed, .img, .keygen, .wbr:
            reconstructFormatting()
            insertVoidElement(start)
            framesetOK = false
        case .input:
            reconstructFormatting()
            insertVoidElement(start)
            if !Self.isHidden(start) { framesetOK = false }
        case .param, .source, .track: insertVoidElement(start)
        case .hr:
            closePIfInButtonScope()
            insertVoidElement(start)
            framesetOK = false
        case .image:
            bodyStart(HTMLStartTag(
                tag: .img, name: "img", attributes: start.attributes, selfClosing: start.selfClosing
            ))
        case .textarea:
            insertHTMLElement(start)
            skipNewline = true
            tokenizer.state = .rcdata
            originalMode = mode
            framesetOK = false
            mode = .text
        case .xmp:
            closePIfInButtonScope()
            reconstructFormatting()
            framesetOK = false
            parseTextElement(start, state: .rawtext)
        case .iframe:
            framesetOK = false
            parseTextElement(start, state: .rawtext)
        case .noembed: parseTextElement(start, state: .rawtext)
        case .noscript where scripting: parseTextElement(start, state: .rawtext)
        case .select: startSelect(start)
        case .optgroup, .option:
            if let node = stack.last, node.isHTML(.option) { stack.removeLast() }
            reconstructFormatting()
            insertHTMLElement(start)
        case .rb, .rtc:
            if has(.ruby) { generateImpliedEndTags() }
            insertHTMLElement(start)
        case .rp, .rt:
            if has(.ruby) { generateImpliedEndTags(except: .rtc) }
            insertHTMLElement(start)
        case .math, .svg: startForeignRoot(start)
        case .caption, .col, .colgroup, .frame, .head, .tbody, .td, .tfoot, .th, .thead, .tr: break
        default: insertOrdinary(start)
        }
    }

    private func insertOrdinary(_ start: HTMLStartTag) {
        reconstructFormatting()
        insertHTMLElement(start)
    }

    private func startListItem(_ start: HTMLStartTag) {
        framesetOK = false
        var index = stackHas(.li) ? stack.count - 1 : -1
        while index >= 0 {
            let node = stack[index]
            if node.isHTML(.li) {
                generateImpliedEndTags(except: .li)
                popUntil(.li)
                break
            }
            if isSpecial(node), !(node.isHTML(.address) || node.isHTML(.div) || node.isHTML(.p)) { break }
            index -= 1
        }
        closePIfInButtonScope()
        insertHTMLElement(start)
    }

    private func startDefinition(_ start: HTMLStartTag) {
        framesetOK = false
        var index = stackHas(.dd) || stackHas(.dt) ? stack.count - 1 : -1
        while index >= 0 {
            let node = stack[index]
            if node.isHTML(.dd) || node.isHTML(.dt) {
                generateImpliedEndTags(except: node.tag)
                popUntil(node.tag)
                break
            }
            if isSpecial(node), !(node.isHTML(.address) || node.isHTML(.div) || node.isHTML(.p)) { break }
            index -= 1
        }
        closePIfInButtonScope()
        insertHTMLElement(start)
    }

    private func startAnchor(_ start: HTMLStartTag) {
        var index = formatting.count - 1
        while index >= 0, let entry = formatting[index] {
            if entry.tag == .a {
                if !runAdoptionAgency(.a) { anyOtherEnd(HTMLEndTag(tag: .a, name: "a")) }
                if let found = formattingIndex(of: entry) { formatting.remove(at: found) }
                if let found = stackIndex(of: entry) { stack.remove(at: found) }
                break
            }
            index -= 1
        }
        reconstructFormatting()
        pushFormatting(insertHTMLElement(start))
    }

    func startSelect(_ start: HTMLStartTag) {
        reconstructFormatting()
        insertHTMLElement(start)
        framesetOK = false
        switch mode {
        case .inTable, .inCaption, .inTableBody, .inRow, .inCell: mode = .inSelectInTable
        default: mode = .inSelect
        }
    }

    // MARK: End tags

    // swiftlint:disable:next cyclomatic_complexity
    func bodyEnd(_ end: HTMLEndTag) {
        switch end.tag {
        case .template: inHeadEnd(end)
        case .body:
            if has(.body) { mode = .afterBody }
        case .html:
            if has(.body) {
                mode = .afterBody
                processEnd(end)
            }
        case .address, .article, .aside, .blockquote, .button, .center, .details, .dialog, .dir, .div, .dl,
             .fieldset, .figcaption, .figure, .footer, .header, .hgroup, .listing, .main, .menu, .nav, .ol, .pre,
             .search, .section, .summary, .ul:
            closeElement(end.tag)
        case .form: endForm()
        case .p:
            if !has(.p, in: .button) { insertSyntheticElement(.p) }
            closePElement()
        case .li:
            guard has(.li, in: .listItem) else { return }
            generateImpliedEndTags(except: .li)
            popUntil(.li)
        case .dd, .dt:
            guard has(end.tag) else { return }
            generateImpliedEndTags(except: end.tag)
            popUntil(end.tag)
        case .h1, .h2, .h3, .h4, .h5, .h6:
            guard hasHeading() else { return }
            generateImpliedEndTags()
            popUntilHeading()
        case .a, .b, .big, .code, .em, .font, .i, .nobr, .s, .small, .strike, .strong, .tt, .u:
            if !runAdoptionAgency(end.tag) { anyOtherEnd(end) }
        case .applet, .marquee, .object:
            guard has(end.tag) else { return }
            generateImpliedEndTags()
            popUntil(end.tag)
            clearFormattingToMarker()
        case .br:
            bodyStart(HTMLStartTag(tag: .br, name: "br", attributes: [], selfClosing: false))
        default: anyOtherEnd(end)
        }
    }

    private func closeElement(_ tag: HTMLTag) {
        guard has(tag) else { return }
        generateImpliedEndTags()
        popUntil(tag)
    }

    private func endForm() {
        if templateModes.isEmpty {
            let node = formElement
            formElement = nil
            guard let node, has(node: node) else { return }
            generateImpliedEndTags()
            if let index = stackIndex(of: node) { stack.remove(at: index) }
        } else {
            guard has(.form) else { return }
            generateImpliedEndTags()
            popUntil(.form)
        }
    }

    /// The steps of "any other end tag" in the "in body" insertion mode.
    func anyOtherEnd(_ end: HTMLEndTag) {
        var index = stack.count - 1
        while index >= 0 {
            let node = stack[index]
            if node.namespace == .html, end.tag == .unknown ? node.localName == end.name : node.tag == end.tag {
                generateImpliedEndTags(except: end.tag)
                stack.removeSubrange(index...)
                return
            }
            if isSpecial(node) { return }
            index -= 1
        }
    }
}
