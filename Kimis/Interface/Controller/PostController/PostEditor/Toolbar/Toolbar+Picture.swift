//
//  Toolbar+Picture.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/10.
//

import UIKit

import AVKit
import Photos
import PhotosUI
import UniformTypeIdentifiers

extension PostEditorToolbarView {
    func createButtonsForPictureAttachment() -> [ToolItemButton] { [
        ToolItemButton(post: post, toolMenu: [
            .init(icon: .init(systemName: "camera"), text: NSLocalizedString("Camera", comment: "Toolbar menu item to capture photo or video with camera")) { _, anchor in
                AVCaptureDevice.requestAccess(for: .video) { _ in
                    withMainActor {
                        let ctrl = UIImagePickerController()
                        ctrl.allowsEditing = true
                        ctrl.sourceType = .camera
                        ctrl.mediaTypes = [UTType.movie.identifier, UTType.image.identifier]
                        ctrl.cameraCaptureMode = .photo
                        ctrl.delegate = self
                        anchor.parentViewController?.present(ctrl, animated: true)
                    }
                }
            },
            .init(icon: .init(systemName: "photo.on.rectangle"), text: NSLocalizedString("Photo Library", comment: "Toolbar menu item to pick photos from Photo Library"), action: { _, anchor in
                var config = PHPickerConfiguration(photoLibrary: .shared())
                config.selectionLimit = 16
                config.preferredAssetRepresentationMode = .current
                let controller = PHPickerViewController(configuration: config)
                controller.delegate = self
                anchor.parentViewController?.present(controller, animated: true)
            }),
        ], accessibilityLabel: NSLocalizedString("Add Photo", comment: "Accessibility label for adding a picture to a draft"), toolIcon: { _ in
            UIImage.fluent(.camera_add_filled)
        }, toolEnabled: {
            $0.attachments.count <= 32
        }),
    ] }
}

extension PostEditorToolbarView: PHPickerViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    enum ImageError: Error {
        case CompressError
    }

    static func processJPEGImageData(_ image: UIImage) throws -> Data? {
        guard let data = image.jpegData(compressionQuality: 0.75) else {
            throw ImageError.CompressError
        }
        return data
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        var resolveCompleted = false
        var resolveCanceled = false

        let sem = DispatchSemaphore(value: 0)
        var urls = [URL]()
        picker.dismiss(animated: true) {
            guard !results.isEmpty else { return }
            DispatchQueue.global().async {
                var progressAlert: UIAlertController?
                if !resolveCompleted { withMainActor {
                    let alert = UIAlertController(title: "⏳", message: NSLocalizedString("Exporting selected items…", comment: "Progress alert message while preparing selected photos/files"), preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Generic cancel button"), style: .cancel) { _ in
                        resolveCanceled = true
                    })
                    self.parentViewController?.present(alert, animated: true)
                    progressAlert = alert
                } }
                sem.wait()
                guard !urls.isEmpty, !resolveCanceled else { return }
                withMainActor {
                    if let alert = progressAlert {
                        alert.dismiss(animated: true) {
                            self.resolveFilesAndUpload(at: urls)
                        }
                    } else {
                        self.resolveFilesAndUpload(at: urls)
                    }
                }
            }
        }

        DispatchQueue.global().async {
            defer {
                resolveCompleted = true
                sem.signal()
            }
            for item in results where !resolveCanceled {
                let provider = item.itemProvider
                let objectSem = DispatchSemaphore(value: 0)
                // Ask for the concrete representation instead of round-tripping
                // through UIImage/JPEG, which discards transparency and animation.
                let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
                let imageType = types.first { $0.conforms(to: .image) && $0 != .image }
                let type = imageType ?? types.first { $0.conforms(to: .movie) } ?? .data
                provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                    defer { objectSem.signal() }
                    guard let url else { return }
                    let tempDir = temporaryDirectory
                        .appendingPathComponent("PhotoLibrary")
                        .appendingPathComponent(UUID().uuidString)
                    let tempFile: URL
                    if let imageType {
                        // Keep the existing non-identifying Photos upload name, but
                        // use the extension of the chosen representation, not .jpeg.
                        let ext = imageType.preferredFilenameExtension ?? url.pathExtension
                        let name = tempDir.appendingPathComponent(UUID().uuidString)
                        tempFile = ext.isEmpty ? name : name.appendingPathExtension(ext)
                    } else {
                        tempFile = tempDir.appendingPathComponent(url.lastPathComponent)
                    }
                    do {
                        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                        try FileManager.default.copyItem(at: url, to: tempFile)
                        urls.append(tempFile)
                    } catch {
                        print("[E] unable to copy selected photo library item: \(error.localizedDescription)")
                    }
                }
                objectSem.wait()
            }
            if !resolveCanceled, urls.count != results.count {
                presentError(
                    String.localizedStringWithFormat(
                        NSLocalizedString("%lld items failed to load", comment: "Error toast when some selected photos or files failed to load"),
                        Int64(abs(results.count - urls.count)),
                    ),
                )
            }
        }
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true) {
            var itemUrl: URL?

            if itemUrl == nil,
               let image = info[.editedImage] as? UIImage ?? info[.originalImage] as? UIImage
            {
                let tempDir = temporaryDirectory
                    .appendingPathComponent("Camera")
                try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                let tempFile = tempDir
                    .appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension("jpeg")
                try? Self.processJPEGImageData(image)?.write(to: tempFile)
                itemUrl = tempFile
            }
            if itemUrl == nil,
               let url = info[.mediaURL] as? URL
            {
                itemUrl = url
            }

            guard let url = itemUrl, FileManager.default.fileExists(atPath: url.path) else {
                return
            }
            print("[*] image picker resolving media files at \(url)")

            self.resolveFilesAndUpload(at: [url])
        }
    }
}
