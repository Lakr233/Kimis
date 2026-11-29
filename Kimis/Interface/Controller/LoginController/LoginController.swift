//
//  LoginController.swift
//  mTale
//
//  Created by Lakr Aream on 2022/3/31.
//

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
    private lazy var keyboard = KeyboardOcclusion(in: view)
    private var compactKeyboardLayout = false
    private var fieldCenterY: Constraint?
    private var fieldOffset: CGFloat = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        platformSetup()

        appendView()
        setupLayout()
        buttonBeginLogin.addTarget(self, action: #selector(beginLogin), for: .touchUpInside)
        textFieldInputHost.addTarget(self, action: #selector(updateText), for: .editingChanged)
        textFieldInputHost.delegate = self
        buttonLearnMore.addTarget(self, action: #selector(openLearnMore), for: .touchUpInside)
        buttonCancel.addTarget(self, action: #selector(cancelLogin), for: .touchUpInside)
        _ = keyboard

        navigationItem.leftBarButtonItem = .init(
            title: NSLocalizedString("Cancel", comment: "Generic cancel button"),
            style: .plain,
            target: self,
            action: #selector(dismissController),
        )
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateKeyboardLayout()
    }

    private func updateKeyboardLayout() {
        let region = foldRegion.fold == .vertical ? foldRegion.secondRegion : foldRegion.firstRegion
        let form = foldRegion.convert(region.layoutFrame, to: view)
        guard !form.isEmpty else { return }

        let fieldWidth = min(kTextFieldMaxWidth, max(0, form.width - 40))
        let formColumn = CGRect(x: form.midX - fieldWidth / 2, y: form.minY, width: fieldWidth, height: form.height)
        let overlap = keyboard.frame(in: view.safeAreaLayoutGuide.layoutFrame).intersection(formColumn)
        var visible = form
        if !overlap.isNull, !overlap.isEmpty {
            let above = CGRect(x: form.minX, y: form.minY, width: form.width, height: overlap.minY - form.minY)
            let below = CGRect(x: form.minX, y: overlap.maxY, width: form.width, height: form.maxY - overlap.maxY)
            // A floating keyboard can land above the field. Use the region that
            // keeps the original center when possible, not just the space above it.
            let belowIsCloser = abs(below.midY - form.midY) < abs(above.midY - form.midY)
            visible = below.height >= 52 && (belowIsCloser || above.height < 52) ? below : above
        }

        let headerRoom: CGFloat = foldRegion.fold == .vertical ? 64 : 168
        let footerRoom: CGFloat = 112
        let compact = visible != form && visible.height < headerRoom + footerRoom
        let showNotice = !compact || visible.height >= 90
        if compact != compactKeyboardLayout {
            compactKeyboardLayout = compact
            setupLayout()
        }

        let offset: CGFloat
        if visible == form {
            offset = 0
        } else {
            let top = visible.minY + (compact ? 24 : headerRoom)
            let bottom = visible.maxY - (compact ? (showNotice ? 60 : 24) : footerRoom)
            let center = top <= bottom ? min(max(form.midY, top), bottom) : visible.midY
            offset = center - form.midY
        }
        if fieldOffset != offset {
            fieldOffset = offset
            fieldCenterY?.update(offset: offset)
        }

        icon.isHidden = compact
        labelWelcome.isHidden = compact
        labelLoginHint.isHidden = compact
        buttonLearnMore.isHidden = compact
        labelHTTPSNotice.isHidden = !showNotice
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
            fieldCenterY = x.centerY.equalTo(formRegion).offset(fieldOffset).constraint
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
        guard textFieldInputHost.markedTextRange == nil else { return }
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
        textFieldInputHost.resignFirstResponder()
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

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        guard textField.markedTextRange == nil else { return false }
        withMainActor { self.beginLogin() }
        return true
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
