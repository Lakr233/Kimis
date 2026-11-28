//
//  AttachmentDrivePicker+Thumbnail.swift
//  Kimis
//

import SDWebImage
import Source
import UIKit

extension AttachmentDrivePicker {
    enum Thumbnail {
        // Drive tiles top out at ~145 pt. A fixed bucket also prevents duplicate
        // cached images when rotating or resizing the window.
        private static let pixelSize = CGSize(width: 384, height: 384)
        private static let maximumDownloadSize = 8 * 1024 * 1024
        private static let manager: SDWebImageManager = {
            let cache = SDImageCache(namespace: "drive-thumbnails-v1")
            cache.config.maxMemoryCost = 12 * 1024 * 1024
            cache.config.maxMemoryCount = 64
            cache.config.shouldUseWeakMemoryCache = false

            let config = SDWebImageDownloaderConfig()
            config.maxConcurrentDownloads = 2
            let session = URLSessionConfiguration.ephemeral
            session.urlCache = nil
            config.sessionConfiguration = session
            return SDWebImageManager(cache: cache, loader: SDWebImageDownloader(config: config))
        }()

        static func remoteURL(_ url: URL?) -> URL? {
            guard let url, let scheme = url.scheme?.lowercased(),
                  scheme == "https" || scheme == "http", url.host != nil
            else { return nil }
            return url
        }

        static func originalURL(_ attachment: Attachment) -> URL? {
            guard attachment.contentType.lowercased().hasPrefix("image/"),
                  (1 ... maximumDownloadSize).contains(attachment.contentSize)
            else { return nil }
            return remoteURL(attachment.url)
        }

        static func load(_ url: URL, completion: @escaping (UIImage?) -> Void) -> SDWebImageCombinedOperation? {
            let responseModifier = SDWebImageDownloaderResponseModifier { response in
                response.expectedContentLength > Int64(maximumDownloadSize) ? nil : response
            }
            return manager.loadImage(
                with: url,
                options: [.decodeFirstFrameOnly, .retryFailed],
                context: [
                    .imageThumbnailPixelSize: NSValue(cgSize: pixelSize),
                    .queryCacheType: SDImageCacheType.memory.rawValue,
                    .storeCacheType: SDImageCacheType.memory.rawValue,
                    .originalQueryCacheType: SDImageCacheType.none.rawValue,
                    .originalStoreCacheType: SDImageCacheType.none.rawValue,
                    .downloadResponseModifier: responseModifier,
                ],
                progress: nil,
            ) { image, _, _, _, finished, _ in
                if finished { completion(image) }
            }
        }
    }
}
