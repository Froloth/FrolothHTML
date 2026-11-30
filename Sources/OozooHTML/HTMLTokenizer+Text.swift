import Foundation

// The states that produce character data: data, RCDATA, RAWTEXT, PLAINTEXT, script data, CDATA.

extension HTMLTokenizer {
    /// Data, RCDATA, RAWTEXT, script data, and PLAINTEXT states.
    mutating func textState() {
        let current = state
        let hasReferences = current == .data || current == .rcdata
        let stopsAtLess = current != .plaintext
        let char = scanText(hasReferences ? ASCII.amp : ASCII.nul, stopsAtLess ? ASCII.less : ASCII.nul, ASCII.nul)
        switch char {
        case ASCII.eof: finish()
        case ASCII.amp: appendReference(inAttribute: false)
        case ASCII.less:
            switch current {
            case .data: state = .tagOpen
            case .rcdata: state = .rcdataLessThan
            case .rawtext: state = .rawtextLessThan
            default: state = .scriptDataLessThan
            }
        default: appendText(char, replacingNul: current != .data)
        }
    }

    /// Appends the character a reference after `&` stands for, or the `&` itself.
    mutating func appendReference(inAttribute: Bool) {
        if let decoded = decodeCharacterReference(inAttribute: inAttribute) {
            text.append(contentsOf: decoded.utf8)
        } else {
            text.append(UInt8(ASCII.amp))
        }
    }

    /// RCDATA and RAWTEXT less-than sign states.
    mutating func lessThanState(text textState: State, endTagOpen: State) {
        if next() == ASCII.slash {
            tagStart = pos - 2
            state = endTagOpen
        } else {
            appendText(ASCII.less)
            reconsume(textState)
        }
    }

    /// The end tag open states of RCDATA, RAWTEXT, and the script data states.
    mutating func endTagOpenState(text textState: State, name: State) {
        if ASCII.isAlpha(next()) {
            beginTag(isEnd: true)
            reconsume(name)
        } else {
            text.append(contentsOf: "</".utf8)
            reconsume(textState)
        }
    }

    /// The end tag name states of RCDATA, RAWTEXT, and the script data states.
    mutating func endTagNameState(text textState: State) {
        let char = next()
        let appropriate = tagName == lastStartTag
        if appropriate && (ASCII.isWhitespace(char) || char == ASCII.slash || char == ASCII.greater) {
            switch char {
            case ASCII.slash: state = .selfClosingStartTag
            case ASCII.greater:
                state = .data
                emitTag()
            default: state = .beforeAttributeName
            }
        } else if ASCII.isAlpha(char) {
            tagName.append(ASCII.lowered(char))
        } else {
            pos -= 1
            text.append(contentsOf: bytes[tagStart..<pos])
            state = textState
        }
    }

    mutating func scriptDataLessThanState() {
        switch next() {
        case ASCII.slash:
            tagStart = pos - 2
            state = .scriptDataEndTagOpen
        case ASCII.bang:
            text.append(contentsOf: "<!".utf8)
            state = .scriptDataEscapeStart
        default:
            appendText(ASCII.less)
            reconsume(.scriptData)
        }
    }

    mutating func scriptDataEscapeStartState() {
        if next() == ASCII.dash {
            appendText(ASCII.dash)
            state = .scriptDataEscapeStartDash
        } else {
            reconsume(.scriptData)
        }
    }

    mutating func scriptDataEscapeStartDashState() {
        if next() == ASCII.dash {
            appendText(ASCII.dash)
            state = .scriptDataEscapedDashDash
        } else {
            reconsume(.scriptData)
        }
    }

    mutating func scriptDataEscapedState() {
        switch scanText(ASCII.dash, ASCII.less, ASCII.nul) {
        case ASCII.eof: finish()
        case ASCII.dash:
            appendText(ASCII.dash)
            state = .scriptDataEscapedDash
        case ASCII.less: state = .scriptDataEscapedLessThan
        default: appendText(ASCII.nul, replacingNul: true)
        }
    }

    mutating func scriptDataEscapedDashState() {
        let char = next()
        switch char {
        case ASCII.eof: finish()
        case ASCII.dash:
            appendText(char)
            state = .scriptDataEscapedDashDash
        case ASCII.less: state = .scriptDataEscapedLessThan
        default:
            appendText(char, replacingNul: true)
            state = .scriptDataEscaped
        }
    }

