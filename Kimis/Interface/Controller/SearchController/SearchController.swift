import Combine
import Network
import Source
import UIKit

class SearchController: ViewController {
    private static let localDebounceNanoseconds: UInt64 = 80_000_000
    private static let localUserLimit = 30
    private static let localNoteLimit = 30
    private static let onlinePageLimit = 20

    private enum Row {
        case hit(SearchResults.Kind, SearchHit)
        case action(title: String, icon: String?, accessibilityID: String?, run: () -> Void)
        case message(String)
        case loading(String)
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

    #if targetEnvironment(macCatalyst)
        private let searchBar = UISearchBar()
        private let scopeBar = UISegmentedControl()
        private let controls = UIStackView()
        private lazy var landing = SearchDiscoverLanding(controls: controls)
        private var resultsKeyboardLimit: NSLayoutConstraint!
        private var resultsTop: NSLayoutConstraint!
        private var hiddenResultsTop: NSLayoutConstraint!
        private var resultsControlsHeight: NSLayoutConstraint!
    #else
        private let searchController = UISearchController(searchResultsController: nil)
        private var searchBar: UISearchBar { searchController.searchBar }
        private lazy var landing = SearchDiscoverLanding(controls: nil)
        private var tableBottom: NSLayoutConstraint!
        private var lastTableTopInset: CGFloat = 0
        private var restoringSearch = false
        private var pendingRestoreDraft: String?
        private var pendingDeactivateSearch = false
        private var needsActiveSearchBarRelayout = false
    #endif
    private let tableView = UITableView(frame: .zero, style: .plain)
    private lazy var keyboard = KeyboardOcclusion(in: view)
    private var browseBottom: NSLayoutConstraint!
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
    private var localJob: (UUID, Task<Void, Never>)?
    private var onlineJobs: [SearchResults.Kind: (UUID, Task<Void, Never>)] = [:]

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
        localJob?.1.cancel()
        onlineJobs.values.forEach { $0.1.cancel() }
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
        #if targetEnvironment(macCatalyst)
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
            controls.addArrangedSubview(scopeBar)
            controls.axis = .vertical
            controls.spacing = 4
            controls.isLayoutMarginsRelativeArrangement = true
            controls.directionalLayoutMargins = .init(top: 0, leading: 0, bottom: 8, trailing: 0)
        #else
            searchController.obscuresBackgroundDuringPresentation = false
            searchController.hidesNavigationBarDuringPresentation = true
            searchController.automaticallyShowsCancelButton = true
            searchController.automaticallyShowsScopeBar = false
            searchController.delegate = self
            searchBar.placeholder = NSLocalizedString("Search notes or users", comment: "Placeholder for the beta search field")
            searchBar.searchTextField.accessibilityLabel = searchBar.placeholder
            searchBar.searchTextField.accessibilityIdentifier = "search.input"
            searchBar.returnKeyType = .search
            searchBar.autocapitalizationType = .none
            searchBar.delegate = self
            // EditingChanged also gives marked-input commits a chance to reconcile, even if the text is unchanged.
            searchBar.searchTextField.addTarget(self, action: #selector(editingChanged), for: .editingChanged)
            navigationItem.searchController = searchController
            navigationItem.hidesSearchBarWhenScrolling = false
            navigationItem.preferredSearchBarPlacement = .stacked
            definesPresentationContext = true
        #endif

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .systemBackground
        tableView.accessibilityIdentifier = "search.results"
        #if targetEnvironment(macCatalyst)
            tableView.contentInsetAdjustmentBehavior = .never
        #else
            tableView.contentInsetAdjustmentBehavior = .always
        #endif
        tableView.keyboardDismissMode = .interactive
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 64
        tableView.sectionHeaderTopPadding = 8
        tableView.separatorStyle = .none
        tableView.register(SearchResultCell.self, forCellReuseIdentifier: SearchResultCell.reuseIdentifier)
        tableView.register(SearchSectionHeaderView.self, forHeaderFooterViewReuseIdentifier: SearchSectionHeaderView.reuseIdentifier)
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
        // Constrain row content, not the scrolling surface, so the scroll indicator hugs the edge and gutters scroll too.
        tableView.insetsContentViewsToSafeArea = false
        #if targetEnvironment(macCatalyst)
            browseBottom = browseView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            resultsKeyboardLimit = browseView.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor)
            resultsTop = tableView.topAnchor.constraint(equalTo: browseView.bottomAnchor)
            hiddenResultsTop = tableView.topAnchor.constraint(equalTo: tableView.bottomAnchor)
            resultsControlsHeight = browseView.heightAnchor.constraint(equalToConstant: 56)
            // In very short windows, fit the controls viewport above the keyboard even if it's clipped.
            resultsControlsHeight.priority = .init(999)
            tableView.addGestureRecognizer(SearchGutterTap(target: nil, action: nil))
            NSLayoutConstraint.activate([
                searchBar.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
                browseBottom,
                tableView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
                tableView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
                tableView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
                browseView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
                browseView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
                browseView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            ])
        #else
            browseBottom = browseView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            tableBottom = tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            NSLayoutConstraint.activate([
                browseView.topAnchor.constraint(equalTo: view.topAnchor),
                browseView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
                browseView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
                browseBottom,
                tableView.topAnchor.constraint(equalTo: view.topAnchor),
                tableView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
                tableView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
                tableBottom,
            ])
        #endif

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
            #if !targetEnvironment(macCatalyst)
                self.restoringSearch = false
                self.pendingRestoreDraft = nil
                self.pendingDeactivateSearch = false
                self.needsActiveSearchBarRelayout = false
                if self.searchController.isActive {
                    self.searchController.isActive = false
                }
            #endif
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
        let browseView = landing.collectionView
        #if targetEnvironment(macCatalyst)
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
        #else
            // Keep scroll views full-height and express keyboard overlap via contentInset
            // so focusing the search bar never resizes the collection view mid-transition
            // (which on Duo causes UIKit's search presentation to clamp content behind the bar).
            let keyboardTop = keyboard.dockedTop(in: view.safeAreaLayoutGuide.layoutFrame)
            let keyboardOverlap = keyboardTop.map { max(0, view.bounds.maxY - $0) } ?? 0
            let keyboardInset = max(0, keyboardOverlap - view.safeAreaInsets.bottom)
            if abs(browseView.contentInset.bottom - keyboardInset) > 0.5 {
                browseView.contentInset.bottom = keyboardInset
                browseView.verticalScrollIndicatorInsets.bottom = keyboardInset
            }
            if abs(tableView.contentInset.bottom - keyboardInset) > 0.5 {
                tableView.contentInset.bottom = keyboardInset
                tableView.verticalScrollIndicatorInsets.bottom = keyboardInset
            }
            guard browsing else { return }
        #endif
        #if targetEnvironment(macCatalyst)
            guard !restoreFocus, !searchBar.searchTextField.isFirstResponder,
                  let target = pendingBrowseOffset, browseView.bounds.height > 0
            else { return }
        #else
            guard !restoreFocus, !restoringSearch, !searchController.isActive,
                  !searchBar.searchTextField.isFirstResponder,
                  let target = pendingBrowseOffset, browseView.bounds.height > 0
            else { return }
        #endif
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

