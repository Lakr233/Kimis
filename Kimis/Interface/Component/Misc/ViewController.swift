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

    // Wide sidebar roots opt in before loading their views; keep the Duo phone layout on its safe area.
    var usesReadableContentWidth = false
    var bodyWidthGuide: UILayoutGuide {
        usesReadableContentWidth && traitCollection.userInterfaceIdiom != .phone
            ? view.readableContentGuide
            : view.safeAreaLayoutGuide
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        platformSetup()
    }
}
