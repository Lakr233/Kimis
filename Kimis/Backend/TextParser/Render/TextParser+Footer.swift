//
//  TextParser+Footer.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/5/3.
//

import Foundation
import UIKit

extension TextParser {
    func formatDateFooter(withDate date: Date) -> String {
        var dateStrings = [String]()
        do {
            let timeFmt = DateFormatter()
            timeFmt.timeStyle = .short
            dateStrings.append(timeFmt.string(from: date))
        }
        do {
            let dayFmt = DateFormatter()
            dayFmt.dateStyle = .short
            dayFmt.string(from: date)
            dateStrings.append(dayFmt.string(from: date))
        }
        do { dateStrings.append(compileDateRelative(date: date)) }
        return dateStrings.joined(separator: " - ")
    }

    func compileDateFooter(withDate date: Date) -> NSMutableAttributedString {
        let preflight = NSMutableAttributedString(string: formatDateFooter(withDate: date))
        preflight.addAttributes([
            .font: getFont(size: size.foot, weight: weight.foot),
        ], range: preflight.full)
        colorize(string: preflight, color: color.secondary)
        return finalize(preflight)
    }

    func compileNoteFooter(withNote note: Note, includesDate: Bool = true) -> NSMutableAttributedString {
        var strings: [NSMutableAttributedString] = []
        if includesDate {
            strings.append(compileDateFooter(withDate: note.date))
        }
        if note.visibility.lowercased() != "public" {
            strings.append(createRestrictedVisibilityHint(size: size.foot))
        }
        guard !strings.isEmpty else { return .init() }
        let preflight = connect(strings: strings, separator: " ")
        preflight.addAttributes([
            .font: getFont(size: size.foot, weight: weight.foot),
        ], range: preflight.full)
        colorize(string: preflight, color: color.secondary)
        return finalize(preflight)
    }

    func compileVoteFooter(withPoll vote: Note.Poll) -> NSMutableAttributedString {
        var connectors: [String] = []
        connectors.append(
            vote.multiple
                ? NSLocalizedString("Multiple Choice", comment: "Poll type allowing multiple selections")
                : NSLocalizedString("Single Choice", comment: "Poll type allowing a single selection"),
        )
        if let expire = vote.expiresAt {
            connectors.append(
                String.localizedStringWithFormat(
                    NSLocalizedString("Expires %@", comment: "Poll footer expiration time; %@ is a formatted date or time"),
                    compile(date: expire),
                ),
            )
        } else {
            connectors.append(NSLocalizedString("No Expiration", comment: "Poll duration label when a poll never expires"))
        }
        connectors.append(
            String.localizedStringWithFormat(
                NSLocalizedString("%lld votes", comment: "Total number of votes cast in a poll"),
                Int64(vote.totalVotes),
            ),
        )
        let preflight = connect(strings: connectors.map { .init(string: $0) }, separator: " - ")
        preflight.addAttributes([
            .font: getFont(size: size.foot, weight: weight.foot),
        ], range: preflight.full)
        colorize(string: preflight, color: color.secondary)
        return finalize(preflight)
    }
}