    private var resultsOffset: CGFloat {
        max(0, tableView.contentOffset.y + tableView.adjustedContentInset.top)
    }

    #if targetEnvironment(macCatalyst)
        private func updateControlsHeight() {
            let width = SearchReadingColumn.width(in: view.safeAreaLayoutGuide.layoutFrame.width)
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
    #endif

    func scrollToTop() {
        let scrollView: UIScrollView = browsing ? landing.collectionView : tableView
        if browsing { pendingBrowseOffset = nil }
        scrollView.setContentOffset(CGPoint(x: 0, y: -scrollView.adjustedContentInset.top), animated: true)
    }

    func focusSearchField() {
        loadViewIfNeeded()
        #if targetEnvironment(macCatalyst)
            if browsing {
                pendingBrowseOffset = nil
                let browseView = landing.collectionView
                browseView.setContentOffset(CGPoint(x: 0, y: -browseView.adjustedContentInset.top), animated: false)
                browseView.layoutIfNeeded()
            }
            searchBar.searchTextField.becomeFirstResponder()
        #else
            if !searchController.isActive {
                searchController.isActive = true
            }
            DispatchQueue.main.async { [weak self] in
                self?.searchBar.searchTextField.becomeFirstResponder()
            }
        #endif
    }

    func refreshContent() {
        if browsing {
            landing.refresh(source: source)
        } else if !composing, let current = results {
            stopRequests()
            var refreshed = SearchResults(query: current.query)
            refreshed.scope = current.scope
            results = refreshed
            if isSubmitted { submitted = refreshed }
            render(resetPosition: true)
            startLocalSearch()
            if isSubmitted {
                startOnlinePages()
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        resumeSearch()
    }

    private func resumeSearch() {
        #if targetEnvironment(macCatalyst)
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
        #else
            guard !visible || restoreFocus || restoringSearch || pendingDeactivateSearch else { return }
            visible = true
            render(position: results?.position)
            if view.window != nil {
                if pendingDeactivateSearch {
                    pendingDeactivateSearch = false
                    if searchController.isActive {
                        searchController.isActive = false
                    }
                } else if restoringSearch {
                    if let draft = pendingRestoreDraft, searchBar.text != draft {
                        searchBar.text = draft
                    }
                    if !searchController.isActive {
                        searchController.isActive = true
                    } else {
                        restoringSearch = false
                        pendingRestoreDraft = nil
                        updateScopes()
                        refreshActiveSearchBarLayout()
                        if restoreFocus {
                            restoreFocus = !searchBar.searchTextField.becomeFirstResponder()
                        }
                    }
                } else if restoreFocus {
                    if !searchController.isActive {
                        searchController.isActive = true
                    } else {
                        restoreFocus = !searchBar.searchTextField.becomeFirstResponder()
                    }
                } else if searchController.isActive, needsActiveSearchBarRelayout {
                    refreshActiveSearchBarLayout()
                }
            }
            resumePending()
        #endif
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        suspendSearch()
    }

    func suspendSearch() {
        if visible { rememberPosition() }
        visible = false
        #if !targetEnvironment(macCatalyst)
            if searchController.isActive {
                needsActiveSearchBarRelayout = true
            }
        #endif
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
        #if !targetEnvironment(macCatalyst)
            let needsActiveSearch = !snapshot.draft.isEmpty || snapshot.results != nil || snapshot.wasFocused
            restoringSearch = needsActiveSearch
            pendingRestoreDraft = needsActiveSearch ? snapshot.draft : nil
            pendingDeactivateSearch = !needsActiveSearch && searchController.isActive
            if pendingDeactivateSearch, view.window != nil {
                pendingDeactivateSearch = false
                searchController.isActive = false
            }
        #endif
        render(position: results?.position)
    }

    private var normalizedText: String {
        (searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func rememberPosition() {
        guard results != nil, isViewLoaded else { return }
        results?.position = resultsOffset
        if isSubmitted { submitted = results }
    }

    private func stopRequests() {
        debounce?.cancel()
        debounce = nil
        localJob?.1.cancel()
        localJob = nil
        onlineJobs.values.forEach { $0.1.cancel() }
        onlineJobs.removeAll()
        if var current = results {
            for kind in current.kinds where current[kind].onlineStatus == .loading {
                current[kind].onlineStatus = .idle
            }
            results = current
            if isSubmitted { submitted = current }
        }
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
        if query.isEmpty {
            results = nil
            submitted = nil
        } else {
            results = SearchResults(query: query)
        }
        render(resetPosition: true)
        resumePending()
    }

    private func resumePending() {
        guard visible, !composing, let results else { return }
        let needsLocal = results.kinds.contains { results[$0].localStatus == .pending }
        if isSubmitted {
            if needsLocal { startLocalSearch() }
            startOnlinePages()
        } else if needsLocal {
            scheduleLocalSearch()
        }
    }

    private func scheduleLocalSearch() {
        debounce?.cancel()
        debounce = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: Self.localDebounceNanoseconds) } catch { return }
            guard let self, self.searchBar.searchTextField.markedTextRange == nil else { return }
            self.debounce = nil
            self.startLocalSearch()
        }
    }

    private func startLocalSearch() {
        guard visible, !composing, searchBar.searchTextField.markedTextRange == nil,
              let initial = results, initial.query == normalizedText,
              let source, source === Account.shared.source, localJob == nil
        else { return }
        let requestID = UUID()
        let sourceID = source.id
        let receiptID = source.receiptId
        let host = source.host
        let service = serviceForSource(source)
        let userLimit = initial.hashtag == nil ? Self.localUserLimit : 0
        let noteLimit = initial.handle == nil ? Self.localNoteLimit : 0
        localJob = (requestID, Task { [weak self] in
            guard Account.shared.source?.id == sourceID else { return }
            let localResult: LocalSearchResult?
            do {
                try Task.checkCancellation()
                localResult = try await service.local(initial.query, userLimit, noteLimit)
            } catch {
                localResult = nil
            }
            guard let self, !Task.isCancelled, self.localJob?.0 == requestID else { return }
            self.localJob = nil
            guard let localResult,
                  self.visible, self.viewIfLoaded?.window != nil,
                  self.searchBar.searchTextField.markedTextRange == nil,
                  self.normalizedText == initial.query, self.results?.query == initial.query,
                  let current = Account.shared.source, current.id == sourceID,
                  current.receiptId == receiptID, current.host == host
            else { return }
            if initial.hashtag == nil {
                self.results?.users.applyLocal(localResult.users)
            }
            if initial.handle == nil {
                self.results?.notes.applyLocal(localResult.notes)
            }
            if self.isSubmitted { self.submitted = self.results }
            self.render(position: self.resultsOffset)
            self.rememberPosition()
        })
    }

    private func startOnlinePages() {
        guard let results else { return }
        for kind in results.kinds where results[kind].onlineStatus == .idle || results[kind].onlineStatus == .failed {
            requestOnline(kind)
        }
    }

    private func submit() {
        guard searchBar.searchTextField.markedTextRange == nil, !normalizedText.isEmpty else { return }
        composing = false
        let query = normalizedText
        let wasSubmitted = isSubmitted
        rememberPosition()
        debounce?.cancel()
        debounce = nil
        searchBar.text = query

        if !wasSubmitted, submitted?.query == query {
            stopRequests()
            results = submitted
        } else if results?.query != query {
            stopRequests()
            results = SearchResults(query: query)
        }
        isSubmitted = true
        submitted = results
        searchBar.resignFirstResponder()

        // Ensure local search runs immediately if user hit Return before the 80ms debounce fired.
        if let current = results, current.kinds.contains(where: { current[$0].localStatus == .pending }), localJob == nil {
            startLocalSearch()
        }
        startOnlinePages()
        render(position: results?.position)
    }

    @objc private func cancelEditing() {
        #if targetEnvironment(macCatalyst)
            rememberPosition()
            stopRequests()
            composing = false
            isSubmitted = submitted != nil
            results = submitted
            searchBar.text = submitted?.query
            searchBar.resignFirstResponder()
            render(position: results?.position ?? 0)
            resumePending()
        #else
            clearSearchToDiscover()
            if searchController.isActive {
                searchController.isActive = false
            }
        #endif
    }

    #if !targetEnvironment(macCatalyst)
        private func clearSearchToDiscover() {
            stopRequests()
            composing = false
            restoreFocus = false
            restoringSearch = false
            pendingRestoreDraft = nil
            pendingDeactivateSearch = false
            needsActiveSearchBarRelayout = false
            isSubmitted = false
            submitted = nil
            results = nil
            searchBar.text = nil
            render(resetPosition: true)
        }
    #endif

    override var keyCommands: [UIKeyCommand]? {
        guard searchBar.searchTextField.isFirstResponder else { return nil }
        return [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(cancelEditing))]
    }

    #if targetEnvironment(macCatalyst)
        @objc private func scopeChanged() {
            guard scopes.indices.contains(scopeBar.selectedSegmentIndex) else { return }
            results?.scope = scopes[scopeBar.selectedSegmentIndex]
            render(resetPosition: true)
            rememberPosition()
        }
    #endif

    private func requestOnline(_ kind: SearchResults.Kind) {
        guard visible, !composing, searchBar.searchTextField.markedTextRange == nil,
              let initial = results, initial.query == normalizedText,
              let source, source === Account.shared.source, onlineJobs[kind] == nil
        else { return }
        let group = initial[kind]
        let limit = Self.onlinePageLimit
        let isExactOnly = kind == .users && initial.handle?.host != nil
        let requestID = UUID()
        let sourceID = source.id
        let receiptID = source.receiptId
        let host = source.host
        let service = serviceForSource(source)

        if group.onlineStatus != .ready {
            results?[kind].onlineStatus = .loading
            if isSubmitted { submitted = results }
        }

        onlineJobs[kind] = (requestID, Task { [weak self] in
            guard Account.shared.source?.id == sourceID else { return }
            let next: Result<[SearchHit], Error>
            do {
                try Task.checkCancellation()
                switch kind {
                case .notes:
                    if let hashtag = initial.hashtag {
                        next = .success(try await service.notesByTag(hashtag.tag, limit, group.noteCursor))
                    } else {
                        next = .success(try await service.notes(initial.query, limit, group.noteCursor))
                    }
                case .users:
                    if let handle = initial.handle {
                        if let handleHost = handle.host {
                            next = .success(try await service.exactUser(handle.username, handleHost))
                        } else if group.userOffset == 0 {
                            next = try await Self.fetchLocalHandleUsers(
                                username: handle.username,
                                limit: limit,
                                service: service
                            )
                        } else {
                            next = .success(try await service.users(handle.username, limit, group.userOffset))
                        }
                    } else {
                        next = .success(try await service.users(initial.query, limit, group.userOffset))
                    }
                }
            } catch {
                next = .failure(error)
            }
            guard let self, !Task.isCancelled, self.onlineJobs[kind]?.0 == requestID else { return }
            self.onlineJobs[kind] = nil
            guard self.visible, self.viewIfLoaded?.window != nil,
                  self.searchBar.searchTextField.markedTextRange == nil,
                  self.normalizedText == initial.query, self.results?.query == initial.query,
                  let current = Account.shared.source, current.id == sourceID,
                  current.receiptId == receiptID, current.host == host
            else { return }
            guard var updated = self.results?[kind] else { return }
            switch next {
            case let .success(page):
                updated.mergeOnline(page, kind: kind, limit: limit, exact: isExactOnly)
            case let .failure(error):
                updated.onlineStatus = (error as? SearchRequestError) == .unsupported ? .unsupported : .failed
            }
            self.results?[kind] = updated
            if self.isSubmitted { self.submitted = self.results }
            self.render(position: self.resultsOffset)
            self.rememberPosition()
        })
        render(position: resultsOffset)
    }

    private static func fetchLocalHandleUsers(
        username: String,
        limit: Int,
        service: SearchResultsService
    ) async throws -> Result<[SearchHit], Error> {
        async let exactOutcome: Result<[SearchHit], Error> = {
            do { return .success(try await service.exactUser(username, nil)) }
            catch { return .failure(error) }
        }()
        async let listOutcome: Result<[SearchHit], Error> = {
            do { return .success(try await service.users(username, limit, 0)) }
            catch { return .failure(error) }
        }()
        let exact = await exactOutcome
        let list = await listOutcome
        try Task.checkCancellation()
        switch (exact, list) {
        case let (.success(exactHits), .success(listHits)):
            return .success(SearchHit.merge(existing: exactHits, incoming: listHits, preferIncomingMetadata: false).hits)
        case let (.success(exactHits), .failure):
            return .success(exactHits)
        case let (.failure, .success(listHits)):
            return .success(listHits)
        case let (.failure(exactError), .failure(listError)):
            if (exactError as? SearchRequestError) == .unsupported,
               (listError as? SearchRequestError) == .unsupported
            {
                return .failure(SearchRequestError.unsupported)
            }
            return .failure(listError)
        }
    }

    private func render(resetPosition: Bool = false, position: CGFloat? = nil) {
        let shouldBrowse = !composing && results == nil
        let browseView = landing.collectionView
        if !shouldBrowse, browsing {
            if pendingBrowseOffset == nil { pendingBrowseOffset = browseOffset }
            #if targetEnvironment(macCatalyst)
                browseView.setContentOffset(CGPoint(x: 0, y: -browseView.adjustedContentInset.top), animated: false)
            #endif
        }
        browsing = shouldBrowse
        #if targetEnvironment(macCatalyst)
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
        #else
            browseView.isHidden = !browsing
            browseView.scrollsToTop = browsing
            let activeScrollView: UIScrollView = browsing ? browseView : tableView
            setContentScrollView(activeScrollView, for: .top)
            setContentScrollView(activeScrollView, for: .bottom)
        #endif
        tableView.isHidden = browsing
        tableView.scrollsToTop = !browsing
        updateScopes()
        #if targetEnvironment(macCatalyst)
            updateControlsHeight()
        #endif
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
            applyResultsOffset(target)
        }
    }

