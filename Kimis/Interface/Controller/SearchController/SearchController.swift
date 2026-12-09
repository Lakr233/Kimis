import Combine
import Network
import Source
import UIKit

class SearchController: ViewController {
    private enum Row {
        case hit(SearchResults.Kind, SearchHit)
        case action(String, () -> Void)
        case message(String)
        case loading
    }

    private struct Section {
        var title: String? = nil
        var rows: [Row]
    }

    struct Snapshot {
        fileprivate let draft: String
        fileprivate let results: SearchResults?
        fileprivate let submitted: SearchResults?
        fileprivate let isSubmitted: Bool
        fileprivate let wasFocused: Bool
        fileprivate let browseOffset: CGFloat
    }

    private let searchBar = UISearchBar()
    private let scopeBar = UISegmentedControl()
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let controls = UIStackView()
    private lazy var landing = SearchDiscoverLanding(controls: controls)
    private lazy var keyboard = KeyboardOcclusion(in: view)
    private var browseBottom: NSLayoutConstraint!
    private var resultsKeyboardLimit: NSLayoutConstraint!
    private var resultsTop: NSLayoutConstraint!
    private var hiddenResultsTop: NSLayoutConstraint!
    private var resultsControlsHeight: NSLayoutConstraint!
    private var browsing = true
    private var pendingBrowseOffset: CGFloat?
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

    init(serviceForSource: @escaping (Source) -> SearchResultsService = SearchResultsService.init(source:)) {
        self.serviceForSource = serviceForSource
        super.init(nibName: nil, bundle: nil)
        title = NSLocalizedString("Search", comment: "Navigation title for the Search screen")
    }

