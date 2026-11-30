import UIKit
import AuthenticationServices
import CryptoKit
import PhotosUI
import Security

final class CloudAccountController: FormController, ASWebAuthenticationPresentationContextProviding, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding, PHPickerViewControllerDelegate {
    private let store: LocalStore
    private let email = UITextField()
    private let code = UITextField()
    private let handle = UITextField()
    private let displayName = UITextField()
    private var avatar: Data?
    private let avatarButton = UIButton(configuration: .glass())
    private var task: Task<Void, Never>?
    private var webSession: ASWebAuthenticationSession?
    private var verifier: String?
    private var appleNonce: String?
    var onAuthenticated: ((Profile) -> Void)?
    var onGuest: (() -> Void)?
    init(store: LocalStore) { self.store = store; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("Use init(store:)") }
    override func viewDidLoad() {
        super.viewDidLoad(); title = L("Твій Кадр")
        signInForm()
        task = Task { [weak self] in
            guard let self else { return }
            defer { self.task = nil }
            if await CloudAuth.shared.userID != nil { await self.finishSignIn() }
        }
    }
    private func clearForm() { content.arrangedSubviews.forEach { $0.removeFromSuperview() } }
    private func field(_ field: UITextField, placeholder: String, type: UITextContentType? = nil) {
        field.placeholder = placeholder; field.borderStyle = .none
        field.font = .preferredFont(forTextStyle: .body); field.adjustsFontForContentSizeCategory = true
        field.textContentType = type; field.autocorrectionType = .no; field.autocapitalizationType = .none
        field.clearButtonMode = .whileEditing
        field.textColor = .label
        let island = glassIsland(interactive: false)
        field.pin(to: island.contentView, insets: .init(top: 14, leading: 20, bottom: 14, trailing: 20))
        island.heightAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
        content.addArrangedSubview(island)
    }
    private func signInForm() {
        clearForm()
        content.addArrangedSubview(makeLabel(.largeTitle, text: L("Твоя історія починається тут")))
        content.addArrangedSubview(makeLabel(.body, text: L("Увійди, щоб публікувати кадри, зберігати улюблене й спілкуватися. Без акаунта можна переглядати відкриті публікації."), color: .secondaryLabel))
        email.keyboardType = .emailAddress; field(email, placeholder: L("Електронна пошта"), type: .emailAddress)
        content.addArrangedSubview(textButton(L("Отримати лист для входу"), symbol: "envelope", prominent: true) { [weak self] in self?.sendCode() })
        content.addArrangedSubview(textButton(L("Дивитися без акаунта")) { [weak self] in self?.onGuest?() })
        Task { [weak self] in
            guard let self, let configuration = CloudConfiguration.current else { return }
            let request = URLRequest(url: configuration.apiURL.appending(path: "config"))
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let providers = value["providers"] as? [String: Bool],
                  self.email.isDescendant(of: self.content), await CloudAuth.shared.userID == nil else { return }
            if providers["google"] == true { self.content.insertArrangedSubview(textButton(L("Продовжити з Google"), symbol: "person.crop.circle") { [weak self] in self?.google() }, at: 2) }
            if providers["apple"] == true, configuration.appleSignInEnabled == true {
                let apple = ASAuthorizationAppleIDButton(type: .signIn, style: .whiteOutline)
                apple.heightAnchor.constraint(equalToConstant: 50).isActive = true; apple.cornerRadius = 25
                apple.addTarget(self, action: #selector(self.appleSignIn), for: .touchUpInside)
                self.content.insertArrangedSubview(apple, at: 2)
            }
        }
    }
    private func sendCode() {
        let address = (email.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard address.contains("@"), address.count <= 254 else { showMessage(L("Вкажи свою електронну пошту.")); return }
        guard task == nil || task?.isCancelled == true else { return }
        task = Task { [weak self] in
            guard let self else { return }; defer { self.task = nil }
            do {
                try await CloudAuth.shared.requestCode(email: address)
                self.clearForm(); self.content.addArrangedSubview(makeLabel(.title1, text: L("Перевір пошту")))
                self.content.addArrangedSubview(makeLabel(.body, text: L("Ми надіслали лист на %1$@. Введи код. Якщо лист містить кнопку входу, можна скопіювати її посилання й вставити сюди.", address), color: .secondaryLabel))
                self.field(self.code, placeholder: L("Код або посилання з листа"), type: .oneTimeCode)
                self.content.addArrangedSubview(textButton(L("Увійти"), prominent: true) { [weak self] in self?.verify(email: address) })
                self.content.addArrangedSubview(textButton(L("Інша пошта")) { [weak self] in self?.signInForm() })
                self.code.becomeFirstResponder()
            } catch { self.showMessage(error.localizedDescription) }
        }
    }
    private func verify(email: String) {
        guard task == nil else { return }; let value = (code.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        task = Task { [weak self] in
            guard let self else { return }; defer { self.task = nil }
            do { try await CloudAuth.shared.verifyCode(email: email, code: value); await self.finishSignIn() }
            catch { self.showMessage(error.localizedDescription) }
        }
    }
    private func finishSignIn() async {
        guard let configuration = CloudConfiguration.current else { return }
        do {
            let transport = CloudTransport(baseURL: configuration.apiURL, token: { try await CloudAuth.shared.accessToken() })
            let request = try await transport.request("me")
            let (data, response) = try await URLSession.shared.data(for: request)
            if (response as? HTTPURLResponse)?.statusCode == 404 { onboarding(); return }
            try transport.validate(data, response)
            let profile = try JSONDecoder().decode(Profile.self, from: data)
            guard profile.id == (await CloudAuth.shared.userID) else { throw SocialError.unavailable }
            onAuthenticated?(profile)
        } catch { showMessage(error.localizedDescription) }
    }
    private func onboarding() {
        clearForm(); title = L("Створи профіль")
        content.addArrangedSubview(makeLabel(.largeTitle, text: L("Як тебе знайти?")))
        content.addArrangedSubview(makeLabel(.body, text: L("Нікнейм унікальний для всього Кадру. Літери a–z, цифри, крапка й підкреслення; від 3 до 30 символів."), color: .secondaryLabel))
        avatarButton.configuration?.cornerStyle = .capsule
        avatarButton.configuration?.image = avatar.flatMap { UIImage(data: $0) } ?? AppSymbol.image("person.fill")
        avatarButton.configuration?.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 40, weight: .medium)
        avatarButton.configuration?.baseForegroundColor = .label
        avatarButton.accessibilityLabel = L("Вибрати фото профілю")
        avatarButton.widthAnchor.constraint(equalToConstant: 104).isActive = true
        avatarButton.heightAnchor.constraint(equalToConstant: 104).isActive = true
        let avatarRow = UIStackView(arrangedSubviews: [UIView(), avatarButton, UIView()]); avatarRow.alignment = .center
        avatarRow.arrangedSubviews[0].widthAnchor.constraint(equalTo: avatarRow.arrangedSubviews[2].widthAnchor).isActive = true
        content.addArrangedSubview(avatarRow)
        let avatarAction = UIAction.Identifier("onboarding.avatar")
        avatarButton.removeAction(identifiedBy: avatarAction, for: .primaryActionTriggered)
        avatarButton.addAction(UIAction(identifier: avatarAction) { [weak self] _ in
            guard let self else { return }; var configuration = PHPickerConfiguration(); configuration.filter = .images; configuration.selectionLimit = 1
            let picker = PHPickerViewController(configuration: configuration); picker.delegate = self; self.present(picker, animated: true)
        }, for: .primaryActionTriggered)
        let hint = makeLabel(.caption1, text: L("Торкнись силуету, щоб додати фото"), color: .secondaryLabel); hint.textAlignment = .center
        content.addArrangedSubview(hint)
        field(displayName, placeholder: L("Твоє ім’я"), type: .name); displayName.autocapitalizationType = .words
        field(handle, placeholder: L("@нікнейм"), type: .username)
        content.addArrangedSubview(textButton(L("Створити профіль"), prominent: true) { [weak self] in self?.createProfile() })
    }
    private func createProfile() {
        guard task == nil else { return }
        let name = (displayName.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = (handle.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let username = raw.hasPrefix("@") ? String(raw.dropFirst()) : raw
        guard !name.isEmpty, name.count <= 80, username.range(of: "^[a-z0-9._]{3,30}$", options: .regularExpression) != nil else { showMessage(L("Перевір ім’я та нікнейм.")); return }
        task = Task { [weak self] in
            guard let self, let configuration = CloudConfiguration.current else { return }; defer { self.task = nil }
            do {
                var value: [String: Any] = ["handle": username, "name": name, "bio": ""]
                if let avatar = self.avatar { value["avatar"] = avatar.base64EncodedString() }
                let transport = CloudTransport(baseURL: configuration.apiURL, token: { try await CloudAuth.shared.accessToken() })
                let data = try await transport.data("profiles", method: "POST", object: value)
                let profile = try JSONDecoder().decode(Profile.self, from: data)
                self.onAuthenticated?(profile)
            } catch { self.showMessage(error.localizedDescription) }
        }
    }
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true) { [weak self] in
            results.first?.itemProvider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                DispatchQueue.main.async {
                    guard let self, let image = object as? UIImage else { return }
                    let crop = PhotoCropController(image: image, shape: .avatar)
                    crop.onCrop = { [weak self] image in
                        self?.avatar = image.jpegData(compressionQuality: 0.9)
                        self?.avatarButton.configuration?.image = (image.preparingThumbnail(of: CGSize(width: 72, height: 72)) ?? image).withRenderingMode(.alwaysOriginal)
                        self?.avatarButton.imageView?.layer.cornerRadius = 36
                        self?.avatarButton.imageView?.clipsToBounds = true
                    }
                    let navigation = UINavigationController(rootViewController: crop)
                    navigation.modalPresentationStyle = .fullScreen
                    self.present(navigation, animated: true)
                }
            }
        }
    }
    private func google() {
        guard webSession == nil else { return }
        guard let configuration = CloudConfiguration.current else { return }
        var random = [UInt8](repeating: 0, count: 32); guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess else { return }
        let verifier = Data(random).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        self.verifier = verifier
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        var url = URLComponents(url: configuration.supabaseURL.appending(path: "auth/v1/authorize"), resolvingAgainstBaseURL: false)!
        url.queryItems = [URLQueryItem(name: "provider", value: "google"), URLQueryItem(name: "redirect_to", value: "kadr://auth/callback"), URLQueryItem(name: "code_challenge", value: challenge), URLQueryItem(name: "code_challenge_method", value: "s256")]
        webSession = ASWebAuthenticationSession(url: url.url!, callbackURLScheme: "kadr") { [weak self] callback, error in
            Task { @MainActor in
                guard let self else { return }
                defer { self.webSession = nil; self.verifier = nil }
                if let error { if (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin { self.showMessage(error.localizedDescription) }; return }
                guard let callback, let value = URLComponents(url: callback, resolvingAgainstBaseURL: false), let code = value.queryItems?.first(where: { $0.name == "code" })?.value else { self.showMessage(L("Сервер не підтвердив вхід.")); return }
                do { try await CloudAuth.shared.exchangeCode(code, verifier: verifier); await self.finishSignIn() } catch { self.showMessage(error.localizedDescription) }
            }
        }
        webSession?.presentationContextProvider = self; webSession?.start()
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { view.window ?? ASPresentationAnchor() }
    @objc private func appleSignIn() {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return }
        let nonce = Data(bytes).base64EncodedString(); appleNonce = nonce
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self; controller.presentationContextProvider = self; controller.performRequests()
    }
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor { view.window ?? ASPresentationAnchor() }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential, let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }), let nonce = appleNonce else { showMessage(L("Apple не підтвердив вхід.")); return }
        appleNonce = nil
        if let name = credential.fullName { displayName.text = PersonNameComponentsFormatter.localizedString(from: name, style: .default) }
        task = Task { [weak self] in
            guard let self else { return }; defer { self.task = nil }
            do { try await CloudAuth.shared.signInWithApple(idToken: token, nonce: nonce); await self.finishSignIn() } catch { self.showMessage(error.localizedDescription) }
        }
    }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        appleNonce = nil
        if (error as? ASAuthorizationError)?.code != .canceled { showMessage(error.localizedDescription) }
    }
    deinit { task?.cancel(); webSession?.cancel() }
}
