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
    private var progressObservation: NSKeyValueObservation?

    init(frame: CGRect, arguments: Any?, messenger: FlutterBinaryMessenger, id: Int64) {
        let config = WKWebViewConfiguration()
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
                    self.webView.load(URLRequest(url: url))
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

        if let args = arguments as? [String: Any],
           let raw = args["url"] as? String,
           let url = URL(string: raw) {
            webView.load(URLRequest(url: url))
        }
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
