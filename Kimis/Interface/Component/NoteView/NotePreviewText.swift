import UIKit

extension NSAttributedString {
    /// Returns the actual preview payload and its height, so drawing never has to infer truncation.
    func notePreview(usingWidth width: CGFloat, lineLimit: Int, ellipsisColor: UIColor) -> (text: NSAttributedString, height: CGFloat) {
        let blanks = CharacterSet.whitespacesAndNewlines
        guard width > 0, !string.trimmingCharacters(in: blanks).isEmpty else { return (self, 0) }

        let storage = NSTextStorage(attributedString: self)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: .infinity))
        container.maximumNumberOfLines = lineLimit
        container.lineFragmentPadding = 0
        container.lineBreakMode = .byWordWrapping
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)

        func laidOutEnd() -> Int {
            manager.characterRange(forGlyphRange: manager.glyphRange(for: container), actualGlyphRange: nil).upperBound
        }

        let end = laidOutEnd()
        let height = ceil(manager.usedRect(for: container).height)
        let source = string as NSString
        let omitted = source.rangeOfCharacter(from: blanks.inverted, options: [], range: NSRange(location: end, length: length - end))
        guard omitted.location != NSNotFound else { return (self, height) }

        // Work backwards from the line cap. A hard break, blank line, or full-width
        // image cannot host an inline marker; use the preceding drawable line instead.
        let invisible = blanks.union(.controlCharacters)
        var block: NSRange?
        func truncating(_ text: NSAttributedString, at end: Int) -> (NSAttributedString, CGFloat)? {
            let source = text.string as NSString
            var cut = end
            while cut > 0 {
                let last = source.rangeOfComposedCharacterSequence(at: cut - 1)
                cut = last.location
                if text.attribute(.attachment, at: cut, effectiveRange: nil) is NoteInlineImageAttachment {
                    block = last
                    continue
                }
                let cluster = source.substring(with: last)
                guard cluster != "…", !cluster.trimmingCharacters(in: invisible).isEmpty else { continue }

                var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: ellipsisColor]
                attributes[.font] = text.attribute(.font, at: cut, effectiveRange: nil)
                attributes[.paragraphStyle] = text.attribute(.paragraphStyle, at: cut, effectiveRange: nil)
                let prefix = NSMutableAttributedString(attributedString: text.attributedSubstring(from: NSRange(location: 0, length: last.upperBound)))
                prefix.append(NSAttributedString(string: "…", attributes: attributes))
                storage.setAttributedString(prefix)

                guard laidOutEnd() == prefix.length else { continue }
                let marker = manager.glyphIndexForCharacter(at: last.upperBound)
                var line = NSRange()
                _ = manager.lineFragmentRect(forGlyphAt: marker, effectiveRange: &line)
                let previous = manager.glyphIndexForCharacter(at: cut)
                let markerBounds = manager.boundingRect(forGlyphRange: NSRange(location: marker, length: 1), in: container)
                guard NSLocationInRange(previous, line),
                      !NSLocationInRange(marker, manager.truncatedGlyphRange(inLineFragmentForGlyphAt: marker)),
                      !markerBounds.isEmpty, markerBounds.minX >= 0, markerBounds.maxX <= width
                else { continue }
                return (prefix, ceil(manager.usedRect(for: container).height))
            }
            return nil
        }

        if let preview = truncating(self, at: end) { return preview }

        // If blank lines consumed the entire cap (possibly after a block image),
        // make room for a fragment of the first hidden text rather than a bare marker.
        let compact = NSMutableAttributedString()
        if let block {
            compact.append(attributedSubstring(from: block))
            compact.append(NSAttributedString(string: "\n", attributes: attributes(at: block.location + block.length, effectiveRange: nil)))
        }
        compact.append(attributedSubstring(from: NSRange(location: omitted.location, length: length - omitted.location)))
        storage.setAttributedString(compact)
        return truncating(compact, at: laidOutEnd()) ?? (self, height)
    }
}
