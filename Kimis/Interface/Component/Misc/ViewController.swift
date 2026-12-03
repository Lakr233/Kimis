//
//  ViewController.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/18.
//

import Combine
import Source
import UIKit

class ViewController: UIViewController {
    weak var source: Source? = Account.shared.source
    var cancellable: Set<AnyCancellable> = []

    #if targetEnvironment(macCatalyst)
        // Cache per page: revisiting it must not recreate publisher-backed indicators or actions.
        lazy var macSupplementaryView: (view: UIView, width: CGFloat)? = {
            guard let page = self as? LLNavControllerAttachable,
                  let width = page.determineRightBarWidth(), let view = page.createRightBarView()
            else { return nil }
            return (view, width)
        }()

        override var title: String? {
            didSet { (navigationController?.parent as? LLNavController)?.macPageTitleDidChange(self) }
        }
    #endif

    override func viewDidLoad() {
        super.viewDidLoad()
        platformSetup()
    }
}
