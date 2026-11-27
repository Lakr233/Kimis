//
//  TextParser+RegEx.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/16.
//

import Foundation

extension TextParser {
    enum RegEx: String, CaseIterable {
        case username = #"(?<=(^|\s))@([A-Za-z0-9_])+(?=($|\s))"#
        case unifiedUsername = #"@([A-Za-z0-9_])+?@([A-Za-z0-9\-\.]+)\.([A-Za-z]+)(?=($|\s))"#

        case emoji = #":[A-Za-z0-9._]+:"#
        case hashtag = #"#[\u4E00-\u9FCCA-Za-z0-9_\.]+"#
        case repliesMentionPrefix = #"^((@([A-Za-z0-9_])+?@([A-Za-z0-9\-\.]+)\.([A-Za-z]+)) )+"#
        case mail = #"[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,6}"#
        case link = #"https?:\/\/(www\.)?[-a-zA-Z0-9@:%._\+~#=]{1,256}\.[a-zA-Z0-9]{1,6}\b([-a-zA-Z0-9@:%_\+.~#?&,//=]*)"#
        case idna = #"(xn--)(--)*[a-z0-9]+[^. ]"#

        case dollarAttribute = #"\$\[.+ .+\]"#

        case markdownAttachment = #"\[([^\]]*?)\]\(([^)]*?)\)"#
        case markdownImage = #"!\[((?:\\[^\r\n]|[^\[\]\\\r\n])*)\]\([ \t]*(?:<([^<>\s\\]+)>|((?:[^\s()<>\\]|\([^\s()<>\\]*\))+))(?:[ \t]+(?:"[^"\r\n]*"|'[^'\r\n]*'))?[ \t]*\)"#
        case markdownImageCode = #"^[ \t]*`{3,}[^\r\n]*(?:\R[\s\S]*?(?:^[ \t]*`{3,}[ \t]*(?=\r?$)|\z)|\z)|(?<!`)(`+)(?!`)[^\r\n]*?(?<!`)\1(?!`)"#
        case markdownBold = #"\*\*(.+?)\*\*(?!\*)"#
        case markdownStrikethrough = #"\~\~(.+?)\~\~(?!\~)"#
        case markdownMonospaceInline = #"`.+?`"#
        case markdownMonospaceMultiLine = #"```((.|\n)*?)```"#
        case markdownQuote = #"^>.+$"#
    }
}