    private func applyResultsOffset(_ target: CGFloat) {
        let topInset = tableView.adjustedContentInset.top
        let bottomInset = tableView.adjustedContentInset.bottom
        let maximum = max(0, tableView.contentSize.height - tableView.bounds.height + topInset + bottomInset)
        let clamped = min(max(target, 0), maximum)
        tableView.setContentOffset(CGPoint(x: 0, y: clamped - topInset), animated: false)
        #if !targetEnvironment(macCatalyst)
            lastTableTopInset = topInset
        #endif
    }

    private func updateScopes() {
        let available = results?.kinds.filter { kind in
            guard let group = results?[kind] else { return false }
            return group.onlineStatus != .unsupported || !group.hits.isEmpty
        } ?? []
        let options: [SearchResults.Kind?] = !composing && results != nil && available.count > 1
            ? [nil] + available.map(Optional.some) : []
        if let scope = results?.scope, !available.contains(scope) { results?.scope = nil }
        let selectedIndex = options.firstIndex(of: results?.scope) ?? 0
        #if targetEnvironment(macCatalyst)
            if options != scopes {
                scopes = options
                scopeBar.removeAllSegments()
                for (index, scope) in scopes.enumerated() {
                    scopeBar.insertSegment(withTitle: scope?.title ?? NSLocalizedString("All", comment: "Search scope for all results"), at: index, animated: false)
                }
            }
            scopeBar.isHidden = options.isEmpty
            scopeBar.selectedSegmentIndex = selectedIndex
        #else
            let showsScope = !options.isEmpty && searchController.isActive
            var scopeLayoutChanged = false
            if options != scopes {
                scopes = options
                let titles = scopes.map { $0?.title ?? NSLocalizedString("All", comment: "Search scope for all results") }
                searchBar.scopeButtonTitles = titles.isEmpty ? nil : titles
                scopeLayoutChanged = showsScope
            }
            if searchBar.showsScopeBar != showsScope {
                searchBar.showsScopeBar = showsScope
                scopeLayoutChanged = true
            }
            if scopeLayoutChanged {
                searchBar.sizeToFit()
                navigationController?.navigationBar.setNeedsLayout()
                navigationController?.view.setNeedsLayout()
            }
            if !options.isEmpty, searchBar.selectedScopeButtonIndex != selectedIndex {
                searchBar.selectedScopeButtonIndex = selectedIndex
            }
        #endif
    }

