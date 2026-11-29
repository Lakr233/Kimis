//
//  LoginController.swift
//  mTale
//
//  Created by Lakr Aream on 2022/3/31.
//

import IQKeyboardManagerSwift
import SafariServices
import SnapKit
import Source
import UIKit

private let kTextFieldMaxWidth: CGFloat = 550

class LoginController: UINavigationController {
    init() {
        super.init(rootViewController: RealLoginController())
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private class RealLoginController: ViewController, UITextFieldDelegate {
    let icon: UIView = {
        let ret = UIImageView()
        ret.image = UIImage(named: "Login.Account")
        ret.tintColor = .accent
        ret.contentMode = .scaleAspectFit
        return ret
    }()

    let labelWelcome: UILabel = {
        let ret = UILabel()
        ret.text = NSLocalizedString("Sign In", comment: "Title of the sign-in screen")
        ret.textAlignment = .center
        ret.font = .systemFont(ofSize: 24, weight: .semibold)
        ret.textColor = UIColor(light: .black, dark: .white)
        return ret
    }()

    let textFieldInputHost: UITextField = {
        let ret = PaddedTextField()
        ret.backgroundColor = .accent.withAlphaComponent(0.1)
        ret.autocapitalizationType = .none
        ret.autocorrectionType = .no
        ret.textContentType = .URL
        ret.placeholder = NSLocalizedString("Host, e.g. misskey.io (not username)", comment: "Placeholder for server host text field on sign-in screen")
        ret.textColor = .accent
        ret.returnKeyType = .done
        ret.layer.cornerRadius = 8
        ret.font = .rounded(ofSize: 16, weight: .medium)
        return ret
    }()

    let labelLoginHint: UILabel = {
        let ret = UILabel()
        ret.text = NSLocalizedString("Server Address", comment: "Label above the server host text field on sign-in screen")
        ret.textColor = .gray
        ret.font = .systemFont(ofSize: 16, weight: .semibold)
        ret.textAlignment = .left
        return ret
    }()

    let labelHTTPSNotice: UILabel = {
        let ret = UILabel()
        ret.text = NSLocalizedString("HTTPS is required for security.", comment: "Footnote below server host text field explaining HTTPS requirement")
        ret.textColor = .gray
        ret.font = .systemFont(ofSize: 12, weight: .regular)
        ret.textAlignment = .center
        return ret
    }()

    let buttonLearnMore: UIButton = {
        let ret = UIButton()
        ret.setTitle(NSLocalizedString("Learn More", comment: "Button on sign-in screen linking to Misskey info"), for: .normal)
        ret.setTitleColor(.accent, for: .normal)
        ret.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        return ret
    }()

    let buttonBeginLogin: UIButton = {
        let button = UIButton()
        button.isPointerInteractionEnabled = true
        button.tintColor = .accent
        let largeConfig = UIImage.SymbolConfiguration(
            pointSize: 32,
            weight: .bold,
            scale: .large,
        )
        let img = UIImage(
            systemName: "arrow.right.circle.fill",
            withConfiguration: largeConfig,
        )
        button.setImage(img, for: .normal)
        return button
    }()

    let buttonAcknowledge: UIButton = {
        let ret = UIButton()
        ret.setTitle(NSLocalizedString("Made with love by @Lakr233", comment: "Developer credit footer button on sign-in screen"), for: .normal)
        ret.titleLabel?.font = .systemFont(ofSize: 12, weight: .semibold)
        ret.setTitleColor(.systemGray3, for: .normal)
        return ret
    }()

    let activityIndicator: UIActivityIndicatorView = {
        let ret = UIActivityIndicatorView()
        ret.alpha = 0
        ret.startAnimating()
        return ret
    }()

    let buttonCancel: UIButton = {
        let button = UIButton()
        button.setTitle(NSLocalizedString("Cancel Sign In", comment: "Button to cancel an in-progress sign-in"), for: .normal)
        button.setTitleColor(.systemPink, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        button.alpha = 0
        button.isUserInteractionEnabled = false
        return button
    }()

    let foldRegion = FoldRegionView()

    var inputUrl: String = ""
    var requestCancel: Bool = false
    var keyboardVisible: Bool = false
    // compact height with the keyboard up: the go button sits next to the field
    var compactKeyboardLayout: Bool = false

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        platformSetup()

        appendView()
        setupLayout()
        buttonBeginLogin.addTarget(self, action: #selector(beginLogin), for: .touchUpInside)
        textFieldInputHost.addTarget(self, action: #selector(updateText), for: .editingChanged)
        textFieldInputHost.delegate = self
        buttonAcknowledge.addTarget(self, action: #selector(openAcknowledge), for: .touchUpInside)
        buttonLearnMore.addTarget(self, action: #selector(openLearnMore), for: .touchUpInside)
        buttonCancel.addTarget(self, action: #selector(cancelLogin), for: .touchUpInside)
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardWillHideNotification] {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(keyboardWillChangeVisibility(_:)),
                name: name,
                object: nil,
            )
        }
        updateCompactHeightLayout()

        navigationItem.leftBarButtonItem = .init(
            title: NSLocalizedString("Cancel", comment: "Generic cancel button"),
            style: .plain,
            target: self,
            action: #selector(dismissController),
        )
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateCompactHeightLayout()
    }

    @objc func keyboardWillChangeVisibility(_ notification: Notification) {
        keyboardVisible = notification.name == UIResponder.keyboardWillShowNotification
        updateCompactHeightLayout()
    }

    // in compact height (iPhone landscape) the keyboard leaves no room above the field,
    // the keyboard manager pushes the icon, the title and the host label row off the
    // top or under the cancel button, the go button below the hint ends up under the
    // keyboard, and the toolbar placeholder would sit on the hint below the field
    func updateCompactHeightLayout() {
        let compactHeight = traitCollection.verticalSizeClass == .compact
        textFieldInputHost.shouldHideToolbarPlaceholder = compactHeight
        if #available(iOS 26.0, macCatalyst 26.0, *) {
            // without a title the empty glass capsule would still be drawn
            textFieldInputHost.keyboardToolbar.titleBarButton.hidesSharedBackground = compactHeight
        }
        let compactKeyboard = compactHeight && keyboardVisible
        guard compactKeyboardLayout != compactKeyboard else { return }
        compactKeyboardLayout = compactKeyboard
        setupLayout()
        let headerAlpha: CGFloat = compactKeyboard ? 0 : 1
        withUIKitAnimation(duration: 0.25) { [self] in
            icon.alpha = headerAlpha
            labelWelcome.alpha = headerAlpha
            labelLoginHint.alpha = headerAlpha
            buttonLearnMore.alpha = headerAlpha
            view.layoutIfNeeded()
        }
    }

    @objc func dismissController() {
        dismiss(animated: true)
    }

    func appendView() {
        view.addSubview(foldRegion)
        foldRegion.snp.makeConstraints { x in
            x.edges.equalToSuperview()
        }
        foldRegion.foldDidChange = { [weak self] in
            self?.setupLayout()
        }
        view.addSubview(icon)
        view.addSubview(labelWelcome)
        view.addSubview(textFieldInputHost)
        view.addSubview(labelLoginHint)
        view.addSubview(labelHTTPSNotice)
        view.addSubview(buttonLearnMore)
        view.addSubview(buttonBeginLogin)
        view.addSubview(activityIndicator)
        view.addSubview(buttonAcknowledge)
        view.addSubview(buttonCancel)
    }

    func setupLayout() {
        let padding: Double = 32
        let spacing: CGFloat = 16
        // flat, closed and on other devices both regions are the safe area. partially
        // folded like a book the title goes left of the fold and the form right of it,
        // folded like a laptop the title and form go above it, clear of the keyboard
        let headerRegion = foldRegion.firstRegion
        let formRegion = foldRegion.fold == .vertical ? foldRegion.secondRegion : foldRegion.firstRegion
        let footerRegion = foldRegion.fold == .horizontal ? foldRegion.secondRegion : foldRegion.firstRegion
        icon.snp.remakeConstraints { x in
            x.centerX.equalTo(headerRegion)
            x.width.height.equalTo(50)
        }
        labelWelcome.snp.remakeConstraints { x in
            x.left.equalTo(headerRegion).offset(padding)
            x.right.equalTo(headerRegion).offset(-padding)
            x.top.equalTo(icon.snp.bottom).offset(spacing)
            if foldRegion.fold == .vertical {
                x.centerY.equalTo(textFieldInputHost)
            }
        }
        labelLoginHint.snp.remakeConstraints { x in
            x.left.equalTo(textFieldInputHost.snp.left)
            if foldRegion.fold != .vertical {
                x.top.equalTo(labelWelcome.snp.bottom).offset(spacing)
            }
            x.height.equalTo(20)
        }
        buttonLearnMore.snp.remakeConstraints { x in
            x.right.equalTo(textFieldInputHost.snp.right)
            x.centerY.equalTo(labelLoginHint.snp.centerY)
            x.height.equalTo(20)
        }
        // room for the go button next to the field, reserved on both sides so the pair stays centered
        let sideButtonInset: CGFloat = compactKeyboardLayout ? (32 + spacing) * 2 : 0
        textFieldInputHost.snp.remakeConstraints { x in
            x.centerX.equalTo(formRegion).offset(-sideButtonInset / 4)
            x.height.equalTo(40)
            x.width.lessThanOrEqualTo(kTextFieldMaxWidth)
            x.width.lessThanOrEqualTo(formRegion).offset(-40 - sideButtonInset) // padding
            x.width.equalTo(kTextFieldMaxWidth).priority(.high)
            x.top.equalTo(labelLoginHint.snp.bottom).offset(spacing)
            x.centerY.equalTo(formRegion)
        }
        labelHTTPSNotice.snp.remakeConstraints { x in
            x.left.equalTo(textFieldInputHost.snp.left)
            x.top.equalTo(textFieldInputHost.snp.bottom).offset(spacing)
            x.height.equalTo(20)
        }
        buttonBeginLogin.snp.remakeConstraints { x in
            x.height.equalTo(32)
            x.width.equalTo(32)
            if compactKeyboardLayout {
                x.left.equalTo(textFieldInputHost.snp.right).offset(spacing)
                x.centerY.equalTo(textFieldInputHost)
            } else {
                x.centerX.equalTo(textFieldInputHost)
                x.top.equalTo(labelHTTPSNotice.snp.bottom).offset(spacing)
            }
        }
        activityIndicator.snp.remakeConstraints { x in
            x.center.equalTo(buttonBeginLogin.snp.center)
        }
        buttonAcknowledge.snp.remakeConstraints { x in
            x.bottom.equalTo(footerRegion).offset(-20)
            x.centerX.equalTo(footerRegion)
        }
        buttonCancel.snp.remakeConstraints { x in
            x.centerX.equalTo(textFieldInputHost)
            if compactKeyboardLayout {
                x.top.equalTo(labelHTTPSNotice.snp.bottom).offset(spacing)
            } else {
                x.top.equalTo(buttonBeginLogin.snp.bottom).offset(spacing)
            }
        }
    }

    func switchToLoading() {
        buttonBeginLogin.isUserInteractionEnabled = false
        textFieldInputHost.isUserInteractionEnabled = false
        buttonLearnMore.isUserInteractionEnabled = false
        buttonCancel.isUserInteractionEnabled = true
        withUIKitAnimation { [self] in
            buttonBeginLogin.alpha = 0
            activityIndicator.alpha = 1
            buttonCancel.alpha = 1
        }
    }

    func switchToInteractive() {
        buttonBeginLogin.isUserInteractionEnabled = true
        textFieldInputHost.isUserInteractionEnabled = true
        buttonLearnMore.isUserInteractionEnabled = true
        buttonCancel.isUserInteractionEnabled = false
        withUIKitAnimation { [self] in
            buttonBeginLogin.alpha = 1
            activityIndicator.alpha = 0
            buttonCancel.alpha = 0
        }
    }

    @objc
    func beginLogin() {
        if textFieldInputHost.text?.hasPrefix("https://") ?? false {
            textFieldInputHost.text?.removeFirst("https://".count)
        }
        if textFieldInputHost.text?.hasPrefix("http://") ?? false {
            textFieldInputHost.text?.removeFirst("http://".count)
        }
        if textFieldInputHost.text?.hasSuffix("/") ?? false {
            textFieldInputHost.text?.removeLast("/".count)
        }
        updateText()
        buttonBeginLogin.puddingAnimate()
        guard !inputUrl.contains("/"),
              let host = URL(string: "https://" + inputUrl)?.host
        else {
            presentError(NSLocalizedString("Invalid Host", comment: "Error toast when the entered server host is invalid"))
            return
        }
        guard let challenge = LoginChallenge(host: host) else {
            presentError(NSLocalizedString("Invalid Request", comment: "Error toast when creating a sign-in request fails"))
            assertionFailure() // checked host before
            return
        }

        let alert = UIAlertController(
            title: String.localizedStringWithFormat(
                NSLocalizedString("You are connecting to\nhttps://%@", comment: "Alert title before opening Misskey OAuth; %@ is the server hostname"),
                challenge.requestHost,
            ),
            message: NSLocalizedString("Sign in with your username and password on the next page to authorize Kimis.", comment: "Alert message explaining Misskey OAuth sign-in"),
            preferredStyle: .alert,
        )
        alert.addAction(UIAlertAction(title: NSLocalizedString("Continue", comment: "Alert button to proceed to OAuth sign-in"), style: .default, handler: { [weak self] _ in
            self?.processedToLogin(withSession: challenge)
        }))
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Generic cancel button"), style: .cancel))
        present(alert, animated: true)
    }

    func processedToLogin(withSession challenge: LoginChallenge) {
        print("====== 🔒 ======")
        print("Begin Login")
        print("[i] Challenge \(challenge.requestSession)")
        print("[i] Checker \(challenge.requestRecipeCheck)")
        print("================")

        switchToLoading()

        let authenticSession = presentAuthenticateController(request: challenge)
        requestCancel = false
        DispatchQueue.global().async {
            var receipt: LoginChallengeReceipt?
            var maxCount = 180 // prevent crashing the server
            while !self.requestCancel, receipt == nil {
                maxCount -= 1
                sleep(3)
                let sem = DispatchSemaphore(value: 0)
                self.challengeCheck(with: challenge) { ans in
                    receipt = ans
                    sem.signal()
                }
                sem.wait()
            }
            withMainActor {
                if authenticSession?.isVisible ?? false {
                    authenticSession?.dismiss(animated: true)
                }
                defer { self.switchToInteractive() }

                if let receipt {
                    Account.shared.store(receipt: receipt)
                    Account.shared.activate(receiptID: receipt.id)
                    self.dismiss(animated: true)
                } else {
                    presentError(NSLocalizedString("Sign-In Failed", comment: "Error toast when OAuth sign-in does not succeed"))
                }
            }
        }
    }

    @objc
    func cancelLogin() {
        HapticGenerator.make(.success)
        requestCancel = true
        buttonCancel.isUserInteractionEnabled = false
        withUIKitAnimation {
            self.buttonCancel.alpha = 0
        }
    }

    func presentAuthenticateController(request: LoginChallenge) -> SFSafariViewController? {
        assert(Thread.isMainThread)

        // before connecting to the host, make a request and pop that
        // "do you wish to connect/allow local network access?"
        // then user is free to go
        URLSession
            .shared
            .dataTask(with: request.requestURL) { _, _, _ in }
            .resume()
        let controller = SFSafariViewController(url: request.requestURL)
        controller.prepareModalSheet(style: .formSheet, preferredSize: nil)
        present(controller, animated: true)
        return controller
    }

    func challengeCheck(
        with request: LoginChallenge,
        completion: @escaping (LoginChallengeReceipt?) -> Void,
    ) {
        DispatchQueue.global().async {
            completion(request.check())
        }
    }

    @objc
    func updateText() {
        debugPrint("text changed to: \(textFieldInputHost.text ?? "")")
        inputUrl = textFieldInputHost.text ?? ""
    }

    func textFieldShouldReturn(_: UITextField) -> Bool {
        withMainActor { self.beginLogin() }
        return true
    }

    @objc
    func openAcknowledge() {
        UIApplication.shared.open(
            URL(string: "https://github.com/Lakr233/Kimis")!,
            options: [:],
            completionHandler: nil,
        )
    }

    @objc
    func openLearnMore() {
        UIApplication.shared.open(
            URL(string: "https://github.com/misskey-dev/misskey")!,
            options: [:],
            completionHandler: nil,
        )
    }
}
