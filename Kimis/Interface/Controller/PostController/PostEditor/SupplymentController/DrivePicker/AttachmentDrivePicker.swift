//
//  AttachmentDrivePicker.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/9.
//

import Combine
import Source
import UIKit

class AttachmentDrivePicker: ViewController {
    let post: Post

    enum Section { case main }

    typealias DataSource = UICollectionViewDiffableDataSource<Section, String>
    typealias Snapshot = NSDiffableDataSourceSnapshot<Section, String>
    typealias DriveItem = Source.NetworkWrapper.DriveFilePage.Item

    var dataSource: DataSource?
    private(set) var items: [String: DriveItem] = [:]
    private(set) var pagination = DrivePickerPagination()
    private(set) var thumbnailsEnabled = false

    var selection: [String: Attachment] = [:] {
        didSet { updateTitle() }
    }

    @Published private(set) var loading = false
    let collectionView: UICollectionView
    let refreshControl = UIRefreshControl()
    let indicator: UIActivityIndicatorView = .init(frame: .zero)

    init(post: Post) {
        self.post = post

        let layout = AlignedCollectionViewFlowLayout(
            horizontalAlignment: .justified,
            verticalAlignment: .center,
        )
        collectionView = .init(frame: .zero, collectionViewLayout: layout)

        super.init(nibName: nil, bundle: nil)

        dataSource = makeDataSource()
        resetSnapshot()
        collectionView.register(AttachmentCell.self, forCellWithReuseIdentifier: AttachmentCell.cellId)
        collectionView.dataSource = dataSource
        collectionView.delegate = self
        collectionView.refreshControl = refreshControl
        refreshControl.addTarget(self, action: #selector(refreshControllerTrigged), for: .valueChanged)
        collectionView.register(
            LoadMoreFooterButton.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter,
            withReuseIdentifier: LoadMoreFooterButton.cellId,
        )

        $loading
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] output in
                if output {
                    self?.indicator.startAnimating()
                } else {
                    self?.indicator.stopAnimating()
                }
            }
            .store(in: &cancellable)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        updateTitle()

        collectionView.backgroundColor = .clear
        view.addSubview(collectionView)
        collectionView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        navigationItem.leftBarButtonItems = [
            .init(
                title: L10n.text("Cancel"),
                style: .plain,
                target: self,
                action: #selector(cancelButtonTapped),
            ),
        ]
        navigationItem.rightBarButtonItems = [
            .init(
                title: L10n.text("Done"),
                style: .done,
                target: self,
                action: #selector(doneButtonTapped),
            ),
            .init(customView: indicator),
        ]
    }

    func updateTitle() {
        if selection.isEmpty {
            title = L10n.text("Drive File")
        } else {
            title = "Drive File - (\(selection.count))"
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        thumbnailsEnabled = true
        collectionView.visibleCells.compactMap { $0 as? AttachmentCell }.forEach { $0.startThumbnail() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if pagination.cursor == nil { loadMore() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        thumbnailsEnabled = false
        collectionView.visibleCells.compactMap { $0 as? AttachmentCell }.forEach { $0.stopThumbnail() }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let bounds = view.bounds
        let padding = IH.preferredPadding(usingWidth: bounds.width)
        collectionView.contentInset = .init(horizontal: padding, vertical: padding)
        collectionView.collectionViewLayout.invalidateLayout()
    }

    @objc func cancelButtonTapped() {
        if selection.isEmpty {
            dismiss()
            return
        }
        let alert = UIAlertController(title: "⚠️", message: L10n.text("Are you sure you want to go back?"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.text("Go Back"), style: .destructive, handler: { _ in
            self.dismiss()
        }))
        alert.addAction(UIAlertAction(title: L10n.text("Cancel"), style: .cancel))
        present(alert, animated: true)
    }

    @objc func doneButtonTapped() {
        if !selection.isEmpty {
            post.attachments.append(contentsOf: selection.values)
        }
        dismiss()
    }

    func dismiss() {
        if let nav = navigationController {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc func refreshControllerTrigged() {
        guard !loading, source != nil else {
            refreshControl.endRefreshing()
            return
        }
        // Keep the current data and selection visible until a refresh succeeds.
        requestPage(refreshing: true)
    }

    @objc func loadMore() {
        guard pagination.hasMore else { return }
        requestPage(refreshing: false)
    }

    private func requestPage(refreshing: Bool) {
        guard let source, !loading else { return }
        let cursor = refreshing ? nil : pagination.cursor
        loading = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let page = source.req.requestDriveFilePage(untilId: cursor)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.finishPage(page, refreshing: refreshing)
            }
        }
    }

    private func finishPage(_ page: Source.NetworkWrapper.DriveFilePage?, refreshing: Bool) {
        defer {
            loading = false
            refreshControl.endRefreshing()
        }
        guard let page else {
            pagination.didFail()
            return
        }

        var snapshot: Snapshot
        if refreshing {
            items.removeAll()
            pagination = DrivePickerPagination()
            snapshot = Snapshot()
            snapshot.appendSections([.main])
        } else {
            guard let dataSource else { return }
            snapshot = dataSource.snapshot()
        }
        let previouslyHasMore = pagination.hasMore
        pagination.didLoad(nextCursor: page.nextCursor)
        var inserted: [String] = []
        for item in page.items {
            let id = item.attachment.attachId
            guard items[id] == nil else { continue }
            items[id] = item
            inserted.append(id)
        }
        if refreshing || !inserted.isEmpty {
            snapshot.appendItems(inserted, toSection: .main)
            if refreshing {
                // Some IDs survive a refresh but their metadata may have changed.
                dataSource?.applySnapshotUsingReloadData(snapshot)
            } else {
                dataSource?.apply(snapshot, animatingDifferences: false)
            }
        }
        if refreshing || previouslyHasMore != pagination.hasMore {
            collectionView.collectionViewLayout.invalidateLayout()
        }
    }
}
