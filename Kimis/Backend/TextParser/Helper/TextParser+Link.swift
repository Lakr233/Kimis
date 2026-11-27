//
//  TextParser+Link.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/10.
//

import Foundation
import IDNA
import UIKit

extension TextParser {
    private func appendingColorAndLinkAttributeForURL(withinString string: NSMutableAttributedString, color: UIColor, compactLongLink: Bool = false) {
        enumeratedModifyingWithRegex(withinString: string, matching: .link) { string in
            // Markdown/MFM links already have an authored label and destination.
            var hasLink = false
            string.enumerateAttribute(.link, in: string.full) { value, _, stop in
                if value != nil {
                    hasLink = true
                    stop.pointee = true
                }
            }
            guard !hasLink, let url = URL(string: string.string) else { return nil }

            var modifier = string.string
            if compactLongLink {
                let prefix = modifier.hasPrefix("https://") ? "https://" : "http://"
                modifier.removeFirst(prefix.count)
                if modifier.count > 20, let host = url.host, !host.isEmpty {
                    modifier = "\(host)/…"
                }
            }
            var attributeBuilder = string.attributes
            attributeBuilder[.foregroundColor] = color
            attributeBuilder[.link] = url.absoluteString
            modifier = modifier.removingPercentEncoding ?? modifier
            let result = NSMutableAttributedString(string: modifier, attributes: attributeBuilder)
            decodingIDNAIfNeeded(modifyingStringInPlace: result)
            return result
        }
    }

    func replaceAttributeForLinks(with string: NSMutableAttributedString) {
        appendingColorAndLinkAttributeForURL(withinString: string, color: color.highlight, compactLongLink: options.compactPreview)
    }
}
