//
//  UploadRequest.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/11.
//

import Combine
import UIKit

extension AttachUploadController {
    class UploadRequest: Identifiable, Hashable, Equatable {
        var id: Int { hashValue }
        weak var source: Source? = Account.shared.source

        let assetFile: URL

        enum Status {
            case pending
            case uploading
            case done
            case failed(error: String)
        }

        var status: Status {
            if attachment?.attachId != nil { return .done }
            if let error { return .failed(error: error) }
            if associatedUrlTask != nil { return .uploading }
            return .pending
        }

        private(set) var error: String?
        private(set) var progress: Double = 0
        private(set) var attachment: Attachment?

        var completed: Bool { attachment?.attachId != nil }

        let updated = CurrentValueSubject<Bool, Never>(true)

        // Main-queue state. An attempt exists from scheduling through completion,
        // even while waiting for a semaphore or preparing the upload body.
        private var activeAttempt: UUID?
        private var associatedUrlTask: URLSessionDataTask?
        private var canceled = false

        init(assetFile: URL, progress: Double = 0, attachment: Attachment? = nil) {
            self.assetFile = assetFile
            self.progress = progress
            self.attachment = attachment
            updated.send(true)
        }

        static func == (lhs: UploadRequest, rhs: UploadRequest) -> Bool {
            lhs.hashValue == rhs.hashValue
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(assetFile)
            hasher.combine(progress)
            hasher.combine(attachment)
        }
    }
}

extension AttachUploadController.UploadRequest {
    func startUploading(sem: DispatchSemaphore? = nil) {
        withMainActor {
            self.scheduleUpload(sem: sem)
        }
    }

    private func scheduleUpload(sem: DispatchSemaphore?) {
        guard let source, !completed, activeAttempt == nil else { return }
        // Cancellation may beat the controller's background batch scheduling.
        // A manual retry (without the batch semaphore) can still start a new attempt.
        guard !canceled || sem == nil else { return }

        let attempt = UUID()
        activeAttempt = attempt
        let url = assetFile
        error = nil
        progress = 0
        updated.send(true)

        DispatchQueue.global().async {
            sem?.wait()
            defer { sem?.signal() }
            guard DispatchQueue.main.sync(execute: { self.activeAttempt == attempt }) else { return }

            var preparationError: String?
            let attachment = source.req.requestDriveFileCreate(asset: url, onPreparationError: { message in
                preparationError = message
            }, setTask: { task in
                // The network layer resumes the task as soon as this callback returns.
                DispatchQueue.main.sync {
                    if self.activeAttempt == attempt {
                        self.associatedUrlTask = task
                    } else {
                        task.cancel()
                    }
                }
            }, setProgress: { progress in
                withMainActor {
                    guard self.activeAttempt == attempt else { return }
                    self.progress = progress
                    self.updated.send(true)
                }
            })
            withMainActor {
                guard self.activeAttempt == attempt else { return }
                self.activeAttempt = nil
                self.associatedUrlTask = nil
                self.progress = attachment == nil ? 0 : 1
                self.attachment = attachment
                self.error = attachment == nil ? preparationError ?? "" : nil
                if let preparationError { presentError(preparationError) }
                self.updated.send(true)
            }
        }
    }

    func cancelUpload() {
        if Thread.isMainThread {
            cancelOnMain()
        } else {
            DispatchQueue.main.sync { self.cancelOnMain() }
        }
    }

    private func cancelOnMain() {
        canceled = true
        activeAttempt = nil
        associatedUrlTask?.cancel()
        associatedUrlTask = nil
    }
}

extension AttachUploadController.UploadRequest.Status {
    var title: String {
        switch self {
        case .pending: NSLocalizedString("Pending", comment: "Upload queue status when waiting to start")
        case .uploading: NSLocalizedString("Uploading…", comment: "Upload queue status while uploading")
        case .done: NSLocalizedString("Uploaded", comment: "Upload queue status after upload finishes")
        case .failed: NSLocalizedString("Failed", comment: "Upload queue status when upload fails")
        }
    }

    var color: UIColor? {
        switch self {
        case .failed: .systemPink
        default: nil
        }
    }

    var icon: UIImage? {
        switch self {
        case .done: .init(systemName: "checkmark.circle.fill")
        case .failed: .init(systemName: "xmark.circle.fill")
        default: nil
        }
    }

    var iconColor: UIColor {
        switch self {
        case .failed: .systemPink
        default: .accent
        }
    }
}
