//
//  NoteOperationStrip+More.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/25.
//

import Source
import UIKit

extension NoteOperationStrip {
    func configureMoreButton() {
        moreButton.accessibilityLabel = NSLocalizedString("More", comment: "Accessibility label for more actions")
        moreButton.isEnabled = false
        moreButton.showsMenuAsPrimaryAction = true
        // UIKit keeps the menu anchored to the visible button while the state loads.
        moreButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self, let source, let noteId else {
                completion([])
                return
            }
            DispatchQueue.global().async { [weak self] in
                let state = source.req.requestNoteState(withID: noteId)
                DispatchQueue.main.async {
                    guard let self, self.noteId == noteId, self.source === source,
                          let note = self.note
                    else {
                        completion([])
                        return
                    }
                    completion(self.moreMenuSections(source: source, note: note, noteState: state))
                }
            }
        }])
    }

    private func moreMenuSections(source: Source, note: Note, noteState: Source.NetworkWrapper.NoteState) -> [UIMenu] {
        var actions = [[UIAction]]()
        if noteState.isFavorited {
            actions.append([
                UIAction(title: NSLocalizedString("Remove from Favorites", comment: "Note menu action to unfavorite a note"), image: .init(systemName: "trash")) { [weak self] _ in
                    guard let self, noteId == note.noteId, self.source === source,
                          let controller = moreButton.parentViewController
                    else { return }
                    let alert = UIAlertController(title: "⏳", message: NSLocalizedString("Sending request…", comment: "Progress alert while sending an API request"), preferredStyle: .alert)
                    DispatchQueue.global().async {
                        defer { withMainActor {
                            alert.dismiss(animated: true)
                        } }
                        source.req.requestNoteRemoveFavorite(note: note.noteId)
                    }
                    controller.present(alert, animated: true)
                },
            ])
        } else {
            actions.append([
                UIAction(title: NSLocalizedString("Add to Favorites", comment: "Note menu action to favorite a note"), image: .init(systemName: "star")) { [weak self] _ in
                    guard let self, noteId == note.noteId, self.source === source,
                          let controller = moreButton.parentViewController
                    else { return }
                    let alert = UIAlertController(title: "⏳", message: NSLocalizedString("Sending request…", comment: "Progress alert while sending an API request"), preferredStyle: .alert)
                    DispatchQueue.global().async {
                        defer { withMainActor {
                            alert.dismiss(animated: true)
                        } }
                        source.req.requestNoteAddFavorite(note: note.noteId)
                    }
                    controller.present(alert, animated: true)
                },
            ])
        }
        if note.userId != source.user.userId {
            actions.append([
                UIAction(title: NSLocalizedString("Report Abuse", comment: "Note menu action to report an abusive note"), image: .init(systemName: "exclamationmark.bubble"), attributes: .destructive) { [weak self] _ in
                    guard let self, noteId == note.noteId, self.source === source,
                          let controller = moreButton.parentViewController
                    else { return }
                    let alert = UIAlertController(title: "⚠️", message: NSLocalizedString("Are you sure you want to report this note?", comment: "Confirmation prompt before reporting a note"), preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: NSLocalizedString("Report", comment: "Action to report a user or note"), style: .destructive, handler: { [weak controller] _ in
                        alert.dismiss(animated: true) {
                            let alert = UIAlertController(title: "⏳", message: NSLocalizedString("Sending request…", comment: "Progress alert while sending an API request"), preferredStyle: .alert)
                            DispatchQueue.global().async {
                                defer { withMainActor {
                                    alert.dismiss(animated: true)
                                } }
                                source.req.requestForReportAbuse(note: note.noteId)
                            }
                            controller?.present(alert, animated: true)
                        }
                    }))
                    alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Generic cancel button"), style: .cancel))
                    controller.present(alert, animated: true)
                },
            ])
        }
        if note.userId == source.user.userId {
            actions.append([
                UIAction(title: NSLocalizedString("Delete", comment: "Generic destructive delete action"), image: .init(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                    guard let self, noteId == note.noteId, self.source === source,
                          let controller = moreButton.parentViewController
                    else { return }
                    let alert = UIAlertController(
                        title: "⚠️",
                        message: NSLocalizedString("Are you sure you want to delete this note? Replies and renotes associated with it will also be deleted.", comment: "Confirmation prompt before deleting a note"),
                        preferredStyle: .alert,
                    )
                    alert.addAction(UIAlertAction(title: NSLocalizedString("Delete", comment: "Generic destructive delete action"), style: .destructive, handler: { [weak controller] _ in
                        alert.dismiss(animated: true) {
                            let alert = UIAlertController(title: "⏳", message: NSLocalizedString("Sending request…", comment: "Progress alert while sending an API request"), preferredStyle: .alert)
                            DispatchQueue.global().async {
                                defer { withMainActor {
                                    alert.dismiss(animated: true)
                                } }
                                source.req.requestNoteDelete(withId: note.noteId)
                            }
                            controller?.present(alert, animated: true)
                        }
                    }))
                    alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Generic cancel button"), style: .cancel))
                    controller.present(alert, animated: true)
                },
            ])
        }

        return actions.map { UIMenu(options: .displayInline, children: $0) }
    }
}