    #if !targetEnvironment(macCatalyst)
        /// Re-applies active search + scope bar geometry after the controller returns
        /// from a hidden navigation bar (push/pop) or a sidebar tab detach/reattach.
        private func refreshActiveSearchBarLayout() {
            needsActiveSearchBarRelayout = false
            guard searchController.isActive, view.window != nil else { return }
            let showsScope = searchBar.showsScopeBar
            let selectedScope = searchBar.selectedScopeButtonIndex
            UIView.performWithoutAnimation {
                if showsScope {
                    searchBar.showsScopeBar = false
                    searchBar.showsScopeBar = true
                    if let titles = searchBar.scopeButtonTitles, titles.indices.contains(selectedScope) {
                        searchBar.selectedScopeButtonIndex = selectedScope
                    }
                }
                searchBar.sizeToFit()
                navigationController?.navigationBar.setNeedsLayout()
                navigationController?.navigationBar.layoutIfNeeded()
                navigationController?.view.setNeedsLayout()
                navigationController?.view.layoutIfNeeded()
                view.layoutIfNeeded()
                if !browsing {
                    applyResultsOffset(results?.position ?? 0)
                }
            }
        }
    #endif

    private func resultSections(_ results: SearchResults) -> [Section] {
        var content: [Section] = []
        var notices: [Row] = []
        let kinds = results.kinds.filter { results.scope == nil || results.scope == $0 }
        let groups = kinds.map { results[$0] }

        for kind in kinds {
            let group = results[kind]
            var rows = group.hits.map { Row.hit(kind, $0) }
            if isSubmitted, onlineJobs[kind] == nil {
                switch group.onlineStatus {
                case .unsupported:
                    let message = unsupportedMessage(for: kind, results: results)
                    if rows.isEmpty { notices.append(.message(message)) } else { rows.append(.message(message)) }
                case .failed:
                    let failure: [Row] = [
                        .message(kind == .users
                            ? NSLocalizedString("User search failed.", comment: "Error shown when searching for users fails")
                            : NSLocalizedString("Note search failed.", comment: "Error shown when searching for notes fails")),
                        .action(
                            title: NSLocalizedString("Retry", comment: "Button to retry loading a failed request"),
                            icon: "arrow.clockwise",
                            accessibilityID: nil,
                            run: { [weak self] in self?.requestOnline(kind) }
                        ),
                    ]
                    if rows.isEmpty { notices += failure } else { rows += failure }
                case .ready where group.hasMore:
                    rows.append(.action(
                        title: NSLocalizedString("Load More", comment: "Footer button to load more Drive files"),
                        icon: nil,
                        accessibilityID: nil,
                        run: { [weak self] in self?.requestOnline(kind) }
                    ))
                default:
                    break
                }
            }
            if !rows.isEmpty {
                content.append(Section(title: kind.title, rows: rows))
            }
        }

        if !isSubmitted {
            let localDone = groups.allSatisfy { $0.localStatus == .ready }
            if localDone, groups.allSatisfy({ $0.hits.isEmpty }) {
                notices.append(.message(NSLocalizedString("No local results", comment: "Empty local search results state before searching online")))
            }
            let onlineTitle = String.localizedStringWithFormat(
                NSLocalizedString("Search online for “%@”", comment: "Action row to search the server for the current query; %@ is the query"),
                results.query
            )
            notices.append(.action(
                title: onlineTitle,
                icon: "magnifyingglass",
                accessibilityID: "search.onlineAction",
                run: { [weak self] in self?.submit() }
            ))
        } else {
            let loadingAnyOnline = kinds.contains { onlineJobs[$0] != nil }
            if loadingAnyOnline {
                notices.append(.loading(NSLocalizedString("Searching online…", comment: "Inline loading row while online search is running")))
            } else if groups.allSatisfy({ $0.localStatus == .ready && $0.onlineStatus == .ready && $0.hits.isEmpty }) {
                notices.append(.message(NSLocalizedString("No matching results", comment: "Empty search results state")))
            }
        }

        if !notices.isEmpty {
            content.append(Section(title: nil, rows: notices))
        }
        return content
    }