    mutating func scriptDataEscapedDashDashState() {
        let char = next()
        switch char {
        case ASCII.eof: finish()
        case ASCII.dash: appendText(char)
        case ASCII.less: state = .scriptDataEscapedLessThan
        case ASCII.greater:
            appendText(char)
            state = .scriptData
        default:
            appendText(char, replacingNul: true)
            state = .scriptDataEscaped
        }
    }

    mutating func scriptDataEscapedLessThanState() {
        let char = next()
        if char == ASCII.slash {
            tagStart = pos - 2
            state = .scriptDataEscapedEndTagOpen
        } else if ASCII.isAlpha(char) {
            temp.removeAll(keepingCapacity: true)
            appendText(ASCII.less)
            reconsume(.scriptDataDoubleEscapeStart)
        } else {
            appendText(ASCII.less)
            reconsume(.scriptDataEscaped)
        }
    }

    /// The double escape start and end states differ only in the state they switch to.
    private mutating func doubleEscapeState(whenScript: State, otherwise: State, fallback: State) {
        let char = next()
        if ASCII.isWhitespace(char) || char == ASCII.slash || char == ASCII.greater {
            state = temp.elementsEqual("script".utf8) ? whenScript : otherwise
            appendText(char)
        } else if ASCII.isAlpha(char) {
            temp.append(ASCII.lowered(char))
            appendText(char)
        } else {
            reconsume(fallback)
        }
    }

    mutating func scriptDataDoubleEscapeStartState() {
        doubleEscapeState(whenScript: .scriptDataDoubleEscaped, otherwise: .scriptDataEscaped,
                          fallback: .scriptDataEscaped)
    }

    mutating func scriptDataDoubleEscapeEndState() {
        doubleEscapeState(whenScript: .scriptDataEscaped, otherwise: .scriptDataDoubleEscaped,
                          fallback: .scriptDataDoubleEscaped)
    }

    mutating func scriptDataDoubleEscapedState() {
        let char = scanText(ASCII.dash, ASCII.less, ASCII.nul)
        switch char {
        case ASCII.eof: finish()
        case ASCII.dash:
            appendText(char)
            state = .scriptDataDoubleEscapedDash
        case ASCII.less:
            appendText(char)
            state = .scriptDataDoubleEscapedLessThan
        default: appendText(ASCII.nul, replacingNul: true)
        }
    }

    mutating func scriptDataDoubleEscapedDashState() {
        let char = next()
        switch char {
        case ASCII.eof: finish()
        case ASCII.dash:
            appendText(char)
            state = .scriptDataDoubleEscapedDashDash
        case ASCII.less:
            appendText(char)
            state = .scriptDataDoubleEscapedLessThan
        default:
            appendText(char, replacingNul: true)
            state = .scriptDataDoubleEscaped
        }
    }

    mutating func scriptDataDoubleEscapedDashDashState() {
        let char = next()
        switch char {
        case ASCII.eof: finish()
        case ASCII.dash: appendText(char)
        case ASCII.less:
            appendText(char)
            state = .scriptDataDoubleEscapedLessThan
        case ASCII.greater:
            appendText(char)
            state = .scriptData
        default:
            appendText(char, replacingNul: true)
            state = .scriptDataDoubleEscaped
        }
    }

    mutating func scriptDataDoubleEscapedLessThanState() {
        if next() == ASCII.slash {
            temp.removeAll(keepingCapacity: true)
            appendText(ASCII.slash)
            state = .scriptDataDoubleEscapeEnd
        } else {
            reconsume(.scriptDataDoubleEscaped)
        }
    }

    /// CDATA section, CDATA section bracket, and CDATA section end states.
    mutating func cdataState() {
        switch state {
        case .cdataSectionBracket:
            if next() == ASCII.rBracket {
                state = .cdataSectionEnd
            } else {
                appendText(ASCII.rBracket)
                reconsume(.cdataSection)
            }
        case .cdataSectionEnd:
            let char = next()
            if char == ASCII.rBracket {
                appendText(char)
            } else if char == ASCII.greater {
                state = .data
            } else {
                text.append(contentsOf: "]]".utf8)
                reconsume(.cdataSection)
            }
        default:
            switch scanText(ASCII.rBracket, ASCII.rBracket, ASCII.rBracket) {
            case ASCII.eof: finish()
            default: state = .cdataSectionBracket
            }
        }
    }
}
