//
//  AppTask.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/14.
//

import BackgroundTasks
import Foundation
import UIKit

enum AppTask: String, CaseIterable, Codable {
    static let queue = DispatchQueue(label: "wiki.qaq.bgtask")

    // MARK: Fetch Notification

    case fetchNotifications = "bgfetch.notifications"
    static func scheduleFetchNotifications() {
        let request = BGAppRefreshTaskRequest(identifier: AppTask.fetchNotifications.rawValue)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
            print("[*] success fully scheduled task \(AppTask.fetchNotifications.rawValue)")
        } catch {
            print("[?] could not schedule app refresh: \(error)")
        }
    }

    static func handleFetchNotifications(task: BGAppRefreshTask) {
        assert(!Thread.isMainThread)
        print("[*] background task started for \(#function)")
        updateAndPostNotifications()
        task.setTaskCompleted(success: true)
    }
}

private extension AppTask {
    static func updateAndPostNotifications() {
        guard let source = Account.shared.source else {
            return
        }
        let sem = DispatchSemaphore(value: 0)
        source.notifications.fetchNotification(direction: .new) {
            sem.signal()
        }
        sem.wait()
        let notifications = source.notifications.obtainPendingNotificaitonsForPost()
        source.notifications.markPosted()

        print("[*] preparing \(notifications.count) notifications")
        let parser = TextParser()

        for notification in notifications {
            let user = notification.actor(in: source)
            let actor = user.map { parser.trimToPlainText(from: $0.name) } ?? ""
            let content = UNMutableNotificationContent()
            // Keep account/app details in the signed-in list; system previews use the event label.
            if actor.isEmpty || notification.type == .chatRoomInvitationReceived {
                content.title = notification.type.title
            } else {
                content.title = notification.type.pushTitle(userName: actor)
            }
            content.body = notification.notePreview(in: source, parser: parser, forBanner: true).string
            content.sound = .default
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request)
        }
    }
}
