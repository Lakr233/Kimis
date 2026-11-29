//
//  Note.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/21.
//

import Foundation
import Module

extension Note {
    static let missingNoteId = "__missing_note__"

    static let missingDataHolder: Note = .init(
        noteId: missingNoteId,
        url: nil,
        date: .init(timeIntervalSince1970: 0),
        text: NSLocalizedString("This note is unavailable.", comment: "Placeholder text shown when note data cannot be loaded"),
        visibility: "public",
        userId: "__missing_note_user_id__",
    )
}
