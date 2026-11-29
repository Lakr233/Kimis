import Combine
import Network
import Source
import UIKit

class SearchController: ViewController {
    private enum Row {
        case shortcut(Shortcut)
        case hit(SearchResults.Kind, SearchHit)
        case action(String, () -> Void)
        case message(String)
        case loading
    }

    private struct Section {
        var title: String? = nil
        var rows: [Row]
    }

    private struct Shortcut {
        let title: String
        let icon: String
        let destination: () -> UIViewController
    }

    struct Snapshot {
        fileprivate let draft: String
        fileprivate let results: SearchResults?
        fileprivate let submitted: SearchResults?
        fileprivate let isSubmitted: Bool
        fileprivate let wasFocused: Bool
    }

    private let searchBar = UISearchBar()
    private let scopeBar = UISegmentedControl()
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let showsBookmarks: Bool
    private let serviceForSource: (Source) -> SearchResultsService
    private var sections: [Section] = []
    private var scopes: [SearchResults.Kind?] = []
    private var results: SearchResults?
    private var submitted: SearchResults?
    private var isSubmitted = false
    private var visible = false
    private var composing = false
    private var restoreFocus = false
    private var debounce: Task<Void, Never>?
    private var spinnerDelay: Task<Void, Never>?
    private var showSpinner = false
    private var jobs: [SearchResults.Kind: (UUID, Task<Void, Never>)] = [:]

    private lazy var shortcuts: [Shortcut] = {
        var entries: [Shortcut] = [
            .init(title: NSLocalizedString("Trending", comment: "Navigation title and section header for trending content"), icon: "number", destination: {
                let controller = HashtagTrendController()
                controller.usesReadableContentWidth = true
                return controller
            }),
            .init(title: NSLocalizedString("Popular Users", comment: "Discover row for popular users"), icon: "person.2", destination: { [showsBookmarks] in
                if showsBookmarks { return SmallUsersListController() }
                return LargeUsersListController()
            }),
        ]
        if showsBookmarks {
            entries.append(.init(title: NSLocalizedString("Favorites", comment: "Discover row and screen title for favorited notes"), icon: "bookmark", destination: { BookmarkController() }))
        }
        return entries
    }()