    private func unsupportedMessage(for kind: SearchResults.Kind, results: SearchResults) -> String {
        if kind == .notes {
            return NSLocalizedString("This server doesn’t support searching for notes.", comment: "Search message for servers without note search")
        } else if results.handle?.host != nil {
            return NSLocalizedString("This server doesn’t support exact account lookup.", comment: "Search message for servers without account lookup")
        } else {
            return NSLocalizedString("This server doesn’t support searching for users. Try an exact @username or @username@host.", comment: "Search message for servers without user search")
        }
    }
}

extension SearchController: LLNavControllerAttachable {
    func collapsesRootNavigationBar() -> Bool { true }
    #if !targetEnvironment(macCatalyst)
        func usesNativeNavigationBar() -> Bool { true }
    #endif
}

extension SearchController: UISearchBarDelegate {
    #if targetEnvironment(macCatalyst)
        func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) { searchBar.setShowsCancelButton(true, animated: true) }
        func searchBarTextDidEndEditing(_ searchBar: UISearchBar) {
            searchBar.setShowsCancelButton(false, animated: true)
            if pendingBrowseOffset != nil { view.setNeedsLayout() }
            if composing, searchBar.searchTextField.markedTextRange == nil { editingChanged() }
        }
        func searchBarCancelButtonClicked(_: UISearchBar) { cancelEditing() }
    #else
        func searchBarTextDidEndEditing(_ searchBar: UISearchBar) {
            if pendingBrowseOffset != nil { view.setNeedsLayout() }
            if composing, searchBar.searchTextField.markedTextRange == nil { editingChanged() }
        }
        func searchBarCancelButtonClicked(_: UISearchBar) { clearSearchToDiscover() }
        func searchBar(_: UISearchBar, selectedScopeButtonIndexDidChange selectedScope: Int) {
            guard scopes.indices.contains(selectedScope) else { return }
            results?.scope = scopes[selectedScope]
            render(resetPosition: true)
            rememberPosition()
        }
    #endif
    func searchBar(_: UISearchBar, textDidChange _: String) { editingChanged() }
    func searchBarSearchButtonClicked(_: UISearchBar) { submit() }
}

