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
        title = L10n.text("Settings")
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

    @objc private func close() {
        navigationController?.dismiss(animated: true)
    }

    private func updateRows() {
        sections = [
            Section(title: L10n.text("Account"), rows: [
                copyRow(L10n.text("Account"), value: source?.user.absoluteUsername),
                copyRow(L10n.text("User ID"), value: source?.user.userId),
                Row(title: L10n.text("Sign Out"), kind: .destructive) { [weak self] in
                    self?.confirmSignOut()
                },
            ]),
            Section(title: L10n.text("Server"), rows: [
                copyRow(L10n.text("Server"), value: source?.instance.name),
                copyRow(L10n.text("Server Version"), value: source?.instance.version),
                Row(title: L10n.text("Contact Admin")) { [weak self] in
                    guard let email = self?.source?.instance.maintainerEmail,
                          email.isValidEmail,
                          let url = URL(string: "mailto:\(email)")
                    else {
                        presentError(L10n.text("Not available on this instance"))
                        return
                    }
                    UIApplication.shared.open(url)
                },
                Row(title: L10n.text("Rules")) { [weak self] in
                    guard let str = self?.source?.instance.tosUrl,
                          let url = URL(string: str),
                          url.scheme?.lowercased().hasPrefix("http") == true
                    else {
                        presentError(L10n.text("Not available on this instance"))
                        return
                    }
                    UIApplication.shared.open(url)
                },
                Row(title: L10n.text("Refresh Server Info")) { [weak self] in
                    guard let source = self?.source else { return }
                    presentMessage(L10n.text("Updating Instance Metadata"))
                    DispatchQueue.global().async {
                        source.populateInstanceInfo(forceUpdate: true)
                        presentMessage(L10n.text("Instance Metadata Updated"))
                    }
                },
            ]),
            Section(title: L10n.text("Storage"), rows: [
                Row(title: L10n.text("Clear Cache")) {
                    SDImageCache.shared.clearMemory()
                    SDImageCache.shared.clearDisk()
                    try? FileManager.default.removeItem(at: temporaryDirectory)
                    try? FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
                    presentMessage(L10n.text("Cache Cleared"))
                },
            ]),
            Section(title: L10n.text("About"), rows: [
                copyRow(L10n.text("App Version"), value: appVersion),
                Row(title: L10n.text("Licenses"), kind: .disclosure) { [weak self] in
                    self?.navigationController?.pushViewController(LicenseController(), animated: true)
                },
                Row(title: L10n.text("Source Code")) { UIApplication.shared.open(sourceUrl) },
                Row(title: L10n.text("Report Issue")) { UIApplication.shared.open(issueUrl) },
            ]),
        ]
        tableView.reloadData()
    }

    private func copyRow(_ title: String, value: String?) -> Row {
        guard let value, !value.isEmpty else {
            return Row(title: title, value: L10n.text("Unknown"), kind: .value)
        }
        return Row(title: title, value: value, kind: .value) {
            UIPasteboard.general.string = value
            presentMessage(L10n.text("Copied"))
        }
    }

    private func confirmSignOut() {
        let title = L10n.text("Sign Out")
        let alert = UIAlertController(title: title, message: L10n.text("Are you sure you want to sign out?"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.text("Cancel"), style: .cancel))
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
        cell.accessibilityHint = row.kind == .value && row.action != nil ? L10n.text("Copies to the clipboard") : nil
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