    init(showsBookmarks: Bool = true, serviceForSource: @escaping (Source) -> SearchResultsService = SearchResultsService.init(source:)) {
        self.showsBookmarks = showsBookmarks
        self.serviceForSource = serviceForSource
        super.init(nibName: nil, bundle: nil)
        title = NSLocalizedString("Search", comment: "Navigation title for the Search screen")
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    deinit {
        debounce?.cancel()
        spinnerDelay?.cancel()
        jobs.values.forEach { $0.1.cancel() }
    }

    override func loadView() {
        let surface = SearchSurface()
        surface.windowChanged = { [weak self] attached in
            guard let self else { return }
            if attached {
                // Also handles the sidebar swapping an already-loaded child into its view.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.viewIfLoaded?.window != nil,
                          (self.navigationController?.topViewController ?? self) === self
                    else { return }
                    self.resumeSearch()
                }
            } else {
                self.suspendSearch()
            }
        }
        view = surface
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.tintColor = .accent
        searchBar.searchBarStyle = .minimal
        searchBar.placeholder = NSLocalizedString("Search notes or users", comment: "Placeholder for the beta search field")
        searchBar.searchTextField.accessibilityLabel = searchBar.placeholder
        searchBar.searchTextField.accessibilityIdentifier = "search.input"
        searchBar.searchTextField.font = .preferredFont(forTextStyle: .body)
        searchBar.searchTextField.adjustsFontForContentSizeCategory = true
        searchBar.searchTextField.textColor = .label
        searchBar.searchTextField.backgroundColor = .secondarySystemFill
        searchBar.returnKeyType = .search
        searchBar.autocapitalizationType = .none
        searchBar.delegate = self
        // EditingChanged also gives marked-input commits a chance to reconcile, even if the text is unchanged.
        searchBar.searchTextField.addTarget(self, action: #selector(editingChanged), for: .editingChanged)

        scopeBar.addTarget(self, action: #selector(scopeChanged), for: .valueChanged)
        scopeBar.accessibilityLabel = NSLocalizedString("Search scope", comment: "Accessibility label for the search filter control")
        scopeBar.accessibilityIdentifier = "search.scope"
        scopeBar.isHidden = true
        let top = UIStackView(arrangedSubviews: [searchBar, scopeBar])
        top.axis = .vertical
        top.spacing = 4
        top.translatesAutoresizingMaskIntoConstraints = false

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .systemBackground
        tableView.accessibilityIdentifier = "search.results"
        tableView.contentInsetAdjustmentBehavior = .never
        tableView.keyboardDismissMode = .interactive
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 64
        tableView.sectionHeaderTopPadding = 8
        tableView.separatorStyle = .none
        tableView.register(SearchResultCell.self, forCellReuseIdentifier: SearchResultCell.reuseIdentifier)
        tableView.dataSource = self
        tableView.delegate = self
        view.addSubview(top)
        view.addSubview(tableView)
        view.keyboardLayoutGuide.followsUndockedKeyboard = false
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            top.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor, constant: 8),
            top.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor, constant: -8),
            searchBar.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            tableView.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 8),
            tableView.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])

        Account.shared.$source.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self, self.source !== Account.shared.source else { return }
            self.stopRequests()
            self.source = Account.shared.source
            self.searchBar.text = nil
            self.submitted = nil
            self.results = nil
            self.isSubmitted = false
            self.searchBar.resignFirstResponder()
            self.render(resetPosition: true)
        }.store(in: &cancellable)
        render(resetPosition: true)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        resumeSearch()
    }

    private func resumeSearch() {
        guard !visible || restoreFocus else { return }
        visible = true
        if restoreFocus {
            restoreFocus = false
            searchBar.becomeFirstResponder()
        }
        render(position: results?.position)
        resumePending()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        suspendSearch()
    }

    func suspendSearch() {
        if visible { rememberPosition() }
        visible = false
        stopRequests()
    }

    func makeSnapshot() -> Snapshot {
        rememberPosition()
        // UIKit owns marked text. Never transfer an uncommitted candidate as a query.
        return Snapshot(
            draft: composing ? (results?.query ?? "") : (searchBar.text ?? ""),
            results: results, submitted: submitted, isSubmitted: isSubmitted,
            wasFocused: searchBar.searchTextField.isFirstResponder,
        )
    }

    func restore(_ snapshot: Snapshot) {
        loadViewIfNeeded()
        stopRequests()
        searchBar.text = snapshot.draft
        results = snapshot.results
        submitted = snapshot.submitted
        isSubmitted = snapshot.isSubmitted
        composing = false
        restoreFocus = snapshot.wasFocused
        visible = false
        render(position: results?.position)
    }

    private var normalizedText: String {
        (searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func rememberPosition() {
        guard results != nil, isViewLoaded else { return }
        results?.position = tableView.contentOffset.y
        if isSubmitted { submitted = results }
    }

    private func stopRequests() {
        debounce?.cancel()
        debounce = nil
        spinnerDelay?.cancel()
        spinnerDelay = nil
        showSpinner = false
        jobs.values.forEach { $0.1.cancel() }
        jobs.removeAll()
    }

    @objc private func editingChanged() {
        if searchBar.searchTextField.markedTextRange != nil {
            guard !composing else { return }
            composing = true
            rememberPosition()
            stopRequests()
            render(resetPosition: true)
            return
        }
        let wasComposing = composing
        composing = false
        let query = normalizedText
        if results?.query == query {
            if wasComposing {
                render(position: results?.position)
                resumePending()
            }
            return
        }
        if results == nil, query.isEmpty {
            if wasComposing { render(resetPosition: true) }
            return
        }
        if !wasComposing { rememberPosition() }
        stopRequests()
        isSubmitted = false
        results = query.isEmpty ? nil : SearchResults(query: query)
        render(resetPosition: true)
        resumePending()
    }

    private func resumePending() {
        guard visible, !composing, let results, !deferRemoteLookup(results) else { return }
        if isSubmitted {
            startInitialPages()
        } else if results.kinds.contains(where: { results[$0].status == .pending }) {
            debounce?.cancel()
            debounce = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
                guard let self, self.searchBar.searchTextField.markedTextRange == nil else { return }
                self.debounce = nil
                self.startInitialPages()
            }
        }
    }

    private func deferRemoteLookup(_ results: SearchResults) -> Bool {
        !isSubmitted && results.handle?.isRemote(from: source?.host.host) == true
    }

    private func startInitialPages() {
        guard let results else { return }
        for kind in results.kinds where results[kind].status == .pending { request(kind) }
    }

    private func submit() {
        guard searchBar.searchTextField.markedTextRange == nil, !normalizedText.isEmpty else { return }
        composing = false
        let query = normalizedText
        let wasSubmitted = isSubmitted
        rememberPosition()
        stopRequests()
        searchBar.text = query
        if !wasSubmitted, submitted?.query == query {
            results = submitted
        } else if results?.query != query {
            results = SearchResults(query: query)
        }
        isSubmitted = true
        submitted = results
        searchBar.resignFirstResponder()
        render(position: results?.position)
        startInitialPages()
        // Continue the already fetched previews without replaying their first page.
        if !wasSubmitted, results?.position == 0, let results {
            for kind in results.kinds where results[kind].status == .ready && results[kind].hasMore {
                request(kind)
            }
        }
    }

    @objc private func cancelEditing() {
        rememberPosition()
        stopRequests()
        composing = false
        isSubmitted = submitted != nil
        results = submitted
        searchBar.text = submitted?.query
        searchBar.resignFirstResponder()
        render(position: results?.position ?? 0)
        resumePending()
    }

    override var keyCommands: [UIKeyCommand]? {
        guard searchBar.searchTextField.isFirstResponder else { return nil }
        return [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(cancelEditing))]
    }

    @objc private func scopeChanged() {
        guard scopes.indices.contains(scopeBar.selectedSegmentIndex) else { return }
        results?.scope = scopes[scopeBar.selectedSegmentIndex]
        render(resetPosition: true)
        rememberPosition()
    }

    private func request(_ kind: SearchResults.Kind) {
        guard visible, !composing, searchBar.searchTextField.markedTextRange == nil,
              let initial = results, initial.query == normalizedText, !deferRemoteLookup(initial),
              let source, source === Account.shared.source, jobs[kind] == nil
        else { return }
        let group = initial[kind]
        let limit = isSubmitted ? 20 : kind.previewLimit
        let requestID = UUID()
        let sourceID = source.id
        let receiptID = source.receiptId
        let host = source.host
        let service = serviceForSource(source)
        jobs[kind] = (requestID, Task { [weak self] in
            guard Account.shared.source?.id == sourceID else { return }
            let next: Result<[SearchHit], Error>
            do {
                try Task.checkCancellation()
                switch kind {
                case .notes:
                    next = .success(try await service.notes(initial.query, limit, group.noteCursor))
                case .users:
                    if let handle = initial.handle {
                        next = .success(try await service.exactUser(handle.username, handle.host))
                    } else {
                        next = .success(try await service.users(initial.query, limit, group.userOffset))
                    }
                }
            } catch { next = .failure(error) }
            guard let self, !Task.isCancelled, self.jobs[kind]?.0 == requestID else { return }
            self.jobs[kind] = nil
            guard self.visible, self.viewIfLoaded?.window != nil,
                  self.searchBar.searchTextField.markedTextRange == nil,
                  self.normalizedText == initial.query, self.results?.query == initial.query,
                  let current = Account.shared.source, current.id == sourceID,
                  current.receiptId == receiptID, current.host == host
            else { return }
            var updated = group
            switch next {
            case let .success(page):
                updated.append(page, kind: kind, limit: limit, exact: initial.handle != nil)
            case let .failure(error):
                updated.status = (error as? SearchRequestError) == .unsupported ? .unsupported : .failed
            }
            self.results?[kind] = updated
            if self.jobs.isEmpty { self.stopSpinner() }
            self.render(position: self.tableView.contentOffset.y)
            self.rememberPosition()
        })
        if spinnerDelay == nil, !showSpinner {
            spinnerDelay = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 180_000_000) } catch { return }
                guard let self, !self.jobs.isEmpty else { return }
                self.spinnerDelay = nil
                self.showSpinner = true
                self.render(position: self.tableView.contentOffset.y)
            }
        }
        if group.status != .pending { render(position: tableView.contentOffset.y) }
    }

    private func stopSpinner() {
        spinnerDelay?.cancel()
        spinnerDelay = nil
        showSpinner = false
    }

    private func render(resetPosition: Bool = false, position: CGFloat? = nil) {
        if composing {
            sections = []
        } else if let results {
            sections = resultSections(results)
        } else {
            sections = [.init(rows: shortcuts.map(Row.shortcut))]
        }
        updateScopes()
        tableView.reloadData()
        if let target = resetPosition ? 0 : position {
            tableView.layoutIfNeeded()
            let maximum = max(0, tableView.contentSize.height - tableView.bounds.height)
            tableView.setContentOffset(CGPoint(x: 0, y: min(max(target, 0), maximum)), animated: false)
        }
    }

    private func updateScopes() {
        let available = results?.kinds.filter { results?[$0].status != .unsupported } ?? []
        let options: [SearchResults.Kind?] = isSubmitted && !composing && available.count > 1
            ? [nil] + available.map(Optional.some) : []
        if let scope = results?.scope, !available.contains(scope) { results?.scope = nil }
        if options != scopes {
            scopes = options
            scopeBar.removeAllSegments()
            for (index, scope) in scopes.enumerated() {
                scopeBar.insertSegment(withTitle: scope?.title ?? NSLocalizedString("All", comment: "Search scope for all results"), at: index, animated: false)
            }
        }
        scopeBar.isHidden = options.isEmpty
        scopeBar.selectedSegmentIndex = options.firstIndex(of: results?.scope) ?? 0
    }

    private func resultSections(_ results: SearchResults) -> [Section] {
        if deferRemoteLookup(results) {
            return [.init(rows: [
                .message(NSLocalizedString("Submit to look up this account.", comment: "Prompt for exact account lookup in search")),
                .action(NSLocalizedString("View all results", comment: "Search action to open the full set of results"), { [weak self] in self?.submit() }),
            ])]
        }
        var content: [Section] = []
        var notices: [Row] = []
        let kinds = results.kinds.filter { !isSubmitted || results.scope == nil || results.scope == $0 }
        let groups = kinds.map { results[$0] }
        if kinds.contains(where: { jobs[$0] != nil }), showSpinner { notices.append(.loading) }
        for kind in kinds {
            let group = results[kind]
            let hits = isSubmitted ? group.hits : Array(group.hits.prefix(kind.previewLimit))
            var rows = hits.map { Row.hit(kind, $0) }
            switch group.status {
            case .unsupported:
                let message: String
                if kind == .notes {
                    message = NSLocalizedString("This server doesn’t support searching for notes.", comment: "Search message for servers without note search")
                } else if results.handle != nil {
                    message = NSLocalizedString("This server doesn’t support exact account lookup.", comment: "Search message for servers without account lookup")
                } else {
                    message = NSLocalizedString("This server doesn’t support searching for users. Try an exact @username or @username@host.", comment: "Search message for servers without user search")
                }
                notices.append(.message(message))
            case .failed where jobs[kind] == nil:
                let failure: [Row] = [
                    .message(kind == .users ? NSLocalizedString("User search failed.", comment: "Error shown when searching for users fails") : NSLocalizedString("Note search failed.", comment: "Error shown when searching for notes fails")),
                    .action(NSLocalizedString("Retry", comment: "Button to retry loading a failed request"), { [weak self] in self?.request(kind) }),
                ]
                if hits.isEmpty { notices += failure } else { rows += failure }
            case .ready where isSubmitted && group.hasMore && jobs[kind] == nil:
                rows.append(.action(NSLocalizedString("Load More", comment: "Footer button to load more Drive files"), { [weak self] in self?.request(kind) }))
            default: break
            }
            if !rows.isEmpty { content.append(Section(title: kind.title, rows: rows)) }
        }
        if groups.contains(where: { $0.status == .ready }),
           groups.allSatisfy({ $0.hits.isEmpty && $0.status == .ready })
        {
            notices.append(.message(NSLocalizedString("No matching results", comment: "Empty search results state")))
        }
        if !isSubmitted, !content.isEmpty || groups.contains(where: { $0.status != .pending }) {
            notices.append(.action(NSLocalizedString("View all results", comment: "Search action to open the full set of results"), { [weak self] in self?.submit() }))
        }
        if !notices.isEmpty { content.append(.init(rows: notices)) }
        return content
    }
}

