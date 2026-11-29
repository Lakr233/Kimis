//
//  ImagePreviewExport.swift
//  Kimis
//

import ImageIO
import Photos
import UIKit
import UniformTypeIdentifiers

extension ImagePreviewController {
    func exportImage(data: Data?, fallback: UIImage?, save: Bool, anchor: UIView) {
        guard presentedViewController == nil else { return }
        guard let data else {
            // An inline body image can be decoded and still have no cached bytes.
            if let fallback, !save { shareImage(fallback, anchor: anchor) }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak anchor] in
            let source = CGImageSourceCreateWithData(data as CFData, nil)
            let type = source.flatMap { CGImageSourceGetType($0) }.flatMap { UTType($0 as String) }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(type?.preferredFilenameExtension ?? "image")
            let written = (try? data.write(to: url, options: .atomic)) != nil
            withMainActor { [weak self, weak anchor] in
                guard let self, let anchor, self.viewIfLoaded?.window != nil,
                      !self.isBeingDismissed, self.presentedViewController == nil else {
                    if written { try? FileManager.default.removeItem(at: url) }
                    return
                }
                guard written else {
                    self.showExportResult(NSLocalizedString("Unable to load data", comment: "Error toast when image preview data cannot be loaded"))
                    return
                }
                if save {
                    self.saveImage(at: url)
                } else {
                    self.shareImage(url, anchor: anchor)
                }
            }
        }
    }

    private func shareImage(_ item: Any, anchor: UIView) {
        let activity = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = anchor
        activity.popoverPresentationController?.sourceRect = anchor.bounds
        if let url = item as? URL {
            activity.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: url) }
        }
        present(activity, animated: true)
    }

    private func saveImage(at url: URL) {
        PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil)
        } completionHandler: { [weak self] success, _ in
            try? FileManager.default.removeItem(at: url)
            withMainActor { [weak self] in
                self?.showExportResult(success ? String(localized: "Image Saved to Photos") : String(localized: "Unable to Save Image to Photos"))
            }
        }
    }

    private func showExportResult(_ title: String) {
        guard viewIfLoaded?.window != nil, !isBeingDismissed, presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }
}
