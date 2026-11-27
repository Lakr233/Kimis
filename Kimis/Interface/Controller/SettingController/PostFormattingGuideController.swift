import MarkdownView
import UIKit

/// Renders only the app-authored guide, never a note, profile, or draft.
final class PostFormattingGuideController: UIViewController {
    static let guideTitle = NSLocalizedString("Post Formatting Guide", comment: "Settings row and title for the posting syntax guide")

    private static let referenceURL = URL(string: "https://misskey-hub.net/en/docs/for-users/features/mfm/")!
    private static let guide = """
    ## Formatting your posts

    Misskey posts use **Misskey Flavored Markdown (MFM)**. Type these examples into a draft to try the syntax:

    - **Bold:** `**important**`
    - ~~Strikethrough~~: `~~old text~~`
    - Inline code: surround `code` with backticks.
    - Link: `[Misskey Hub](https://misskey-hub.net/)`

    ## Mentions, tags, and emoji

    - Mention someone with `@username`, or use `@username@server.example` for a remote account.
    - Add a topic with `#hashtag`.
    - Insert custom emoji with the emoji picker, or type its `:shortcode:`.

    This guide is not a post preview. Some MFM styles and effects look different across Misskey clients.

    [Read the Misskey MFM reference](\(referenceURL.absoluteString))
    """

    private let scrollView = UIScrollView()
    private let markdownView = MarkdownTextView()
    private var markdownHeight: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = Self.guideTitle
        view.backgroundColor = .platformBackground

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        markdownView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        scrollView.addSubview(markdownView)

        let safeArea = view.safeAreaLayoutGuide
        let content = scrollView.contentLayoutGuide
        let frame = scrollView.frameLayoutGuide
        let padding: CGFloat = 20
        let height = markdownView.heightAnchor.constraint(equalToConstant: 1)
        markdownHeight = height
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: safeArea.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor),
            markdownView.topAnchor.constraint(equalTo: content.topAnchor, constant: padding),
            markdownView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: padding),
            markdownView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -padding),
            markdownView.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -padding),
            markdownView.widthAnchor.constraint(equalTo: frame.widthAnchor, constant: -2 * padding),
            height,
        ])

        markdownView.trackedScrollView = scrollView
        markdownView.linkHandler = { payload, _, _ in
            let destination: URL?
            switch payload {
            case let .url(url): destination = url
            case let .string(string): destination = URL(string: string)
            }
            guard destination == Self.referenceURL else { return }
            UIApplication.shared.open(Self.referenceURL)
        }
        markdownView.setMarkdown(Self.guide)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = markdownView.bounds.width
        guard width > 0, let markdownHeight else { return }
        // Measure at the laid-out width so rotation and split view keep the full document scrollable.
        let height = ceil(markdownView.boundingSize(for: width).height)
        if markdownHeight.constant != height {
            markdownHeight.constant = height
        }
    }

    func addDismissButton() {
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .done,
            target: self,
            action: #selector(dismissGuide),
        )
    }

    @objc private func dismissGuide() {
        dismiss(animated: true)
    }
}