    // The sidebar still uses this initializer; Favorites is no longer a Search shortcut.
    convenience init(showsBookmarks _: Bool, serviceForSource: @escaping (Source) -> SearchResultsService = SearchResultsService.init(source:)) {
        self.init(serviceForSource: serviceForSource)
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
        #if targetEnvironment(macCatalyst)
            // Include the native search field's inner padding outside the reading column.
            let searchBarContainer = UIView()
            searchBar.translatesAutoresizingMaskIntoConstraints = false
            searchBarContainer.addSubview(searchBar)
            NSLayoutConstraint.activate([
                searchBar.leadingAnchor.constraint(equalTo: searchBarContainer.leadingAnchor, constant: -8),
                searchBar.trailingAnchor.constraint(equalTo: searchBarContainer.trailingAnchor, constant: 8),
                searchBar.topAnchor.constraint(equalTo: searchBarContainer.topAnchor),
                searchBar.bottomAnchor.constraint(equalTo: searchBarContainer.bottomAnchor),
            ])
            controls.addArrangedSubview(searchBarContainer)
        #else
            controls.addArrangedSubview(searchBar)
        #endif
        controls.addArrangedSubview(scopeBar)
        controls.axis = .vertical
        controls.spacing = 4
        controls.isLayoutMarginsRelativeArrangement = true
        controls.directionalLayoutMargins = .init(top: 0, leading: 0, bottom: 8, trailing: 0)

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
        let browseView = landing.collectionView
        browseView.translatesAutoresizingMaskIntoConstraints = false
        landing.onSelect = { [weak self] tag, id in
            guard let self, self.browsing,
                  let source = self.source, source === Account.shared.source else { return }
            self.searchBar.resignFirstResponder()
            ControllerRouting.pushing(tag: tag, referencer: self, associatedData: id)
        }
        landing.onUpdate = { [weak self] in self?.viewIfLoaded?.setNeedsLayout() }
        #if targetEnvironment(macCatalyst)
            let topDragStrip = MacWindowDragView()
            topDragStrip.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(topDragStrip)
            NSLayoutConstraint.activate([
                topDragStrip.topAnchor.constraint(equalTo: view.topAnchor),
                topDragStrip.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                topDragStrip.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                topDragStrip.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            ])
        #endif
        view.addSubview(browseView)
        view.addSubview(tableView)
        _ = keyboard // Ensure keyboard-guide changes trigger a layout pass, including on iOS 16.
        view.keyboardLayoutGuide.followsUndockedKeyboard = false
        browseBottom = browseView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        resultsKeyboardLimit = browseView.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor)
        resultsTop = tableView.topAnchor.constraint(equalTo: browseView.bottomAnchor)
        hiddenResultsTop = tableView.topAnchor.constraint(equalTo: tableView.bottomAnchor)
        resultsControlsHeight = browseView.heightAnchor.constraint(equalToConstant: 56)
        // In very short windows, fit the controls viewport above the keyboard even if it's clipped.
        resultsControlsHeight.priority = .init(999)
        #if targetEnvironment(macCatalyst)
            // Constrain row content, not the scrolling surface, so the gutters scroll too.
            let resultsGuide = view.safeAreaLayoutGuide
            tableView.insetsContentViewsToSafeArea = false
            tableView.addGestureRecognizer(SearchGutterTap(target: nil, action: nil))
        #else
            let resultsGuide = view.readableContentGuide
        #endif
        NSLayoutConstraint.activate([
            searchBar.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            browseBottom,
            tableView.leadingAnchor.constraint(equalTo: resultsGuide.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: resultsGuide.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            browseView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            browseView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            browseView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
        ])

        Account.shared.$source.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self, self.source !== Account.shared.source else { return }
            self.stopRequests()
            self.source = Account.shared.source
            self.pendingBrowseOffset = nil
            self.landing.reset()
            self.composing = false
            self.searchBar.text = nil
            self.submitted = nil
            self.results = nil
            self.isSubmitted = false
            self.searchBar.resignFirstResponder()
            self.render(resetPosition: true)
        }.store(in: &cancellable)
        render(resetPosition: true)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.preferredContentSizeCategory != previousTraitCollection?.preferredContentSizeCategory {
            landing.collectionView.collectionViewLayout.invalidateLayout()
            landing.collectionView.visibleCells.forEach { $0.setNeedsLayout() }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateControlsHeight()
        guard browsing else { return }
        // Use the full viewport when the guide is resting at the bottom safe area; only
        // a docked keyboard should shorten it. The collection handles resting bar insets.
        let keyboardTop = keyboard.dockedTop(in: view.safeAreaLayoutGuide.layoutFrame)
        let bottom = keyboardTop.map { min(0, $0 - view.bounds.maxY) } ?? 0
        if browseBottom.constant != bottom {
            browseBottom.constant = bottom
            view.setNeedsLayout()
            return
        }
        let browseView = landing.collectionView
        guard !restoreFocus, !searchBar.searchTextField.isFirstResponder,
              let target = pendingBrowseOffset, browseView.bounds.height > 0
        else { return }
        browseView.layoutIfNeeded()
        let inset = browseView.adjustedContentInset
        let maximum = max(0, browseView.contentSize.height - browseView.bounds.height + inset.top + inset.bottom)
        // A replacement controller (e.g. Duo compact ↔ regular) may not have loaded its sections yet.
        guard target <= maximum || !landing.isLoading else { return }
        pendingBrowseOffset = nil
        browseView.setContentOffset(CGPoint(x: 0, y: min(target, maximum) - inset.top), animated: false)
    }

    private var browseOffset: CGFloat {
        let browseView = landing.collectionView
        return max(0, browseView.contentOffset.y + browseView.adjustedContentInset.top)
    }

