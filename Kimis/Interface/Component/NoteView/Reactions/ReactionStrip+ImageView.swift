//
//  ReactionStrip+ImageView.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/24.
//

import Source
import UIKit

extension ReactionStrip {
    class ImageView: ElementBaseView {
        let url: URL
        let count: Int

        let image: UIImageView

        init(url: URL, count: Int, highlight: Bool) {
            self.url = url
            self.count = count
            image = NoteRemoteImageView(url: url)
            image.layer.magnificationFilter = .trilinear
            image.contentMode = .scaleAspectFit
            super.init(frame: .zero)
            layer.cornerRadius = IH.contentMiniItemCornerRadius
            backgroundColor = highlight
                ? UIColor.accent.withAlphaComponent(0.1)
                : UIColor.gray.withAlphaComponent(0.1)
            countView.text = "x\(count)"
            emojiContainer.addSubview(image)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            image.frame = emojiContainer.bounds
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }
}