extension SearchController: UISearchBarDelegate {
    func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) { searchBar.setShowsCancelButton(true, animated: true) }
    func searchBarTextDidEndEditing(_ searchBar: UISearchBar) {
        searchBar.setShowsCancelButton(false, animated: true)
        if composing, searchBar.searchTextField.markedTextRange == nil { editingChanged() }
    }
    func searchBar(_: UISearchBar, textDidChange _: String) { editingChanged() }
    func searchBarSearchButtonClicked(_: UISearchBar) { submit() }
    func searchBarCancelButtonClicked(_: UISearchBar) { cancelEditing() }
}

extension SearchController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in _: UITableView) -> Int { sections.count }
    func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].rows.count }

    func tableView(_: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let title = sections[section].title else { return nil }
        let container = UIView()
        container.backgroundColor = .systemBackground
        let label = UILabel()
        label.text = title
        label.textColor = .secondaryLabel
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.accessibilityTraits.insert(.header)
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -4),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
        ])
        return container
    }

    func tableView(_: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        sections[section].title == nil ? 0 : UITableView.automaticDimension
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch sections[indexPath.section].rows[indexPath.row] {
        case let .hit(kind, hit):
            let cell = tableView.dequeueReusableCell(withIdentifier: SearchResultCell.reuseIdentifier, for: indexPath) as! SearchResultCell
            cell.configure(hit, kind: kind, separator: indexPath.row > 0)
            return cell
        case let .shortcut(shortcut):
            return shortcutCell(shortcut)
        case let .action(title, _):
            return actionCell(title)
        case let .message(message):
            let cell = actionCell(message)
            cell.selectionStyle = .none
            cell.accessibilityTraits = .staticText
            cell.textLabel?.textColor = .secondaryLabel
            return cell
        case .loading:
            let cell = UITableViewCell()
            cell.selectionStyle = .none
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = NSLocalizedString("Searching", comment: "Accessibility label for the search loading state")
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            cell.accessoryView = spinner
            return cell
        }
    }

    private func shortcutCell(_ shortcut: Shortcut) -> UITableViewCell {
        let cell = UITableViewCell()
        cell.selectionStyle = .none
        cell.isAccessibilityElement = false
        cell.backgroundColor = .systemBackground
        var configuration = UIButton.Configuration.tinted()
        configuration.title = shortcut.title
        configuration.image = UIImage(systemName: shortcut.icon)
        configuration.imagePadding = 8
        configuration.contentInsets = .init(top: 8, leading: 12, bottom: 8, trailing: 12)
        configuration.titleLineBreakMode = .byWordWrapping
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var attributes = incoming
            attributes.font = .preferredFont(forTextStyle: .subheadline)
            return attributes
        }
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            self?.open(shortcut)
        })
        button.contentHorizontalAlignment = .leading
        button.isPointerInteractionEnabled = true
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.numberOfLines = 0
        button.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 4),
            button.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -4),
            button.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16),
            button.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        return cell
    }

    private func actionCell(_ title: String) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.backgroundColor = .systemBackground
        cell.textLabel?.text = title
        cell.textLabel?.numberOfLines = 0
        cell.textLabel?.font = .preferredFont(forTextStyle: .body)
        cell.textLabel?.adjustsFontForContentSizeCategory = true
        cell.textLabel?.textColor = .accent
        cell.accessibilityTraits = .button
        return cell
    }

    private func open(_ shortcut: Shortcut) {
        searchBar.resignFirstResponder()
        present(next: shortcut.destination())
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch sections[indexPath.section].rows[indexPath.row] {
        case let .hit(kind, hit):
            guard source != nil, source === Account.shared.source else { return }
            rememberPosition()
            searchBar.resignFirstResponder()
            ControllerRouting.pushing(tag: kind.route, referencer: self, associatedData: hit.id)
        case .shortcut: break
        case let .action(_, run): run()
        case .message, .loading: break
        }
    }
}

private final class SearchSurface: UIView, KeepsKeyboardOnTap {
    var windowChanged: ((Bool) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        windowChanged?(window != nil)
    }
}
