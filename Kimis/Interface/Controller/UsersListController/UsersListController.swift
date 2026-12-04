//
//  UsersListController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/12/30.
//

import Combine
import Source
import UIKit

class UsersListController: ViewController {
    let collectionView = DiscoverCollectionView()
    private var users: [UserProfile] = [] {
        didSet {
            collectionView.footerText = users.isEmpty
                ? NSLocalizedString("No Users", comment: "Empty state footer when a user list is empty")
                : String.localizedStringWithFormat(NSLocalizedString("%lld users", comment: "Pluralized count of users"), Int64(users.count))
            if users != oldValue { collectionView.reloadData() }
        }
    }
    private static let userReuseIdentifier = "PopularUserCell"
    @Published var isLoading: Bool = false

    let refreshBarItem = UIView()

    @DefaultButton(icon: .fluent(.arrow_counterclockwise_filled))
    var refreshButton: UIButton

    let refreshIndicator: UIActivityIndicatorView = {
        let view = UIActivityIndicatorView()
        view.hidesWhenStopped = true
        view.isHidden = true
        return view
    }()

    init() {
        super.init(nibName: nil, bundle: nil)

        title = NSLocalizedString("Users", comment: "Navigation title for popular users list")

        collectionView.footerText = NSLocalizedString("No Users", comment: "Empty state footer when a user list is empty")
        collectionView.register(PopularUserCell.self, forCellWithReuseIdentifier: Self.userReuseIdentifier)
        collectionView.delegate = self
        collectionView.dataSource = self
        view.addSubview(collectionView)
        collectionView.snp.makeConstraints { make in
            make.top.bottom.equalToSuperview()
            // respect the horizontal safe area (status bar column and vertical bars on iPhone Duo)
            make.leading.trailing.equalTo(view.safeAreaLayoutGuide)
        }

        #if !targetEnvironment(macCatalyst)
            refreshBarItem.addSubview(refreshButton)
            refreshBarItem.addSubview(refreshIndicator)
            refreshBarItem.snp.makeConstraints { make in
                make.width.equalTo(30)
                make.height.equalTo(30).priority(.low)
            }

            refreshButton.imageView?.tintColor = .accent
            refreshButton.snp.makeConstraints { make in
                make.width.equalTo(30)
            }
            refreshButton.addTarget(self, action: #selector(refreshItems), for: .touchUpInside)
            refreshButton.snp.makeConstraints { $0.edges.equalToSuperview() }
            refreshIndicator.snp.makeConstraints { $0.center.equalToSuperview() }
        #endif

        $isLoading
            .debounce(for: .seconds(0.1), scheduler: DispatchQueue.global())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isLoading in
                guard let self else { return }
                collectionView.isUpdating = isLoading
                if isLoading {
                    refreshIndicator.startAnimating()
                    refreshIndicator.isHidden = false
                    refreshButton.isHidden = true
                } else {
                    refreshButton.isHidden = false
                    refreshIndicator.stopAnimating()
                    refreshIndicator.isHidden = true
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
        refreshItems()
    }

    @objc func refreshItems() {
        guard let source else { return }
        isLoading = true
        DispatchQueue.global().async {
            defer { withMainActor {
                self.isLoading = false
            } }

            let users = source.req.requestForUsers(limit: 50)
                .filter { profile in
                    if source.isTextMuted(text: profile.username) { return false }
                    if source.isTextMuted(text: profile.name) { return false }
                    if source.isTextMuted(text: profile.description) { return false }
                    return true
                }
            withMainActor { self.users = users }
        }
    }
}

extension UsersListController: UICollectionViewDataSource, UICollectionViewDelegate {
    func collectionView(_: UICollectionView, numberOfItemsInSection _: Int) -> Int {
        users.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: Self.userReuseIdentifier, for: indexPath) as! PopularUserCell
        let user = users[indexPath.item]
        cell.configure(user: user)
        cell.onSelect = { [weak self] in
            guard let self else { return }
            ControllerRouting.pushing(tag: .user, referencer: self.collectionView, associatedData: user.userId)
        }
        return cell
    }

    func collectionView(_: UICollectionView, viewForSupplementaryElementOfKind _: String, at indexPath: IndexPath) -> UICollectionReusableView {
        collectionView.footer(at: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        (collectionView.cellForItem(at: indexPath) as? PopularUserCell)?.onSelect?()
    }
}
