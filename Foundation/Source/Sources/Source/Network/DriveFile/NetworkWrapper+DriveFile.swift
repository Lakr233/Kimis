//
//  NetworkWrapper+DriveFile.swift
//
//
//  Created by Lakr Aream on 2023/1/11.
//

import Foundation

public extension Source.NetworkWrapper {
    struct DriveFilePage {
        public struct Item {
            public let attachment: Attachment
            public let thumbnailURL: URL?
        }

        public let items: [Item]
        // Take the cursor from the server page, before dropping unconvertible files.
        public let nextCursor: String?
    }

    func requestDriveFilePage(untilId: String? = nil) -> DriveFilePage? {
        guard let files = ctx?.network.requestDriveFilesPage(untilId: untilId) else { return nil }
        return DriveFilePage(items: files.compactMap { file in
            guard let attachment = Attachment.converting(file) else { return nil }
            return .init(attachment: attachment, thumbnailURL: file.thumbnailUrl.flatMap { URL(string: $0) })
        }, nextCursor: files.last?.id)
    }

    func requestDriveFiles(sinceId: String? = nil, untilId: String? = nil) -> [Attachment] {
        // folder support not planned
        guard let ctx else { return [] }
        let result = ctx.network.requestForDriveFiles(sinceId: sinceId, untilId: untilId)
        return result.compactMap {
            Attachment.converting($0)
        }
    }

    func requestDriveFileCreate(
        asset: URL,
        onPreparationError: ((String) -> Void)? = nil,
        setTask: ((URLSessionDataTask) -> Void)? = nil,
        setProgress: ((Double) -> Void)? = nil,
    ) -> Attachment? {
        guard let ctx else { return nil }
        let result = ctx.network.requestDriveFileCreate(asset: asset, onPreparationError: onPreparationError) { task in
            setTask?(task)
        } setProgress: { progress in
            setProgress?(progress)
        }
        if let file = result {
            return .converting(file)
        }
        return nil
    }

    func requestDriveFileUpdate(
        fileId: String,
        name: String? = nil,
        isSensitive: Bool? = nil,
        comment: String? = nil,
    ) -> Attachment? {
        guard let ctx else { return nil }
        let result = ctx.network.requestDriveFileUpdate(
            fileId: fileId,
            folderId: nil,
            name: name,
            isSensitive: isSensitive,
            comment: comment,
        )
        if let file = result {
            return .converting(file)
        }
        return nil
    }
}
