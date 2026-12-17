import Flutter
import UIKit
import WebKit
import Security
import CryptoKit
import SafariServices

final class MobileServices: NSObject {
    private var channel: FlutterMethodChannel
    private weak var presenter: UIViewController?
    private var login: CloudLoginController?
    init(messenger: FlutterBinaryMessenger, presenter: UIViewController?) {
        channel = FlutterMethodChannel(name: "plate_studio/mobile", binaryMessenger: messenger)
        self.presenter = presenter
        super.init()
        Self.removeLegacyCloudPrintData()
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { return }
            switch call.method {
            case "cloudLogin":
                let arguments = call.arguments as? [String: Any]
                let language = AppLanguage(code: arguments?["language"] as? String)
                guard self.login == nil else {
                    result(FlutterError(code: "busy", message: language.text("cloud_login_busy"), details: nil))
                    return
                }
                let region = arguments?["region"] as? String ?? "GLOBAL"
                let callbackBase = arguments?["callbackBase"] as? String ?? ""
                let controller = CloudLoginController(region: region, callbackBase: callbackBase, language: language) { [weak self] payload in
                    self?.login = nil
                    result(payload)
                }
                self.login = controller
                let host = self.presenter ?? UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
                guard let host else {
                    self.login = nil
                    result(FlutterError(code: "window", message: language.text("cloud_login_window"), details: nil))
                    return
                }
                host.present(UINavigationController(rootViewController: controller), animated: true)
            case "cloudFinish":
                self.login?.finish(call.arguments as? String); result(nil)
            case "secureRead", "secureWrite", "secureDelete":
                Self.removeLegacyCloudPrintData()
                do {
                    try Self.handleSession(call, result: result)
                } catch SecureStorageError.logoutPending {
                    result(FlutterError(code: "logoutPending", message: "The saved session still needs to be removed", details: nil))
                } catch {
                    result(FlutterError(code: "keychain", message: "Could not access the saved session", details: nil))
                }
            case "printerConnectionsRead", "printerConnectionsWrite":
                do {
                    if call.method == "printerConnectionsRead" {
                        result(try PrinterConnectionVault.read())
                    } else {
                        guard let value = call.arguments as? String else { throw SecureStorageError.invalidData }
                        try PrinterConnectionVault.write(value)
                        result(nil)
                    }
                } catch {
                    result(FlutterError(code: "printerStorage", message: "Could not access protected printer settings", details: nil))
                }
            default: result(FlutterMethodNotImplemented)
            }
        }
    }
    private static func handleSession(_ call: FlutterMethodCall, result: FlutterResult) throws {
        let marker = try SecureFiles.location("cloud-logout")
        let session = DeviceKeychain(service: "org.community.plateStudio.cloud", account: "session")
        if call.method == "secureDelete", !FileManager.default.fileExists(atPath: marker.path) {
            try Data([1]).write(to: marker, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        if FileManager.default.fileExists(atPath: marker.path) {
            do {
                try session.delete()
                try FileManager.default.removeItem(at: marker)
            } catch {
                throw SecureStorageError.logoutPending
            }
        }
        switch call.method {
        case "secureRead":
            result(try session.read().map { try SecureFiles.decode($0) })
        case "secureWrite":
            guard let text = call.arguments as? String else { throw SecureStorageError.invalidData }
            try session.write(Data(text.utf8))
            result(nil)
        default:
            result(nil)
        }
    }

    // Migration from builds that allowed importing cloud-print signing credentials.
    // Keep retrying if Keychain is temporarily unavailable; never expose or reuse them.
    static func removeLegacyCloudPrintData(service: String = "org.community.plateStudio.cloud") {
        for account in ["signing", "pending-job"] {
            let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service, kSecAttrAccount as String: account]
            SecItemDelete(query as CFDictionary)
        }
    }
}

private enum SecureStorageError: Error {
    case keychain(OSStatus), invalidData, logoutPending
}

