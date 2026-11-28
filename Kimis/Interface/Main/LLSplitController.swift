//
//  LLSplitController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/2.
//

import UIKit

private let kSeparatorWidth: CGFloat = 1

class LLSplitController: ViewController {
    let leftController: UIViewController
    let leftControllerMinWidth: CGFloat
    private let makeRightController: () -> UIViewController
    private lazy var rightController = makeRightController()
    private let showsRightPanel: Bool
    let rightControllerWidth: CGFloat

    let separator: UIView = {
        let view = UIView()
        view.backgroundColor = .separator
        return view
    }()

    var showSeparator: Bool = true {
        didSet { updateViewConstraints() }
    }

    init(
        left: UIViewController,
        right: @autoclosure @escaping () -> UIViewController,
        leftMinWidth: CGFloat = 550,
        rightWidth: CGFloat = 350,
        showsRightPanel: Bool = true,
    ) {
        leftController = left
        leftControllerMinWidth = leftMinWidth
        makeRightController = right
        rightControllerWidth = rightWidth
        self.showsRightPanel = showsRightPanel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChildViewController(leftController, toContainerView: view)
        title = leftController.title
        if showsRightPanel {
            view.addSubview(separator)
        } else {
            leftController.view.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setupConstraints()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        setupConstraints()
    }

    func setupConstraints() {
        guard showsRightPanel else { return }
        if view.size.width > leftControllerMinWidth + rightControllerWidth {
            setupLargeLayout()
        } else {
            setupCompactLayout()
        }
    }

    private func setupLargeLayout() {
        addChildViewController(rightController, toContainerView: view)
        rightController.view.snp.remakeConstraints { make in
            make.top.right.bottom.equalToSuperview()
            make.width.equalTo(rightControllerWidth)
        }
        separator.isHidden = !showSeparator
        separator.snp.remakeConstraints { make in
            make.width.equalTo(showSeparator ? kSeparatorWidth : 0)
            make.top.bottom.equalToSuperview()
            make.right.equalTo(rightController.view.snp.left)
        }
        leftController.view.snp.remakeConstraints { make in
            make.left.top.bottom.equalToSuperview()
            make.right.equalTo(separator.snp.left)
        }
    }

    private func setupCompactLayout() {
        rightController.view.snp.removeConstraints()
        rightController.removeViewAndControllerFromParentViewController()
        leftController.view.snp.remakeConstraints { make in
            make.edges.equalTo(self.view)
        }
        separator.snp.removeConstraints()
        separator.isHidden = true
    }
}
