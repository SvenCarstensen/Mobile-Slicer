import Flutter
import UIKit
import WebKit

final class DeviceWebViewFactory: NSObject, FlutterPlatformViewFactory {
    let messenger: FlutterBinaryMessenger
    init(messenger: FlutterBinaryMessenger) { self.messenger = messenger }
    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
        FlutterStandardMessageCodec.sharedInstance()
    }
    func create(
        withFrame frame: CGRect,
        viewIdentifier viewId: Int64,
        arguments args: Any?
    ) -> FlutterPlatformView {
        DeviceWebView(frame: frame, arguments: args, messenger: messenger, id: viewId)
    }
}

/// Embedded native WKWebView PlatformView for printer web interfaces
/// (Mainsail, Fluidd, OctoPrint, PrusaLink, Duet Web Control, etc.) inside
/// the Device tab.
final class DeviceWebView: NSObject, FlutterPlatformView, WKNavigationDelegate {
    private let webView: WKWebView
    private let channel: FlutterMethodChannel
    private let approvedOrigin: Origin?
    private var progressObservation: NSKeyValueObservation?

    private struct Origin: Equatable {
        let scheme: String
        let host: String
        let port: Int

        init?(_ url: URL) {
            guard let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let host = url.host?.lowercased(), !host.isEmpty,
                  url.user == nil, url.password == nil else { return nil }
            let port = url.port ?? (scheme == "https" ? 443 : 80)
            guard (1...65535).contains(port) else { return nil }
            self.scheme = scheme
            self.host = host
            self.port = port
        }

        var isLocalIP: Bool {
            let address = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            var ipv4 = in_addr()
            if inet_pton(AF_INET, address, &ipv4) == 1 {
                let bytes = withUnsafeBytes(of: ipv4) { Array($0) }
                let first = bytes[0], second = bytes[1]
                return first == 10 || first == 127 || (first == 169 && second == 254) ||
                    (first == 172 && (16...31).contains(second)) || (first == 192 && second == 168)
            }
            var ipv6 = in6_addr()
            guard inet_pton(AF_INET6, address, &ipv6) == 1 else { return false }
            let bytes = withUnsafeBytes(of: ipv6) { Array($0) }
            return (bytes[0] & 0xfe) == 0xfc || (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) ||
                (bytes.prefix(15).allSatisfy { $0 == 0 } && bytes[15] == 1)
        }
    }

    init(frame: CGRect, arguments: Any?, messenger: FlutterBinaryMessenger, id: Int64) {
        let rawURL = (arguments as? [String: Any])?["url"] as? String
        let initialURL = rawURL.flatMap { URL(string: $0) }
        if let initialURL, let origin = Origin(initialURL), origin.scheme == "https" || origin.isLocalIP {
            approvedOrigin = origin
        } else {
            approvedOrigin = nil
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: frame, configuration: config)
        channel = FlutterMethodChannel(
            name: "plate_studio/webview/\(id)",
            binaryMessenger: messenger
        )
        super.init()

        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0x24 / 255.0, green: 0x24 / 255.0, blue: 0x28 / 255.0, alpha: 1.0)
        webView.scrollView.backgroundColor = webView.backgroundColor

        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
            guard let self else { return }
            let pct = Int((view.estimatedProgress * 100.0).rounded())
            self.channel.invokeMethod("onProgress", arguments: ["progress": pct])
        }

        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(nil); return }
            switch call.method {
            case "loadUrl":
                if let args = call.arguments as? [String: Any],
                   let raw = args["url"] as? String,
                   let url = URL(string: raw) {
                    if self.isApproved(url) { self.webView.load(URLRequest(url: url)) }
                    else { self.openExternal(url) }
                }
                result(nil)
            case "reload":
                self.webView.reload()
                result(nil)
            case "goBack":
                if self.webView.canGoBack { self.webView.goBack() }
                result(nil)
            case "goForward":
                if self.webView.canGoForward { self.webView.goForward() }
                result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        }

        if let initialURL, isApproved(initialURL) {
            webView.load(URLRequest(url: initialURL))
        }
    }

    private func isApproved(_ url: URL) -> Bool {
        guard let approvedOrigin else { return false }
        return Origin(url) == approvedOrigin
    }

    private func openExternal(_ url: URL) {
        guard Origin(url)?.scheme == "https" else { return }
        UIApplication.shared.open(url)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        let approved = isApproved(url)
        decisionHandler(approved && navigationAction.targetFrame != nil ? .allow : .cancel)
        if navigationAction.navigationType == .linkActivated {
            if approved && navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
            else if !approved && navigationAction.targetFrame?.isMainFrame != false { openExternal(url) }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard let url = navigationResponse.response.url, isApproved(url) else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func view() -> UIView { webView }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        channel.invokeMethod("onPageStarted", arguments: [
            "url": webView.url?.absoluteString ?? "",
            "canGoBack": webView.canGoBack,
            "canGoForward": webView.canGoForward,
        ])
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        channel.invokeMethod("onPageFinished", arguments: [
            "url": webView.url?.absoluteString ?? "",
            "title": webView.title ?? "",
            "canGoBack": webView.canGoBack,
            "canGoForward": webView.canGoForward,
        ])
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        channel.invokeMethod("onError", arguments: [
            "url": webView.url?.absoluteString ?? "",
            "message": error.localizedDescription,
        ])
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        channel.invokeMethod("onError", arguments: [
            "url": webView.url?.absoluteString ?? "",
            "message": error.localizedDescription,
        ])
    }

    deinit {
        progressObservation?.invalidate()
        webView.navigationDelegate = nil
        webView.stopLoading()
        channel.setMethodCallHandler(nil)
    }
}
