//
//  TextParser+Markdown.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/8.
//

import Foundation
import UIKit

extension TextParser {
    func replaceAllAttributeForMarkdownSyntax(with string: NSMutableAttributedString) {
        replaceAttributeForMarkdownLink(with: string)
        replaceAttributeForMarkdownBold(with: string)
        replaceAttributeForMarkdownStrikethrough(with: string)
        replaceAttributeForMarkdownMonospaceMultiline(with: string)
        replaceAttributeForMarkdownMonospaceInline(with: string)
        replaceAttributeForMarkdownQuote(with: string)
    }

    func replaceMarkdownImages(in string: NSMutableAttributedString, usingWidth width: CGFloat, requiresReveal: Bool) {
        guard width.isFinite, width >= 1, string.string.contains("![") else { return }
        let matches = matchWithRegex(withinString: string, matching: .markdownImage)
        guard !matches.isEmpty else { return }
        let code = matchWithRegex(withinString: string, matching: .markdownImageCode).map(\.range)
            + matchWithRegex(withinString: string, matching: .markdownMonospaceMultiLine).map(\.range)
        let text = string.string as NSString
        let linked = markdownImagesInsideLinks(in: text, matches: matches)
        var replacements: [(NSRange, NSAttributedString)] = []
        var inlineImageCount = 0
        for (index, match) in matches.enumerated() {
            guard !linked.contains(index),
                  !code.contains(where: { NSLocationInRange(match.range.location, $0) })
            else { continue }
            var start = match.range.location
            while start > 0, text.character(at: start - 1) == 0x5C { start -= 1 }
            guard (match.range.location - start).isMultiple(of: 2) else { continue }

            let bracketedDestination = match.range(at: 2)
            let destination = text.substring(with: bracketedDestination.location == NSNotFound ? match.range(at: 3) : bracketedDestination)
            guard destination.rangeOfCharacter(from: .controlCharacters) == nil,
                  let url = URL(string: destination), acceptsInlineImageURL(url)
            else { continue }

            let alt = text.substring(with: match.range(at: 1))
                .replacingOccurrences(of: #"\\([[:punct:]])"#, with: "$1", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let replacement: NSAttributedString
            if options.compactPreview, inlineImageCount > 0 {
                // Keep a usable link, even when the Markdown alt text is empty.
                replacement = NSAttributedString(
                    string: alt.isEmpty ? String(localized: "Image") : alt,
                    attributes: [.link: url, .foregroundColor: color.highlight],
                )
            } else {
                let attachment = NoteInlineImageAttachment(url: url, alt: alt, width: floor(width), requiresReveal: requiresReveal)
                replacement = NSAttributedString(attachment: attachment)
                inlineImageCount += 1
            }
            replacements.append((match.range, replacement))
        }
        for (range, replacement) in replacements.reversed() {
            string.replaceCharacters(in: range, with: replacement)
        }
    }

    private func markdownImagesInsideLinks(in text: NSString, matches: [NSTextCheckingResult]) -> IndexSet {
        var linked = IndexSet()
        var openLabels: [Int] = []
        var image = 0
        var cursor = 0
        // Treat each image as one token so its own brackets and URL don't affect the enclosing label.
        while cursor < text.length, image < matches.count || !openLabels.isEmpty {
            if image < matches.count, cursor == matches[image].range.location {
                cursor = matches[image].range.upperBound
                image += 1
                continue
            }
            let next = cursor + 1 < text.length ? text.character(at: cursor + 1) : 0
            switch text.character(at: cursor) {
            case 0x5C where next == 0x5B || next == 0x5D || next == 0x5C: // Escaped bracket or backslash.
                cursor += 1
            case 0x5B: // [
                openLabels.append(image)
            case 0x5D: // ]
                if let firstImage = openLabels.popLast(), firstImage < image, next == 0x28 || next == 0x5B {
                    linked.insert(integersIn: firstImage ..< image)
                }
            default:
                break
            }
            cursor += 1
        }
        return linked
    }

    func placeMarkdownImagesOnOwnLines(in string: NSMutableAttributedString) {
        var ranges: [NSRange] = []
        string.enumerateAttribute(.attachment, in: string.full) { attachment, range, _ in
            if attachment is NoteInlineImageAttachment { ranges.append(range) }
        }
        // Keep the attachment in the original paragraph until MFM recognizes styles that span it.
        // Lay it out on a separate line only after the rest of the body has been parsed.
        for range in ranges.reversed() {
            let text = string.string as NSString
            let before = text.rangeOfCharacter(from: .whitespaces.inverted, options: .backwards, range: NSRange(location: 0, length: range.location))
            let after = text.rangeOfCharacter(from: .whitespaces.inverted, options: [], range: NSRange(location: range.upperBound, length: text.length - range.upperBound))
            let trailingEnd = after.location == NSNotFound ? text.length : after.location
            let leadingStart = before.location == NSNotFound ? 0 : before.upperBound
            let trailingSpace = NSRange(location: range.upperBound, length: trailingEnd - range.upperBound)
            let leadingSpace = NSRange(location: leadingStart, length: range.location - leadingStart)
            let lineBreakBefore = before.location != NSNotFound && text.rangeOfCharacter(from: .newlines, options: [], range: before).location == NSNotFound
            let lineBreakAfter = after.location != NSNotFound && text.rangeOfCharacter(from: .newlines, options: [], range: after).location == NSNotFound
            if trailingSpace.length > 0 || lineBreakAfter {
                string.replaceCharacters(in: trailingSpace, with: NSAttributedString(string: lineBreakAfter ? "\n" : ""))
            }
            if leadingSpace.length > 0 || lineBreakBefore {
                string.replaceCharacters(in: leadingSpace, with: NSAttributedString(string: lineBreakBefore ? "\n" : ""))
            }
        }
        if !ranges.isEmpty { attributeFullFill(string) }
    }

    func replaceAttributeForMarkdownLink(with string: NSMutableAttributedString) {
        enumeratedModifyingWithRegex(withinString: string, matching: .markdownAttachment) { string in
            guard string.string.hasPrefix("["),
                  string.string.contains("]"),
                  string.string.contains("("),
                  string.string.hasSuffix(")")
            else {
                return nil
            }
            var link = string.string.components(separatedBy: "]")
                .last ?? ""
            guard link.hasPrefix("("), link.hasSuffix(")") else { return nil }
            link.removeFirst()
            link.removeLast()
            if link.hasPrefix("<"), link.hasSuffix(">") {
                link.removeFirst()
                link.removeLast()
            }
            guard !link.isEmpty else { return nil }
            guard URL(string: link) != nil else { return nil }
            let attribute: StringAttribute = [
                .foregroundColor: color.highlight,
                .link: link,
            ]
            string.addAttributes(attribute, range: string.full)
            if options.compactPreview {
                let attributes = string.attributes
                var desc = string.string
                desc = desc.components(separatedBy: "]").first ?? ""
                desc = desc.components(separatedBy: "[").last ?? ""
                return NSMutableAttributedString(string: desc, attributes: attributes)
            } else {
                return string
            }
        }
    }

    func replaceAttributeForMarkdownBold(with string: NSMutableAttributedString) {
        enumeratedModifyingWithRegex(withinString: string, matching: .markdownBold) { string in
            let fontSize = (string.attributes[.font] as? UIFont)?.pointSize ?? size.base
            string.addAttributes([
                .font: UIFont.systemFont(ofSize: fontSize, weight: .bold),
            ], range: string.full)
            if string.length > 4, string.string.hasPrefix("**"), string.string.hasSuffix("**") {
                string.deleteCharacters(in: NSRange(location: 0, length: 2))
                string.deleteCharacters(in: NSRange(location: string.length - 2, length: 2))
            }
            return string
        }
    }

    func replaceAttributeForMarkdownStrikethrough(with string: NSMutableAttributedString) {
        enumeratedModifyingWithRegex(withinString: string, matching: .markdownStrikethrough) { string in
            string.addAttributes([
                .strikethroughColor: (string.attributes[.foregroundColor] as? UIColor) ?? UIColor.systemBlackAndWhite,
                .strikethroughStyle: 2,
            ], range: string.full)
            if string.length > 4, string.string.hasPrefix("~~"), string.string.hasSuffix("~~") {
                string.deleteCharacters(in: NSRange(location: 0, length: 2))
                string.deleteCharacters(in: NSRange(location: string.length - 2, length: 2))
            }
            return string
        }
    }

    func replaceAttributeForMarkdownMonospaceInline(with string: NSMutableAttributedString) {
        enumeratedModifyingWithRegex(withinString: string, matching: .markdownMonospaceInline) { string in
            let fontSize = (string.attributes[.font] as? UIFont)?.pointSize ?? size.base
            let fontWeight = (string.attributes[.font] as? UIFont)?.weight ?? weight.base
            string.addAttributes([
                .font: UIFont.monospacedSystemFont(ofSize: fontSize, weight: fontWeight),
            ], range: string.full)
            if string.length >= 2, string.string.hasPrefix("`"), string.string.hasSuffix("`") {
                string.deleteCharacters(in: NSRange(location: 0, length: 1))
                string.deleteCharacters(in: NSRange(location: string.length - 1, length: 1))
            }
            return string
        }
    }

    func replaceAttributeForMarkdownMonospaceMultiline(with string: NSMutableAttributedString) {
        enumeratedModifyingWithRegex(withinString: string, matching: .markdownMonospaceMultiLine) { string in
            let fontSize = (string.attributes[.font] as? UIFont)?.pointSize ?? size.base
            let fontWeight = (string.attributes[.font] as? UIFont)?.weight ?? weight.base
            string.addAttributes([
                .font: UIFont.monospacedSystemFont(ofSize: fontSize, weight: fontWeight),
            ], range: string.full)
            if string.length >= 8, string.string.hasPrefix("```\n"), string.string.hasSuffix("\n```") {
                string.deleteCharacters(in: NSRange(location: 0, length: 4))
                string.deleteCharacters(in: NSRange(location: string.length - 4, length: 4))
            }
            return string
        }
    }

    func replaceAttributeForMarkdownQuote(with string: NSMutableAttributedString) {
        enumeratedModifyingWithRegex(withinString: string, matching: .markdownQuote) { string in
            let fontSize = (string.attributes[.font] as? UIFont)?.pointSize ?? size.base

            let leadingQuote = NSMutableAttributedString(string: "『 ", attributes: string.attributes)
            leadingQuote.addAttributes([
                .font: UIFont.monospacedSystemFont(ofSize: fontSize, weight: .bold),
                .foregroundColor: UIColor.accent,
            ], range: leadingQuote.full)

            let trailingQuote = NSMutableAttributedString(string: " 』", attributes: string.attributes)
            trailingQuote.addAttributes([
                .font: UIFont.monospacedSystemFont(ofSize: fontSize, weight: .bold),
                .foregroundColor: UIColor.accent,
            ], range: leadingQuote.full)

            if string.string.hasPrefix("> ") {
                string.deleteCharacters(in: NSRange(location: 0, length: 2))
            } else if string.string.hasPrefix(">") {
                string.deleteCharacters(in: NSRange(location: 0, length: 1))
            }

            return connect(strings: [leadingQuote, string, trailingQuote], separator: nil)
        }
    }
}