private struct DeviceKeychain {
    let service: String
    let account: String

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func read() throws -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw SecureStorageError.keychain(status) }
        guard let data = item as? Data else { throw SecureStorageError.invalidData }
        return data
    }

    func write(_ data: Data) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let item = query.merging(attributes) { _, value in value }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SecureStorageError.keychain(status) }
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecureStorageError.keychain(status)
        }
    }
}

private enum SecureFiles {
    static func location(_ name: String) throws -> URL {
        let manager = FileManager.default
        var directory = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                        appropriateFor: nil, create: true)
            .appendingPathComponent("LocalCredentials", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try directory.setResourceValues(resources)
        return directory.appendingPathComponent(name)
    }

    static func decode(_ data: Data) throws -> String {
        guard let text = String(data: data, encoding: .utf8) else { throw SecureStorageError.invalidData }
        return text
    }
}

private enum PrinterConnectionVault {
    static let key = DeviceKeychain(service: "org.community.plateStudio.printers", account: "vault-key")
    static let maximumBytes = 2 * 1024 * 1024

    static func read() throws -> String? {
        let file = try SecureFiles.location("printer-connections.enc")
        guard let size = try fileSize(file) else { return nil }
        guard size <= maximumBytes + 28,
              let data = try key.read() else { throw SecureStorageError.invalidData }
        let encrypted = try AES.GCM.SealedBox(combined: Data(contentsOf: file))
        return try SecureFiles.decode(AES.GCM.open(encrypted, using: SymmetricKey(data: data)))
    }

    static func write(_ value: String) throws {
        let data = Data(value.utf8)
        guard data.count <= maximumBytes else { throw SecureStorageError.invalidData }
        let file = try SecureFiles.location("printer-connections.enc")
        let secret: SymmetricKey
        if let bytes = try key.read() {
            secret = SymmetricKey(data: bytes)
        } else {
            guard try fileSize(file) == nil else { throw SecureStorageError.invalidData }
            secret = SymmetricKey(size: .bits256)
            try key.write(secret.withUnsafeBytes { Data($0) })
        }
        guard let encrypted = try AES.GCM.seal(data, using: secret).combined else {
            throw SecureStorageError.invalidData
        }
        try encrypted.write(to: file, options: [.atomic, .completeFileProtection])
    }

    private static func fileSize(_ file: URL) throws -> Int? {
        do {
            let resources = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard resources.isRegularFile == true, let size = resources.fileSize else {
                throw SecureStorageError.invalidData
            }
            return size
        } catch let error as CocoaError where error.code == .fileNoSuchFile ||
                                              error.code == .fileReadNoSuchFile {
            return nil
        }
    }
}