#if !targetEnvironment(macCatalyst)
    extension SearchController: UISearchControllerDelegate {
        func willPresentSearchController(_: UISearchController) {
            updateScopes()
        }

        func didPresentSearchController(_: UISearchController) {
            if let draft = pendingRestoreDraft, searchBar.text != draft {
                searchBar.text = draft
            }
            let wasRestoring = restoringSearch
            restoringSearch = false
            pendingRestoreDraft = nil
            updateScopes()
            if wasRestoring {
                refreshActiveSearchBarLayout()
            }
            if restoreFocus {
                restoreFocus = !searchBar.searchTextField.becomeFirstResponder()
            } else if wasRestoring, isSubmitted {
                searchBar.resignFirstResponder()
            }
        }

        func willDismissSearchController(_: UISearchController) {
            guard !restoringSearch else { return }
            clearSearchToDiscover()
        }

        func didDismissSearchController(_: UISearchController) {
            updateScopes()
            navigationController?.view.setNeedsLayout()
            view.setNeedsLayout()
        }
    }
#endif

extension SearchController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in _: UITableView) -> Int { sections.count }
    func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].rows.count }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let title = sections[section].title else { return nil }
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: SearchSectionHeaderView.reuseIdentifier) as! SearchSectionHeaderView
        header.configure(title: title)
        return header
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
        case let .action(title, icon, accessibilityID, _):
            return actionCell(title, icon: icon, isMessage: false, accessibilityID: accessibilityID)
        case let .message(message):
            return actionCell(message, icon: nil, isMessage: true, accessibilityID: nil)
        case let .loading(title):
            return loadingCell(title)
        }
    }

    private func loadingCell(_ title: String) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.backgroundColor = .systemBackground
        cell.selectionStyle = .none
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = title
        cell.accessibilityIdentifier = "search.loadingOnline"

        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        spinner.setContentHuggingPriority(.required, for: .horizontal)

        let label = UILabel()
        label.text = title
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [spinner, label])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(stack)

        let column = SearchReadingColumn.addGuide(to: cell.contentView)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -12),
        ])
        return cell
    }

    private func actionCell(_ title: String, icon: String?, isMessage: Bool, accessibilityID: String?) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.backgroundColor = .systemBackground
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = title
        cell.accessibilityIdentifier = accessibilityID
        cell.accessibilityTraits = isMessage ? .staticText : .button
        if isMessage { cell.selectionStyle = .none }

        let label = UILabel()
        label.text = title
        label.numberOfLines = 0
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = isMessage ? .secondaryLabel : .accent

        var arranged: [UIView] = []
        if let icon, !isMessage {
            let symbolConfig = UIImage.SymbolConfiguration(textStyle: .body)
            let imageView = UIImageView(image: UIImage(systemName: icon, withConfiguration: symbolConfig))
            imageView.tintColor = .accent
            imageView.contentMode = .scaleAspectFit
            imageView.setContentHuggingPriority(.required, for: .horizontal)
            imageView.setContentCompressionResistancePriority(.required, for: .horizontal)
            arranged.append(imageView)
        }
        arranged.append(label)

        let stack = UIStackView(arrangedSubviews: arranged)
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(stack)

        let column = SearchReadingColumn.addGuide(to: cell.contentView)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -12),
        ])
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
        case let .action(_, _, _, run):
            run()
        case .message, .loading:
            break
        }
    }

    #if !targetEnvironment(macCatalyst)
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard scrollView === tableView, !browsing, scrollView.isDragging || scrollView.isDecelerating else { return }
            results?.position = resultsOffset
            if isSubmitted { submitted = results }
        }

        func scrollViewDidChangeAdjustedContentInset(_ scrollView: UIScrollView) {
            guard scrollView === tableView else { return }
            let newTop = scrollView.adjustedContentInset.top
            let oldTop = lastTableTopInset
            lastTableTopInset = newTop
            guard !browsing, oldTop != newTop, !scrollView.isDragging, !scrollView.isDecelerating else { return }
            let logicalOffset = results?.position ?? (oldTop > 0 ? max(0, scrollView.contentOffset.y + oldTop) : 0)
            applyResultsOffset(logicalOffset)
        }
    #endif
}

private final class SearchSurface: UIView, KeepsKeyboardOnTap {
    var windowChanged: ((Bool) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        windowChanged?(window != nil)
    }
}

private final class SearchSectionHeaderView: UITableViewHeaderFooterView {
    static let reuseIdentifier = "SearchSectionHeaderView"

    private let titleLabel = UILabel()

    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        automaticallyUpdatesBackgroundConfiguration = false
        var background = UIBackgroundConfiguration.clear()
        background.backgroundColor = .systemBackground
        backgroundConfiguration = background

        titleLabel.textColor = .secondaryLabel
        titleLabel.font = .preferredFont(forTextStyle: .footnote)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits.insert(.header)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(titleLabel)

        let column = SearchReadingColumn.addGuide(to: contentView)
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            titleLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            titleLabel.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: column.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(title: String) {
        titleLabel.text = title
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
#endif
