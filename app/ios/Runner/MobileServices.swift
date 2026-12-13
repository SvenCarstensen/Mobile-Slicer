import Flutter
import UIKit
import WebKit
import Security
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
                guard self.login == nil else { result(FlutterError(code: "busy", message: "Sign-in is already open", details: nil)); return }
                let region = (call.arguments as? [String: Any])?["region"] as? String ?? "GLOBAL"
                let callbackBase = (call.arguments as? [String: Any])?["callbackBase"] as? String ?? ""
                let controller = CloudLoginController(region: region, callbackBase: callbackBase) { [weak self] payload in
                    self?.login = nil
                    result(payload)
                }
                self.login = controller
                let host = self.presenter ?? UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
                guard let host else { self.login = nil; result(FlutterError(code: "window", message: "Sign-in window is unavailable", details: nil)); return }
                host.present(UINavigationController(rootViewController: controller), animated: true)
            case "cloudFinish":
                self.login?.finish(call.arguments as? String); result(nil)
            case "secureRead", "secureWrite", "secureDelete":
                // Retry cleanup after an unlocked foreground launch. Account login stays intact.
                Self.removeLegacyCloudPrintData()
                let account = "session"
                var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "org.community.plateStudio.cloud", kSecAttrAccount as String: account]
                if call.method.hasSuffix("Read") {
                    query[kSecReturnData as String] = true
                    var item: CFTypeRef?
                    let status = SecItemCopyMatching(query as CFDictionary, &item)
                    if status == errSecItemNotFound { result(nil) }
                    else if status == errSecSuccess, let data = item as? Data { result(String(data: data, encoding: .utf8)) }
                    else { result(FlutterError(code: "keychain", message: "Could not read credentials", details: status)) }
                } else if call.method.hasSuffix("Delete") {
                    let status = SecItemDelete(query as CFDictionary)
                    if status == errSecSuccess || status == errSecItemNotFound { result(nil) }
                    else { result(FlutterError(code: "keychain", message: "Could not delete credentials", details: status)) }
                } else {
                    guard let text = call.arguments as? String, let data = text.data(using: .utf8) else { result(FlutterError(code: "data", message: "Invalid session", details: nil)); return }
                    let attributes: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
                    var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
                    if status == errSecItemNotFound { query.merge(attributes) { _, b in b }; status = SecItemAdd(query as CFDictionary, nil) }
                    if status == errSecSuccess { result(nil) }
                    else { result(FlutterError(code: "keychain", message: "Could not securely save credentials", details: status)) }
                }
            default: result(FlutterMethodNotImplemented)
            }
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

final class CloudLoginController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate, UIAdaptivePresentationControllerDelegate {
    private let region: String
    private let callbackBase: String
    private var completion: ((String?) -> Void)?
    private var web: WKWebView!
    init(region: String, callbackBase: String, completion: @escaping (String?) -> Void) {
        self.region = region; self.callbackBase = callbackBase; self.completion = completion
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Sign in to Bambu account"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancel))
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
        web.load(URLRequest(url: URL(string: region == "CN" ? "https://bambulab.cn/zh-cn/sign-in" : "https://bambulab.com/de/sign-in")!))
    }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); navigationController?.presentationController?.delegate = self }
    func finish(_ value: String?) {
        guard let done = completion else { return }; completion = nil
        web.configuration.userContentController.removeScriptMessageHandler(forName: "wx")
        if let presenter = navigationController?.presentingViewController { presenter.dismiss(animated:true) { done(value) } } else { done(value) }
    }
    @objc private func cancel() { finish(nil) }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { finish(nil) }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, origin.protocol == "https",
              ["bambulab.com", "bambulab.cn"].contains(where: { origin.host == $0 || origin.host.hasSuffix("." + $0) }) else { return }
        let data: Data?
        if let text = message.body as? String { data = text.data(using: .utf8) }
        else { data = try? JSONSerialization.data(withJSONObject: message.body) }
        guard let data, let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let command = json["command"] as? String else { return }
        if command == "user_login" || command == "user_ticket_login" { finish(String(data: data, encoding: .utf8)) }
        if command == "get_localhost_url", !callbackBase.isEmpty {
            let response: [String: Any] = ["command":command, "sequence_id":json["sequence_id"] ?? "", "response":["base_url":callbackBase,"result":"success"]]
            if let bytes = try? JSONSerialization.data(withJSONObject:response), let text = String(data:bytes,encoding:.utf8) { web.evaluateJavaScript("window.postMessage(\(text), '*');") }
        }
        if command == "thirdparty_login" || command == "new_webpage",
           let body = json["data"] as? [String:Any], let address = body["url"] as? String,
           let url = URL(string:address), url.scheme == "https" { present(SFSafariViewController(url:url),animated:true) }

    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, navigationAction.request.url?.scheme == "https" { webView.load(navigationAction.request) }
        return nil
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let scheme = navigationAction.request.url?.scheme, scheme == "https" || scheme == "about" else { decisionHandler(.cancel); return }
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        let alert = UIAlertController(title: "Sign-in is unreachable", message: "Check your internet connection and try again.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Try again", style: .default) { _ in webView.reload() })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in self?.cancel() })
        present(alert, animated: true)
    }
}
