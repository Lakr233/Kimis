//
//  HashtagTrendController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/27.
//

import Combine
import Source
import UIKit

class HashtagTrendController: ViewController {
    private lazy var trendingList = TrendingList(source: source)
    let refreshControl = UIRefreshControl()
    var usesReadableContentWidth = false

    init() {
        super.init(nibName: nil, bundle: nil)
        title = NSLocalizedString("Trending", comment: "Navigation title and section header for trending content")
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let scrollView = trendingList.scrollView
        view.addSubview(scrollView)
        let widthGuide = usesReadableContentWidth && traitCollection.userInterfaceIdiom != .phone
            ? view.readableContentGuide
            : view.safeAreaLayoutGuide
        scrollView.snp.makeConstraints { make in
            make.top.bottom.equalToSuperview()
            make.leading.trailing.equalTo(widthGuide)
        }

        scrollView.refreshControl = refreshControl
        refreshControl.addTarget(self, action: #selector(refreshControlValue), for: .valueChanged)

        source?.trending.populateTrending()
    }

    @objc func refreshControlValue() {
        withMainActor(delay: 1.0) {
            self.refreshControl.endRefreshing()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.source?.trending.populateTrending()
            presentMessage(NSLocalizedString("Trending Hashtags Updated", comment: "Toast shown after refreshing trending hashtags"))
        }
    }
}

extension HashtagTrendController: LLNavControllerAttachable, LLNavScrollableRoot {
    var rootHeaderScrollView: UIScrollView { trendingList.scrollView }

    func createRightBarView() -> UIView? {
        @DefaultButton(icon: .fluent(.search_filled))
        var button: UIButton
        button.imageView?.tintColor = .accent
        button.snp.makeConstraints { make in
            make.width.equalTo(30)
        }
        button.addTarget(self, action: #selector(openSearch), for: .touchUpInside)
        return button
    }

    func determineRightBarWidth() -> CGFloat? {
        30
    }

    @objc func openSearch() {
        ControllerRouting.pushing(tag: .search, referencer: self, associatedData: nil)
    }
}
