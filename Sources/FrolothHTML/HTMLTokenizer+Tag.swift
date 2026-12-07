import Foundation

// The tag open, tag name, and attribute states.

extension HTMLTokenizer {
    mutating func beginTag(isEnd: Bool) {
        tagName.removeAll(keepingCapacity: true)
        isEndTag = isEnd
        selfClosing = false
        attributes = []
        hasPendingAttribute = false
    }

    mutating func emitTag() {
        commitAttribute()
        flushText()
        let name = ASCII.string(tagName)
        if isEndTag {
            queue.append(.endTag(name: name))
        } else {
            lastStartTag = tagName
            queue.append(.startTag(name: name, attributes: attributes, selfClosing: selfClosing))
        }
        attributes = []
    }

    /// Starts a new attribute. The previous one, if any, is stored first.
    mutating func startAttribute() {
        commitAttribute()
        attributeName.removeAll(keepingCapacity: true)
        attributeValue.removeAll(keepingCapacity: true)
    }

    /// Fixes the name of the current attribute and finds out whether an earlier one has the same name.
    mutating func finishAttributeName() {
        pendingName = ASCII.string(attributeName)
        dropAttribute = attributes.contains { $0.name == pendingName }
        hasPendingAttribute = true
    }

    mutating func commitAttribute() {
        guard hasPendingAttribute else { return }
        hasPendingAttribute = false
        if !dropAttribute {
            let value = ASCII.string(attributeValue)
            attributes.append(HTMLTokenAttribute(name: pendingName, value: value))
        }
    }

    mutating func tagOpenState() {
        let char = next()
        switch char {
        case ASCII.bang: state = .markupDeclarationOpen
        case ASCII.slash: state = .endTagOpen
        case ASCII.question:
            comment.removeAll(keepingCapacity: true)
            reconsume(.bogusComment)
        case ASCII.eof:
            appendText(ASCII.less)
            finish()
        default:
            if ASCII.isAlpha(char) {
                beginTag(isEnd: false)
                reconsume(.tagName)
            } else {
                appendText(ASCII.less)
                reconsume(.data)
            }
        }
    }

    mutating func endTagOpenState() {
        let char = next()
        switch char {
        case ASCII.greater: state = .data
        case ASCII.eof:
            text.append(contentsOf: "</".utf8)
            finish()
        default:
            if ASCII.isAlpha(char) {
                beginTag(isEnd: true)
                reconsume(.tagName)
            } else {
                comment.removeAll(keepingCapacity: true)
                reconsume(.bogusComment)
            }
        }
    }

    mutating func tagNameState() {
        let char = next()
        switch char {
        case ASCII.tab, ASCII.newline, ASCII.formFeed, ASCII.space: state = .beforeAttributeName
        case ASCII.slash: state = .selfClosingStartTag
        case ASCII.greater:
            state = .data
            emitTag()
        case ASCII.eof: finish()
        case ASCII.nul: tagName.append(contentsOf: ASCII.replacement)
        default: tagName.append(ASCII.lowered(char))
        }
    }

    mutating func beforeAttributeNameState() {
        let char = next()
        switch char {
        case ASCII.tab, ASCII.newline, ASCII.formFeed, ASCII.space: break
        case ASCII.slash, ASCII.greater, ASCII.eof: reconsume(.afterAttributeName)
        case ASCII.equals:
            startAttribute()
            attributeName.append(UInt8(ASCII.equals))
            state = .attributeName
        default:
            startAttribute()
            reconsume(.attributeName)
        }
    }

    mutating func attributeNameState() {
        let char = next()
        switch char {
        case ASCII.tab, ASCII.newline, ASCII.formFeed, ASCII.space, ASCII.slash, ASCII.greater, ASCII.eof:
            finishAttributeName()
            reconsume(.afterAttributeName)
        case ASCII.equals:
            finishAttributeName()
            state = .beforeAttributeValue
        case ASCII.nul: attributeName.append(contentsOf: ASCII.replacement)
        default: attributeName.append(ASCII.lowered(char))
        }
    }

    mutating func afterAttributeNameState() {
        let char = next()
        switch char {
        case ASCII.tab, ASCII.newline, ASCII.formFeed, ASCII.space: break
        case ASCII.slash: state = .selfClosingStartTag
        case ASCII.equals: state = .beforeAttributeValue
        case ASCII.greater:
            state = .data
            emitTag()
        case ASCII.eof: finish()
        default:
            startAttribute()
            reconsume(.attributeName)
        }
    }

    mutating func beforeAttributeValueState() {
        let char = next()
        switch char {
        case ASCII.tab, ASCII.newline, ASCII.formFeed, ASCII.space: break
        case ASCII.quote: state = .attributeValueDoubleQuoted
        case ASCII.apostrophe: state = .attributeValueSingleQuoted
        case ASCII.greater:
            state = .data
            emitTag()
        default: reconsume(.attributeValueUnquoted)
        }
    }

    mutating func quotedAttributeValueState(quote: Int) {
        var value = attributeValue
        attributeValue = []
        let char = scan(into: &value, quote, ASCII.amp, ASCII.nul)
        attributeValue = value
        switch char {
        case quote: state = .afterAttributeValueQuoted
        case ASCII.amp: appendAttributeReference()
        case ASCII.eof: finish()
        default: attributeValue.append(contentsOf: ASCII.replacement)
        }
    }

    mutating func appendAttributeReference() {
        if let decoded = decodeCharacterReference(inAttribute: true) {
            attributeValue.append(contentsOf: decoded.utf8)
        } else {
            attributeValue.append(UInt8(ASCII.amp))
        }
    }

    mutating func unquotedAttributeValueState() {
        let char = next()
        switch char {
        case ASCII.tab, ASCII.newline, ASCII.formFeed, ASCII.space: state = .beforeAttributeName
        case ASCII.amp: appendAttributeReference()
        case ASCII.greater:
            state = .data
            emitTag()
        case ASCII.eof: finish()
        case ASCII.nul: attributeValue.append(contentsOf: ASCII.replacement)
        default: attributeValue.append(UInt8(truncatingIfNeeded: char))
        }
    }

    mutating func afterAttributeValueQuotedState() {
        let char = next()
        switch char {
        case ASCII.tab, ASCII.newline, ASCII.formFeed, ASCII.space: state = .beforeAttributeName
        case ASCII.slash: state = .selfClosingStartTag
        case ASCII.greater:
            state = .data
            emitTag()
        case ASCII.eof: finish()
        default: reconsume(.beforeAttributeName)
        }
    }

    mutating func selfClosingStartTagState() {
        switch next() {
        case ASCII.greater:
            selfClosing = true
            state = .data
            emitTag()
        case ASCII.eof: finish()
        default: reconsume(.beforeAttributeName)
        }
    }
}
