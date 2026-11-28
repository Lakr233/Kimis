//
//  TextView.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/18.
//

import UIKit

// Text layout and off-main measurement both consume the same fixed attachment geometry.
// The attributed payload carries no view or request state and may be shared by multiple rows.
class TextViewAttachment: NSTextAttachment {
    let layoutBounds: CGRect

    init(layoutBounds: CGRect) {
        self.layoutBounds = layoutBounds
        super.init(data: nil, ofType: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func attachmentBounds(
        for _: NSTextContainer?,
        proposedLineFragment _: CGRect,
        glyphPosition _: CGPoint,
        characterIndex _: Int,
    ) -> CGRect {
        layoutBounds
    }

    override func image(forBounds _: CGRect, textContainer _: NSTextContainer?, characterIndex _: Int) -> UIImage? {
        nil // TextKit reserves the space; the text view presents the content.
    }

    @MainActor func makeView() -> UIView {
        fatalError("Missing attachment view")
    }
}

class TextView: UITextView, UITextViewDelegate {
    private struct AttachmentOccurrence: Hashable {
        let characterIndex: Int
        let attachmentID: ObjectIdentifier
    }

    private var attachmentViews: [AttachmentOccurrence: UIView] = [:]

    let allowEdit: Bool
    let allowSelection: Bool
    let allowTapOnLink: Bool

    override var attributedText: NSAttributedString! {
        get { super.attributedText }
        set {
            var text = newValue
            if !allowTapOnLink, let mutable = text?.mutableCopy() as? NSMutableAttributedString {
                mutable.removeAttribute(.link, range: mutable.full)
                text = mutable
            }
            if !attachmentViews.isEmpty {
                attachmentViews = attachmentViews.filter { key, view in
                    if let text, key.characterIndex < text.length,
                       let attachment = text.attribute(.attachment, at: key.characterIndex, effectiveRange: nil) as? TextViewAttachment,
                       ObjectIdentifier(attachment) == key.attachmentID
                    {
                        return true
                    }
                    view.removeFromSuperview()
                    return false
                }
            }
            super.attributedText = text
            setNeedsLayout()
        }
    }

    static func noneInteractive() -> TextView {
        let view = TextView(editable: false, selectable: false, disableLink: true)
        view.isUserInteractionEnabled = false
        return view
    }

    init(editable: Bool = true, selectable: Bool = true, disableLink: Bool = false) {
        allowEdit = editable
        allowSelection = selectable
        allowTapOnLink = !disableLink

        super.init(frame: .zero, textContainer: nil)
        // Opt into TextKit 1 up front, matching the measurement path and the
        // engine previously used for glyph placement and native interaction.
        _ = layoutManager

        delegate = self

        tintColor = .accent

        linkTextAttributes = [:]
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        textContainer.lineFragmentPadding = .zero
        textAlignment = .natural
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineBreakMode = .byTruncatingTail
        isScrollEnabled = false
        clipsToBounds = false

        textDragInteraction?.isEnabled = false

        isEditable = editable
        isSelectable = true
        isScrollEnabled = false
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutAttachmentViews()
    }

    private func layoutAttachmentViews() {
        let manager = layoutManager
        let glyphs = manager.glyphRange(for: textContainer)
        let characters = glyphs.length == 0 ? NSRange(location: 0, length: 0)
            : manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let insets = textContainerInset
        let scale = max(1, window?.screen.scale ?? traitCollection.displayScale)
        var next: [AttachmentOccurrence: UIView] = [:]

        textStorage.enumerateAttribute(.attachment, in: characters, options: .longestEffectiveRangeNotRequired) { value, range, _ in
            guard let attachment = value as? TextViewAttachment else { return }
            for index in range.location ..< range.upperBound {
                let glyph = manager.glyphIndexForCharacter(at: index)
                guard NSLocationInRange(glyph, glyphs),
                      !NSLocationInRange(glyph, manager.truncatedGlyphRange(inLineFragmentForGlyphAt: glyph))
                else { continue }

                let size = manager.attachmentSize(forGlyphAt: glyph)
                guard size.width > 0, size.height > 0 else { continue }
                let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                let position = manager.location(forGlyphAt: glyph)
                let x = line.minX + position.x + insets.left
                let y = line.minY + position.y + insets.top - size.height
                let key = AttachmentOccurrence(characterIndex: index, attachmentID: ObjectIdentifier(attachment))
                let view = attachmentViews.removeValue(forKey: key) ?? attachment.makeView()
                UIView.performWithoutAnimation {
                    view.frame = CGRect(origin: CGPoint(x: (x * scale).rounded() / scale, y: (y * scale).rounded() / scale), size: size)
                    if view.superview !== self { addSubview(view) }
                }
                next[key] = view
            }
        }

        attachmentViews.values.forEach { $0.removeFromSuperview() }
        attachmentViews = next
    }

    @objc func textViewDidChangeSelection(_ textView: UITextView) {
        if !allowSelection { textView.selectedTextRange = nil }
    }

    // purpose: disable selection, allow links
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event) else { return false }

        // respond to edit or selection caret if configured with allow
        if allowEdit || allowSelection { return true }

        // check the touched point is valid to text and text is not empty
        guard attributedText.length > 0,
              let position = closestPosition(to: point)
        else { return false }

        // validate loc in text
        let loc = offset(from: beginningOfDocument, to: position)
        guard loc < attributedText.length, loc >= 0 else { return false }

        // check if contains attr link
        guard attributedText.attribute(.link, at: loc, effectiveRange: nil) != nil
        else { return false }

        // make sure closestPosition isn't return the line breaker
        let glyphRange = layoutManager.glyphRange(for: textContainer)
        var hitOnGlyph = false
        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { _, usedRect, _, _, stop in
            if usedRect.contains(point) {
                hitOnGlyph = true
                stop.pointee = true
            }
        }
        // touched location dose not contain a glyph
        return hitOnGlyph
    }

    func textView(_: UITextView, shouldInteractWith URL: URL, in _: NSRange, interaction _: UITextItemInteraction) -> Bool {
        guard allowTapOnLink else { return false }
        ControllerRouting.pushing(deepLink: URL.absoluteString, referencer: self)
        return false
    }
}

extension UITextView {
    func setSelectionIfPossible(_ selection: NSRange?) {
        defer { delegate?.textViewDidChangeSelection?(self) }
        guard let selection, selectedRange != selection else { return }
        guard selection.location > 0,
              selection.location + selection.length <= attributedText.length
        else {
            print(
                """
                [!] UITextView failed to set selection \(hashValue)
                    location \(selection.location) length \(selection.length)
                    selection end at \(selection.location + selection.length)
                    attr text length \(attributedText.length)
                """,
            )
            return
        }
        selectedRange = selection
    }

    func executeFocusedUpdate(_ executing: (UITextView) -> Void) {
        var selection = selectedRange
        let originLength = attributedText.length
        defer {
            let modifiedLength = attributedText.length
            let lengthFixup = modifiedLength - originLength
            if lengthFixup != 0 { // text length modified!
                print("[*] UITextView attr text length changed \(originLength) -> \(modifiedLength)")
                selection.location += lengthFixup
                selection.length = 0
            }
            setSelectionIfPossible(selection)
        }
        executing(self)
    }
}

class VerticallyCenteredTextView: TextView {
    override var contentSize: CGSize {
        didSet {
            var topCorrection = (bounds.size.height - contentSize.height * zoomScale) / 2.0
            topCorrection = max(0, topCorrection)
            contentInset = UIEdgeInsets(top: topCorrection, left: 0, bottom: 0, right: 0)
        }
    }
}
