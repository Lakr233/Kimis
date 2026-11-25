//
//  Module+Post.swift
//
//
//  Created by Lakr Aream on 2023/1/2.
//

import Foundation

public struct NMPost: Codable {
    // notes/create allows omitted fields, but rejects JSON null for its ID arrays.
    public var text: String?
    public var fileIds: [String]?
    public var poll: Poll?
    public var cw: String?
    public var localOnly: Bool = false
    public var visibility: String = "public"
    public var visibleUserIds: [String]?

    public struct Poll: Codable {
        public var expiresAt: Int? // Unix timestamp in milliseconds
        public var choices: [String]
        public var multiple: Bool

        public init(expiresAt: Int?, choices: [String], multiple: Bool) {
            self.expiresAt = expiresAt
            self.choices = choices
            self.multiple = multiple
        }
    }

    public init(
        text: String?,
        fileIds: [String]?,
        poll: NMPost.Poll?,
        cw: String?,
        localOnly: Bool = false,
        visibility: String = "public",
        visibleUserIds: [String]?,
    ) {
        self.text = text
        self.fileIds = fileIds
        self.poll = poll
        self.cw = cw
        self.localOnly = localOnly
        self.visibility = visibility
        self.visibleUserIds = visibleUserIds
    }
}
