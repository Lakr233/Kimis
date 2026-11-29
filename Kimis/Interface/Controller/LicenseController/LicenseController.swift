//
//  LicenseController.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/21.
//

import UIKit

class LicenseController: ViewController {
    let textView = TextView(editable: false, selectable: true, disableLink: false)

    override func viewDidLoad() {
        super.viewDidLoad()
        title = NSLocalizedString("Licenses", comment: "Settings row and screen title for bundled software licenses")
        navigationItem.largeTitleDisplayMode = .never

        if let url = Bundle.main.url(forResource: "LICENSE", withExtension: nil),
           let str = try? String(contentsOfFile: url.path)
        {
            textView.text = str
        } else {
            textView.text = NSLocalizedString("License file unavailable. See the GitHub repository for details.", comment: "Fallback message when the bundled LICENSE file cannot be read")
        }

        textView.textColor = .systemBlackAndWhite
        textView.font = .monospacedSystemFont(ofSize: 14, weight: .regular)

        textView.isScrollEnabled = true
        view.addSubview(textView)
        textView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()

        let padding = IH.preferredPadding(usingWidth: view.bounds.width)
        textView.textContainerInset = UIEdgeInsets(inset: padding)
    }
}
