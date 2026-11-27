import MarkdownParser
import MarkdownView
import UIKit

/// Only the expanded note body opts in. An unsupported token sends the whole body
/// through TextParser, so we never split or lose the app's existing interactions.
struct NoteMarkdownBody: Hashable {
    private let blocks: [MarkdownBlockNode]
    private let font: UIFont
    private let color: UIColor
    fileprivate let lineSpacing: CGFloat

    private static let reservedCharacters = CharacterSet(charactersIn: "@#:$[]<>\\&\u{034F}\u{FFFC}")
        .union(.newlines)
        .union(.controlCharacters)

    static func prepare(
        text: String,
        width: CGFloat,
        font: UIFont,
        color: UIColor,
        lineSpacing: CGFloat,
    ) -> (body: Self, height: CGFloat)? {
        // Keep line breaks, social tokens, MFM, HTML, entities, escapes, and
        // all link/image notation on the existing path before invoking cmark.
        guard width.isFinite, width > 0, text.utf8.count <= 4096,
              text.contains("**") || text.contains("~~") || text.contains("`"),
              text.rangeOfCharacter(from: reservedCharacters) == nil
        else { return nil }

        let measure: @MainActor () -> (Self, CGFloat)? = {
            let parsed = MarkdownParser().parse(text)
            guard parsed.mathContext.isEmpty, parsed.document.count == 1,
                  case let .paragraph(content) = parsed.document[0],
                  isSupported(content), content.contains(where: { node in
                      if case .text = node { return false }
                      return true
                  })
            else { return nil }

            let body = Self(blocks: parsed.document, font: font, color: color, lineSpacing: lineSpacing)
            let view = NoteMarkdownBodyView()
            body.display(in: view)
            let height = ceil(view.boundingSize(for: width).height)
            guard height.isFinite, height > 0 else { return nil }
            return (body, height)
        }

        // This only runs for the one expanded detail row. Its initial snapshot
        // is rendered on a worker scheduled asynchronously by NoteTableView;
        // visible-row refreshes can also render directly on the main thread.
        if Thread.isMainThread { return MainActor.assumeIsolated(measure) }
        return DispatchQueue.main.sync(execute: measure)
    }

    private static func isSupported(_ nodes: [MarkdownInlineNode]) -> Bool {
        nodes.allSatisfy { node in
            switch node {
            case .text, .code:
                true
            case let .strong(children), let .strikethrough(children):
                isSupported(children)
            default:
                // This also rejects GFM bare autolinks (e.g. www.example.com).
                false
            }
        }
    }

    @MainActor
    func display(in view: NoteMarkdownBodyView) {
        var theme = MarkdownTheme.default
        theme.fonts.body = font
        theme.fonts.bold = .systemFont(ofSize: font.pointSize, weight: .bold)
        theme.fonts.codeInline = .monospacedSystemFont(ofSize: font.pointSize, weight: .regular)
        theme.colors.body = color
        theme.colors.code = color
        theme.spacings.paragraph = 0
        theme.spacings.final = 0
        view.bodyLineSpacing = lineSpacing
        // Render exactly the vetted nodes, never reparse the original note.
        // No links, images, code blocks, or math can reach MarkdownTextView.
        view.setContentImmediately(.init(blocks: blocks, rendered: [:], highlightMaps: [:]), theme: theme)
    }
}

final class NoteMarkdownBodyView: MarkdownTextView {
    fileprivate var bodyLineSpacing: CGFloat = 0

    override func applyDocument(_ document: NSAttributedString, newContextViews: [UIView], animated: Bool) {
        let adjusted = NSMutableAttributedString(attributedString: document)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = bodyLineSpacing
        adjusted.addAttribute(.paragraphStyle, value: paragraph, range: adjusted.full)
        super.applyDocument(adjusted, newContextViews: newContextViews, animated: animated)
        textLabelView.isAccessibilityElement = false
        isAccessibilityElement = adjusted.length > 0
        accessibilityTraits = .staticText
        // Upstream inserts U+FFFC for the blank padding on each side of inline code.
        accessibilityLabel = adjusted.string
            .replacingOccurrences(of: "\u{FFFC}", with: "")
            .trimmingCharacters(in: .newlines)
    }
}
