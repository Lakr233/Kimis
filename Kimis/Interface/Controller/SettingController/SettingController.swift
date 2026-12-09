//
//  SettingController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/24.
//

import Combine
import SDWebImage
import UIKit

private let sourceUrl = URL(string: "https://github.com/Lakr233/Kimis")!
private let issueUrl = URL(string: "https://github.com/Lakr233/Kimis/issues")!

final class SettingController: ViewController {
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private var sections: [Section] = []
    private var stacksValues = false

    static func show(from anchor: UIViewController) {
        // Keep the modal above the root, even if the root swaps tabs and sidebar on resize.
        guard let presenter = anchor.viewIfLoaded?.window?.rootViewController,
              presenter.presentedViewController == nil
        else { return }
        let navigation = UINavigationController(rootViewController: SettingController())
        navigation.modalPresentationStyle = .formSheet
        navigation.preferredContentSize = CGSize(width: 480, height: 480)
        presenter.present(navigation, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = NSLocalizedString("Settings", comment: "Navigation title for the Settings screen")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(close),
        )

        view.backgroundColor = .systemGroupedBackground
        view.addSubview(tableView)
        tableView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        tableView.delegate = self
        tableView.dataSource = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "SettingRow")

        updateRows()
        if let source {
            Publishers.CombineLatest(source.$user, source.$instance)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.updateRows() }
                .store(in: &cancellable)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let shouldStack = traitCollection.preferredContentSizeCategory.isAccessibilityCategory || tableView.bounds.width <= 375
        guard shouldStack != stacksValues else { return }
        stacksValues = shouldStack
        tableView.reloadData()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.preferredContentSizeCategory != previousTraitCollection?.preferredContentSizeCategory {
            viewIfLoaded?.setNeedsLayout()
        }
    }

    override var keyCommands: [UIKeyCommand]? {
        guard navigationController?.topViewController === self else { return nil }
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(close))
        escape.wantsPriorityOverSystemBehavior = true
        return [escape]
    }

    @objc private func close() {
        navigationController?.dismiss(animated: true)
    }

    private func updateRows() {
        sections = [
            Section(title: NSLocalizedString("Account", comment: "Settings section title for account info"), rows: [
                copyRow(NSLocalizedString("Account", comment: "Settings section title for account info"), value: source?.user.absoluteUsername),
                copyRow(NSLocalizedString("User ID", comment: "Settings row containing the account ID"), value: source?.user.userId),
                Row(title: NSLocalizedString("Sign Out", comment: "Button to sign out of the current account"), kind: .destructive) { [weak self] in
                    self?.confirmSignOut()
                },
            ]),
            Section(title: NSLocalizedString("Server", comment: "Settings section title for Misskey server info"), rows: [
                copyRow(NSLocalizedString("Server", comment: "Settings section title for Misskey server info"), value: source?.instance.name),
                copyRow(NSLocalizedString("Server Version", comment: "Settings row containing the server software version"), value: source?.instance.version),
                Row(title: NSLocalizedString("Contact Admin", comment: "Settings action to email the server administrator")) { [weak self] in
                    guard let email = self?.source?.instance.maintainerEmail,
                          email.isValidEmail,
                          let url = URL(string: "mailto:\(email)")
                    else {
                        presentError(NSLocalizedString("Not available on this server", comment: "Error toast when maintainer email or policy URL is missing on the server"))
                        return
                    }
                    UIApplication.shared.open(url)
                },
                Row(title: NSLocalizedString("Rules", comment: "Settings action to open server rules")) { [weak self] in
                    guard let str = self?.source?.instance.tosUrl,
                          let url = URL(string: str),
                          url.scheme?.lowercased().hasPrefix("http") == true
                    else {
                        presentError(NSLocalizedString("Not available on this server", comment: "Error toast when maintainer email or policy URL is missing on the server"))
                        return
                    }
                    UIApplication.shared.open(url)
                },
                Row(title: NSLocalizedString("Refresh Server Info", comment: "Settings action to refresh cached server metadata")) { [weak self] in
                    guard let source = self?.source else { return }
                    presentMessage(NSLocalizedString("Updating Server Metadata…", comment: "Status toast while refreshing Misskey server metadata"))
                    DispatchQueue.global().async {
                        source.populateInstanceInfo(forceUpdate: true)
                        presentMessage(NSLocalizedString("Server Metadata Updated", comment: "Status toast after refreshing Misskey server metadata"))
                    }
                },
            ]),
            Section(title: NSLocalizedString("Storage", comment: "Settings section for local storage"), rows: [
                Row(title: NSLocalizedString("Clear Cache", comment: "Settings row to clear cached images and temporary files")) {
                    SDImageCache.shared.clearMemory()
                    SDImageCache.shared.clearDisk()
                    try? FileManager.default.removeItem(at: temporaryDirectory)
                    try? FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
                    presentMessage(NSLocalizedString("Cache Cleared", comment: "Status toast shown after clearing cache"))
                },
            ]),
            Section(title: NSLocalizedString("About", comment: "Settings section for app information"), rows: [
                copyRow(NSLocalizedString("App Version", comment: "Settings row containing the app version"), value: appVersion),
                Row(title: NSLocalizedString("Licenses", comment: "Settings row and screen title for bundled software licenses"), kind: .disclosure) { [weak self] in
                    self?.navigationController?.pushViewController(LicenseController(), animated: true)
                },
                Row(title: NSLocalizedString("Source Code", comment: "Settings row to open Kimis GitHub repository")) { UIApplication.shared.open(sourceUrl) },
                Row(title: NSLocalizedString("Report a Problem", comment: "Settings row to open GitHub issues page")) { UIApplication.shared.open(issueUrl) },
            ]),
        ]
        tableView.reloadData()
    }

    private func copyRow(_ title: String, value: String?) -> Row {
        guard let value, !value.isEmpty else {
            return Row(title: title, value: NSLocalizedString("Unknown", comment: "Fallback label when a value is unknown"), kind: .value)
        }
        return Row(title: title, value: value, kind: .value) {
            UIPasteboard.general.string = value
            presentMessage(NSLocalizedString("Copied", comment: "Toast message shown after copying text to clipboard"))
        }
    }

    private func confirmSignOut() {
        let title = NSLocalizedString("Sign Out", comment: "Button to sign out of the current account")
        let alert = UIAlertController(title: title, message: NSLocalizedString("Are you sure you want to sign out?", comment: "Confirmation alert before signing out"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Generic cancel button"), style: .cancel))
        alert.addAction(UIAlertAction(title: title, style: .destructive) { [weak self] _ in
            guard let presenter = self?.navigationController?.presentingViewController else { return }
            // The root can present login after the settings sheet has cleared.
            presenter.dismiss(animated: true) {
                if let id = Account.shared.source?.receiptId {
                    Account.shared.delete(receiptID: id)
                }
                Account.shared.deactivateCurrent()
            }
        })
        present(alert, animated: true)
    }
}

private extension SettingController {
    struct Section {
        let title: String
        let rows: [Row]
    }

    struct Row {
        enum Kind {
            case value, action, destructive, disclosure
        }

        let title: String
        var value: String? = nil
        var kind: Kind = .action
        var action: (() -> Void)? = nil
    }
}

extension SettingController: UITableViewDelegate, UITableViewDataSource {
    func numberOfSections(in _: UITableView) -> Int {
        sections.count
    }

    func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    func tableView(_: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].title
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = sections[indexPath.section].rows[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "SettingRow", for: indexPath)
        var content = cell.defaultContentConfiguration()
        if row.kind == .value {
            content = stacksValues ? .subtitleCell() : .valueCell()
        }
        content.text = row.title
        content.secondaryText = row.value
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.numberOfLines = 0
        switch row.kind {
        case .action:
            content.textProperties.color = .accent
        case .destructive:
            content.textProperties.color = .systemRed
        case .value, .disclosure:
            break
        }
        cell.contentConfiguration = content
        cell.accessoryType = row.kind == .disclosure ? .disclosureIndicator : .none
        cell.selectionStyle = row.action == nil ? .none : .default
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = row.title
        cell.accessibilityValue = row.value
        cell.accessibilityHint = row.kind == .value && row.action != nil ? NSLocalizedString("Copies to the clipboard", comment: "Accessibility hint for copyable settings rows") : nil
        cell.accessibilityTraits = row.action == nil ? .staticText : .button
        return cell
    }

    func tableView(_: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        sections[indexPath.section].rows[indexPath.row].action != nil ? indexPath : nil
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        sections[indexPath.section].rows[indexPath.row].action?()
    }
}
