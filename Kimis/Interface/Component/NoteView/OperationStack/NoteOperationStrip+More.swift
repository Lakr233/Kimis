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
        moreButton.accessibilityLabel = L10n.text("More")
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
                UIAction(title: L10n.text("Remove Favorited"), image: .init(systemName: "trash")) { [weak self] _ in
                    guard let self, noteId == note.noteId, self.source === source,
                          let controller = moreButton.parentViewController
                    else { return }
                    let alert = UIAlertController(title: "⏳", message: L10n.text("Sending Request"), preferredStyle: .alert)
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
                UIAction(title: L10n.text("Add Favorite"), image: .init(systemName: "star")) { [weak self] _ in
                    guard let self, noteId == note.noteId, self.source === source,
                          let controller = moreButton.parentViewController
                    else { return }
                    let alert = UIAlertController(title: "⏳", message: L10n.text("Sending Request"), preferredStyle: .alert)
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
                UIAction(title: L10n.text("Report Abuse"), image: .init(systemName: "exclamationmark.bubble"), attributes: .destructive) { [weak self] _ in
                    guard let self, noteId == note.noteId, self.source === source,
                          let controller = moreButton.parentViewController
                    else { return }
                    let alert = UIAlertController(title: "⚠️", message: L10n.text("Are you sure you want to report this note?"), preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: L10n.text("Report"), style: .destructive, handler: { [weak controller] _ in
                        alert.dismiss(animated: true) {
                            let alert = UIAlertController(title: "⏳", message: L10n.text("Sending Request"), preferredStyle: .alert)
                            DispatchQueue.global().async {
                                defer { withMainActor {
                                    alert.dismiss(animated: true)
                                } }
                                source.req.requestForReportAbuse(note: note.noteId)
                            }
                            controller?.present(alert, animated: true)
                        }
                    }))
                    alert.addAction(UIAlertAction(title: L10n.text("Cancel"), style: .cancel))
                    controller.present(alert, animated: true)
                },
            ])
        }
        if note.userId == source.user.userId {
            actions.append([
                UIAction(title: L10n.text("Delete"), image: .init(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                    guard let self, noteId == note.noteId, self.source === source,
                          let controller = moreButton.parentViewController
                    else { return }
                    let alert = UIAlertController(
                        title: "⚠️",
                        message: L10n.text("Are you sure you want to delete this note? All reply or renote with/within this note will also be deleted."),
                        preferredStyle: .alert,
                    )
                    alert.addAction(UIAlertAction(title: L10n.text("Delete"), style: .destructive, handler: { [weak controller] _ in
                        alert.dismiss(animated: true) {
                            let alert = UIAlertController(title: "⏳", message: L10n.text("Sending Request"), preferredStyle: .alert)
                            DispatchQueue.global().async {
                                defer { withMainActor {
                                    alert.dismiss(animated: true)
                                } }
                                source.req.requestNoteDelete(withId: note.noteId)
                            }
                            controller?.present(alert, animated: true)
                        }
                    }))
                    alert.addAction(UIAlertAction(title: L10n.text("Cancel"), style: .cancel))
                    controller.present(alert, animated: true)
                },
            ])
        }

        return actions.map { UIMenu(options: .displayInline, children: $0) }
    }
}