    private func updateControlsHeight() {
        #if targetEnvironment(macCatalyst)
            let width = SearchReadingColumn.width(in: view.safeAreaLayoutGuide.layoutFrame.width)
        #else
            let width = view.readableContentGuide.layoutFrame.width - 16
        #endif
        guard width > 0 else { return }
        // Use one height for both the collection item and the clipped results-mode viewport.
        let height = ceil(controls.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel,
        ).height)
        landing.setControlsHeight(height)
        if resultsControlsHeight.constant != height { resultsControlsHeight.constant = height }
    }

    func scrollToTop() {
        let scrollView: UIScrollView = browsing ? landing.collectionView : tableView
        if browsing { pendingBrowseOffset = nil }
        scrollView.setContentOffset(CGPoint(x: 0, y: -scrollView.adjustedContentInset.top), animated: true)
    }

    func focusSearchField() {
        loadViewIfNeeded()
        if browsing {
            pendingBrowseOffset = nil
            let browseView = landing.collectionView
            browseView.setContentOffset(CGPoint(x: 0, y: -browseView.adjustedContentInset.top), animated: false)
            browseView.layoutIfNeeded()
        }
        searchBar.searchTextField.becomeFirstResponder()
    }

    func refreshContent() {
        if browsing {
            landing.refresh(source: source)
        } else if !composing, let current = results {
            stopRequests()
            results = SearchResults(query: current.query)
            results?.scope = current.scope
            if isSubmitted { submitted = results }
            render(resetPosition: true)
            resumePending()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        resumeSearch()
    }

    private func resumeSearch() {
        guard !visible || restoreFocus else { return }
        visible = true
        render(position: results?.position)
        if restoreFocus, view.window != nil {
            view.layoutIfNeeded()
            let browseView = landing.collectionView
            browseView.layoutIfNeeded()
            if searchBar.window == nil || !browseView.bounds.intersects(searchBar.convert(searchBar.bounds, to: browseView)) {
                browseView.setContentOffset(CGPoint(x: 0, y: -browseView.adjustedContentInset.top), animated: false)
                browseView.layoutIfNeeded()
            }
            restoreFocus = !searchBar.searchTextField.becomeFirstResponder()
        }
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
            browseOffset: pendingBrowseOffset ?? browseOffset,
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
        pendingBrowseOffset = snapshot.browseOffset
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
        let shouldBrowse = !composing && results == nil
        let browseView = landing.collectionView
        if !shouldBrowse, browsing {
            if pendingBrowseOffset == nil { pendingBrowseOffset = browseOffset }
            browseView.setContentOffset(CGPoint(x: 0, y: -browseView.adjustedContentInset.top), animated: false)
        }
        browsing = shouldBrowse
        // Keep the search field in the same cell while editing, but leave the rest of the
        // viewport to the results table. In browse mode that cell scrolls with Discover.
        browseView.isScrollEnabled = browsing
        browseView.scrollsToTop = browsing
        if browsing {
            NSLayoutConstraint.deactivate([resultsControlsHeight, resultsKeyboardLimit, resultsTop])
            NSLayoutConstraint.activate([browseBottom, hiddenResultsTop])
        } else {
            NSLayoutConstraint.deactivate([browseBottom, hiddenResultsTop])
            NSLayoutConstraint.activate([resultsControlsHeight, resultsKeyboardLimit, resultsTop])
        }
        tableView.isHidden = browsing
        tableView.scrollsToTop = !browsing
        updateScopes()
        updateControlsHeight()
        if browsing {
            if visible { landing.loadIfNeeded(source: source) }
            view.setNeedsLayout()
            return
        }
        sections = composing ? [] : results.map(resultSections) ?? []
        tableView.reloadData()
        if let target = resetPosition ? 0 : position {
            view.layoutIfNeeded()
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

extension SearchController: LLNavControllerAttachable {
    func collapsesRootNavigationBar() -> Bool { true }
}

extension SearchController: UISearchBarDelegate {
    func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) { searchBar.setShowsCancelButton(true, animated: true) }
    func searchBarTextDidEndEditing(_ searchBar: UISearchBar) {
        searchBar.setShowsCancelButton(false, animated: true)
        if pendingBrowseOffset != nil { view.setNeedsLayout() }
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
        #if targetEnvironment(macCatalyst)
            let column = SearchReadingColumn.addGuide(to: container)
            let leading = label.leadingAnchor.constraint(equalTo: column.leadingAnchor)
            let trailing = label.trailingAnchor.constraint(equalTo: column.trailingAnchor)
        #else
            let leading = label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16)
            let trailing = label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16)
        #endif
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -4),
            leading,
            trailing,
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
        case let .action(title, _):
            return actionCell(title)
        case let .message(message):
            return actionCell(message, isMessage: true)
        case .loading:
            let cell = UITableViewCell()
            cell.selectionStyle = .none
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = NSLocalizedString("Searching", comment: "Accessibility label for the search loading state")
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            #if targetEnvironment(macCatalyst)
                let column = SearchReadingColumn.addGuide(to: cell.contentView)
                spinner.translatesAutoresizingMaskIntoConstraints = false
                cell.contentView.addSubview(spinner)
                NSLayoutConstraint.activate([
                    spinner.trailingAnchor.constraint(equalTo: column.trailingAnchor),
                    spinner.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
                ])
            #else
                cell.accessoryView = spinner
            #endif
            return cell
        }
    }

    private func actionCell(_ title: String, isMessage: Bool = false) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.backgroundColor = .systemBackground
        #if targetEnvironment(macCatalyst)
            let columnLabel = UILabel()
            let column = SearchReadingColumn.addGuide(to: cell.contentView)
            columnLabel.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(columnLabel)
            NSLayoutConstraint.activate([
                columnLabel.leadingAnchor.constraint(equalTo: column.leadingAnchor),
                columnLabel.trailingAnchor.constraint(equalTo: column.trailingAnchor),
                columnLabel.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 10),
                columnLabel.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -10),
            ])
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = title
            let label: UILabel? = columnLabel
        #else
            let label = cell.textLabel
        #endif
        label?.text = title
        label?.numberOfLines = 0
        label?.font = .preferredFont(forTextStyle: .body)
        label?.adjustsFontForContentSizeCategory = true
        label?.textColor = isMessage ? .secondaryLabel : .accent
        cell.accessibilityTraits = isMessage ? .staticText : .button
        if isMessage { cell.selectionStyle = .none }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch sections[indexPath.section].rows[indexPath.row] {
        case let .hit(kind, hit):
            guard source != nil, source === Account.shared.source else { return }
            rememberPosition()
            searchBar.resignFirstResponder()
            ControllerRouting.pushing(tag: kind.route, referencer: self, associatedData: hit.id)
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

#if targetEnvironment(macCatalyst)
    /// Consume pointer taps outside row content without shrinking the scroll surface or
    /// intercepting keyboard and accessibility selection.
    private final class SearchGutterTap: UITapGestureRecognizer, UIGestureRecognizerDelegate {
        override init(target: Any?, action: Selector?) {
            super.init(target: target, action: action)
            delegate = self
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let view else { return false }
            let inset = SearchReadingColumn.horizontalInset(in: view.bounds.width)
            let x = touch.location(in: view).x
            return x < view.bounds.minX + inset || x >= view.bounds.maxX - inset
        }
    }

    @MainActor
    enum SearchReadingColumn {
        private static let maximumWidth: CGFloat = 640
        private static let minimumSideInset: CGFloat = 16

        static func width(in availableWidth: CGFloat) -> CGFloat {
            min(maximumWidth, max(0, availableWidth - 2 * minimumSideInset))
        }

        static func horizontalInset(in availableWidth: CGFloat) -> CGFloat {
            (availableWidth - width(in: availableWidth)) / 2
        }

        static func addGuide(to view: UIView) -> UILayoutGuide {
            let guide = UILayoutGuide()
            view.addLayoutGuide(guide)
            let fillWidth = guide.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -2 * minimumSideInset)
            fillWidth.priority = .init(999)
            NSLayoutConstraint.activate([
                guide.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                guide.widthAnchor.constraint(lessThanOrEqualToConstant: maximumWidth),
                fillWidth,
            ])
            return guide
        }
    }
#endif