final class CloudLoginController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate, UIAdaptivePresentationControllerDelegate {
    private let region: String
    private let callbackBase: String
    private let language: AppLanguage
    private var completion: ((String?) -> Void)?
    private var web: WKWebView!
    private var loginHost: String { region == "CN" ? "bambulab.cn" : "bambulab.com" }
    private var loginHosts: Set<String> { [loginHost, "www." + loginHost] }
    private let externalLoginHosts: Set<String> = [
        "accounts.google.com", "appleid.apple.com", "account.apple.com",
        "open.weixin.qq.com", "weixin.qq.com",
    ]
    init(region: String, callbackBase: String, language: AppLanguage, completion: @escaping (String?) -> Void) {
        self.region = region
        self.callbackBase = callbackBase
        self.language = language
        self.completion = completion
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = language.text("cloud_login_title")
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: language.text("cloud_login_cancel"), style: .plain, target: self, action: #selector(cancel)
        )
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self, name: "wx")
        config.userContentController.addUserScript(WKUserScript(source: "window.wx={postMessage:function(m){window.webkit.messageHandlers.wx.postMessage(m);}};", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self; web.uiDelegate = self
        // The official page uses BBL-Slicer to activate its desktop ticket bridge.
        web.customUserAgent = "Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X) AppleWebKit/605.1.15 BBL-Slicer/v02.09.02.62 MobileSlicer/0.4"
        view = UIView(); view.backgroundColor = .systemBackground
        web.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(web)
        NSLayoutConstraint.activate([
            web.leadingAnchor.constraint(equalTo:view.leadingAnchor), web.trailingAnchor.constraint(equalTo:view.trailingAnchor),
            web.topAnchor.constraint(equalTo:view.safeAreaLayoutGuide.topAnchor), web.bottomAnchor.constraint(equalTo:view.safeAreaLayoutGuide.bottomAnchor)
        ])
        let pageLanguage = region == "CN" ? "zh-cn" : language.rawValue
        web.load(URLRequest(url: URL(string: "https://\(loginHost)/\(pageLanguage)/sign-in")!))
    }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); navigationController?.presentationController?.delegate = self }
    func finish(_ value: String?) {
        guard let done = completion else { return }; completion = nil
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "wx")
        web?.stopLoading()
        if let presenter = navigationController?.presentingViewController { presenter.dismiss(animated:true) { done(value) } } else { done(value) }
    }
    @objc private func cancel() { finish(nil) }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { finish(nil) }
    private func isHTTPS(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil else { return false }
        return url.port == nil || url.port == 443
    }

    private func isLoginURL(_ url: URL) -> Bool {
        guard isHTTPS(url), let host = url.host?.lowercased() else { return false }
        return loginHosts.contains(host)
    }

    private func openExternalLogin(_ url: URL) {
        guard isHTTPS(url), let host = url.host?.lowercased(), externalLoginHosts.contains(host) else { return }
        guard presentedViewController == nil else { return }
        present(SFSafariViewController(url: url), animated: true)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let origin = message.frameInfo.securityOrigin
        guard completion != nil, message.frameInfo.isMainFrame, origin.protocol == "https",
              [0, 443].contains(origin.port), loginHosts.contains(origin.host.lowercased()) else { return }
        let data: Data?
        if let text = message.body as? String { data = text.data(using: .utf8) }
        else { data = try? JSONSerialization.data(withJSONObject: message.body) }
        guard let data, data.count <= 64 * 1024,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let command = json["command"] as? String else { return }

        switch command {
        case "user_login", "user_ticket_login":
            finish(String(data: data, encoding: .utf8))
        case "get_localhost_url":
            guard !callbackBase.isEmpty else { return }
            let response: [String: Any] = [
                "command": command, "sequence_id": json["sequence_id"] ?? "",
                "response": ["base_url": callbackBase, "result": "success"],
            ]
            if let bytes = try? JSONSerialization.data(withJSONObject: response),
               let text = String(data: bytes, encoding: .utf8) {
                let target = "https://" + origin.host.lowercased()
                web.evaluateJavaScript("window.postMessage(\(text), '\(target)');")
            }
        case "thirdparty_login", "new_webpage":
            if let body = json["data"] as? [String: Any],
               let address = body["url"] as? String, let url = URL(string: address) {
                openExternalLogin(url)
            }
        default:
            break
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard navigationAction.targetFrame == nil,
              navigationAction.navigationType == .linkActivated,
              let url = navigationAction.request.url else { return nil }
        if isLoginURL(url) { webView.load(navigationAction.request) }
        else { openExternalLogin(url) }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        decisionHandler(isLoginURL(url) ? .allow : .cancel)
        if !isLoginURL(url), navigationAction.targetFrame?.isMainFrame == true,
           navigationAction.navigationType == .linkActivated {
            openExternalLogin(url)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard let url = navigationResponse.response.url, isLoginURL(url) else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        let alert = UIAlertController(
            title: language.text("cloud_login_unreachable"),
            message: language.text("cloud_login_check_connection"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: language.text("cloud_login_try_again"), style: .default) { _ in webView.reload() })
        alert.addAction(UIAlertAction(title: language.text("cloud_login_cancel"), style: .cancel) { [weak self] _ in self?.cancel() })
        present(alert, animated: true)
    }
}
